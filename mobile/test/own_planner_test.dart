import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:bmtc_live/core/geo.dart';
import 'package:bmtc_live/core/ist.dart';
import 'package:bmtc_live/core/walking.dart';
import 'package:bmtc_live/data/models/metro_dto.dart';
import 'package:bmtc_live/data/planner/own_planner_impl.dart';
import 'package:bmtc_live/data/planner/planner_engine.dart';
import 'package:bmtc_live/data/planner/timetable_data.dart';
import 'package:bmtc_live/domain/entities/metro.dart';
import 'package:bmtc_live/domain/logic/own_planner.dart';
import 'package:flutter_test/flutter_test.dart';

/// Metres north and east of a corner of a made-up city.
PlannerPoint _p(double north, double east) => (lat: 13 + north / 111320, lon: 77.5 + east / 108467);

Map<String, dynamic> _bus(String name, List<int> stops, List<int> offsets, List<int> starts) => {
      'n': name,
      'd': 0,
      'h': 'to $name',
      's': stops,
      'o': [offsets],
      't': [
        for (final s in starts) [s, 0],
      ],
    };

PlannerEngine _city(List<PlannerPoint> stops, List<Map<String, dynamic>> services, [MetroNetwork? metro, Map<String, dynamic> fares = const {}]) =>
    PlannerEngine(
        TimetableData.fromJson({
          'stops': [
            for (final (i, s) in stops.indexed) ['S$i', s.lat, s.lon],
          ],
          'services': services,
          ...fares,
        }, metro),
        metro);

DateTime _at(String clock, [String day = '2026-12-28']) => DateTime.parse('${day}T$clock:00+05:30').toLocal();

/// `A 08:05-08:20, metro 08:30-08:40`
String _show(PlannerTrip t) => [
      for (final l in t.legs)
        '${switch (l) { PlannerBus b => b.route, PlannerMetro() => 'metro' }} ${istClock(l.dep)}-${istClock(l.arr)}',
    ].join(', ');

void main() {
  const h8 = 8 * 60;

  group('rules', () {
    // Along a road to the east, stops 0, 1 and 2 are 5 km apart. Stop 3 is 400 m north of stop 1.
    final road = [_p(0, 0), _p(0, 5000), _p(0, 10000), _p(400, 5000)];

    test('fares: the route itself, then its class between the same stops, then a guess, never for the airport', () {
      final stops = [for (var i = 0; i < 4; i++) _p(i * 1500, 0)];
      Map<String, dynamic> bus(String no, List<int> on, String c, [int? f]) =>
          {..._bus(no, on, [for (var i = 0; i < on.length; i++) i * 6], [h8 + 10]), 'c': c, 'f': ?f};
      final city = _city(stops, [
        bus('1', [0, 1, 2, 3], 'o', 0),
        bus('2', [0, 2], 'o'),
        bus('3', [1, 3], 'v'),
        bus('KIA-4', [1, 3], 'a'),
      ], null, {
        'fares': [
          [[1, 10, 2, 18, 3, 0], [1, 10], []],
        ],
        'perKm': {'v': [20, 25, 30]},
      });
      (int?, bool) fare(String no, int a, int b) {
        final r = city.direct(stops[a], stops[b], _at('08:00')).firstWhere((r) => r.route == no);
        expect((r.board.index, r.alight.index), (a, b));
        return (r.fare, r.fareAbout);
      }

      expect(fare('1', 0, 1), (10, false));
      expect(fare('1', 0, 2), (18, false));
      expect(fare('1', 1, 3), (10, false), reason: 'a price holds until the next one');
      expect(fare('1', 0, 3), (null, false), reason: 'a gap in the table, and nothing to guess from');
      expect(fare('2', 0, 2), (18, false), reason: 'what bus 1 charges');
      expect(fare('3', 1, 3), (30, true), reason: 'an AC bus is not priced like bus 1');
      expect(fare('KIA-4', 1, 3), (null, false));
    });

    test('three minutes are kept for a change', () {
      final city = _city(road, [
        _bus('A', [0, 1], [0, 15], [h8]),
        _bus('B', [1, 2], [0, 15], [h8 + 17, h8 + 18]),
      ]);
      expect(city.plan(road[0], road[2], _at('08:00')).map(_show), ['A 08:00-08:15, B 08:18-08:33']);
    });

    test('five minutes are kept for a change late in the evening', () {
      final city = _city(road, [
        _bus('A', [0, 1], [0, 15], [21 * 60]),
        _bus('B', [1, 2], [0, 15], [21 * 60 + 18, 21 * 60 + 20]),
      ]);
      expect(city.plan(road[0], road[2], _at('21:00')).map(_show), ['A 21:00-21:15, B 21:20-21:35']);
    });

    test('a slow walker is given more time to walk', () {
      addTearDown(() => walkPace = normalPace);
      final city = _city(road, [
        _bus('A', [0, 1], [0, 15], [h8]),
        _bus('B', [3, 2], [0, 15], [h8 + 25, h8 + 28]),
      ]);
      walkPace = 55;
      expect(city.plan(road[0], road[2], _at('08:00')).map(_show), ['A 08:00-08:15, B 08:28-08:43']);
    });

    test('a change on foot takes its walk as well, and counts as walking', () {
      final city = _city(road, [
        _bus('A', [0, 1], [0, 15], [h8]),
        // 400 m apart is 520 m of street: 6.5 minutes and the 3 for the change.
        _bus('B', [3, 2], [0, 15], [h8 + 24, h8 + 25]),
      ]);
      final trip = city.plan(road[0], road[2], _at('08:00')).single;
      expect(_show(trip), 'A 08:00-08:15, B 08:25-08:40');
      expect(trip.walkM, closeTo(520, 3));
    });

    test('nobody walks more than 600 m between two buses', () {
      final far = [road[0], road[1], road[2], _p(650, 5000)];
      final trips = _city(far, [
        _bus('A', [0, 1], [0, 15], [h8]),
        _bus('B', [3, 2], [0, 15], [h8 + 60]),
      ]).plan(far[0], far[2], _at('08:00'));
      expect(trips.where((t) => t.remainingM == null), isEmpty);
    });

    test('trips past midnight belong to the day before', () {
      final city = _city(road, [
        _bus('N', [0, 1, 2], [0, 15, 30], [1430, 1450]),
      ]);
      // 00:05 is after the first has left stop 0, before the second does.
      expect(_show(city.plan(road[0], road[2], _at('00:05', '2026-12-29')).single), 'N 00:10-00:40');
      expect(_show(city.plan(road[1], road[2], _at('00:01', '2026-12-29')).single), 'N 00:05-00:20');
      expect(city.plan(road[0], road[2], _at('23:55')).single.arriveAt, _at('00:40', '2026-12-29'));
    });

    test('at night it finds the first bus of the next morning, not one of the next evening', () {
      final city = _city(road, [
        _bus('E', [0, 2], [0, 30], [5 * 60]),
      ]);
      expect(city.plan(road[0], road[2], _at('23:30')).single.arriveAt, _at('05:30', '2026-12-29'));
      expect(city.plan(road[0], road[2], _at('06:00')), isEmpty);
    });

    test('a later trip that overtakes is the one to take', () {
      final city = _city(road, [
        {
          'n': 'A',
          'd': 0,
          'h': '',
          's': [0, 2],
          'o': [
            [0, 60],
            [0, 20],
          ],
          't': [
            [h8, 0],
            [h8 + 10, 1],
          ],
        },
      ]);
      expect(_show(city.plan(road[0], road[2], _at('08:00')).first), 'A 08:10-08:30');
    });

    test('no change to what one bus does as well, nor between buses of one number', () {
      final city = _city(road, [
        _bus('A', [0, 1, 2], [0, 15, 30], [h8]),
        _bus('B', [1, 2], [0, 14], [h8 + 18]),
      ]);
      expect(city.plan(road[0], road[2], _at('08:00')).map(_show), ['A 08:00-08:30']);
      final sameNumber = _city(road, [
        _bus('A', [0, 1], [0, 15], [h8]),
        _bus('A X-Y', [1, 2], [0, 15], [h8 + 20]),
      ]);
      expect(sameNumber.plan(road[0], road[2], _at('08:00')).where((t) => t.legs.length > 1), isEmpty);
    });

    test('a change that saves time is offered next to the slow direct bus', () {
      final city = _city(road, [
        _bus('SLOW', [0, 1, 2], [0, 15, 60], [h8]),
        _bus('FAST', [1, 2], [0, 10], [h8 + 20]),
      ]);
      expect(city.plan(road[0], road[2], _at('08:00')).map(_show),
          unorderedEquals(['SLOW 08:00-09:00', 'SLOW 08:00-08:15, FAST 08:20-08:30']));
    });

    test('impossible speeds in the timetable are not offered', () {
      final city = _city(road, [
        _bus('A', [0, 2], [0, 5], [h8]),
      ]);
      expect(city.plan(road[0], road[2], _at('08:00')), isEmpty);
      expect(city.direct(road[0], road[2], _at('08:00')), isEmpty);
    });

    test('routes between the same places are alternatives, one per number', () {
      final near = [...road, _p(100, 0), _p(100, 10000)];
      final city = _city(near, [
        _bus('A', [0, 2], [0, 30], [h8]),
        _bus('B', [4, 5], [0, 30], [h8 + 5, h8 + 60]),
        _bus('B X-Y', [4, 5], [0, 30], [h8 + 30]),
        _bus('CRAWL', [4, 5], [0, 90], [h8]),
      ]);
      final bus = city.plan(road[0], road[2], _at('08:00')).first.legs.single as PlannerBus;
      expect([bus.route, ...bus.alternatives], ['A', 'B']);
      expect(city.direct(road[0], road[2], _at('20:00')).map((b) => b.route), unorderedEquals(['A', 'B', 'CRAWL']));
      expect(city.direct(road[0], road[2], _at('20:00')).first.dep, _at('08:00', '2026-12-29'));
    });

    test('the closest it gets, only when nothing goes all the way', () {
      final city = _city(road, [
        _bus('A', [0, 1], [0, 15], [h8]),
      ]);
      final trip = city.plan(road[0], road[2], _at('08:00')).single;
      expect(_show(trip), 'A 08:00-08:15');
      expect(trip.remainingM, closeTo(5000, 10));
      expect(city.plan(_p(50000, 0), road[2], _at('08:00')), isEmpty);
      expect(city.plan(road[0], road[1], _at('08:00')).single.remainingM, isNull);
    });

    test('bus to metro and between lines: three minutes to get in, four to change', () {
      MetroStation s(String id, PlannerPoint p, List<String> on) =>
          MetroStation(id: id, name: id, lat: p.lat, lon: p.lon, lines: on);
      final x = s('X', _p(100, 5000), ['Red']), y = s('Y', _p(0, 12000), ['Red', 'Blue']), z = s('Z', _p(6000, 12000), ['Blue']);
      final metro = MetroNetwork(
        lines: [
          MetroLine(key: 'r', name: 'Red', shape: [[x.lat, x.lon], [y.lat, y.lon]], stations: [x, y]),
          MetroLine(key: 'b', name: 'Blue', shape: [[y.lat, y.lon], [z.lat, z.lon]], stations: [y, z]),
        ],
        stations: [x, y, z],
        offsets: {
          'r': [[0, 600], [0, 600]],
          'b': [[0, 600], [0, 600]],
        },
        runs: {
          'all': {
            // The walk from stop 1 to X takes 98 s, so 08:15 plus 3 minutes misses the 08:19 train.
            'r': [[(0, 1, 29940), (0, 1, 30000)], []],
            'b': [[(0, 1, 30780), (0, 1, 30840)], []],
          },
          'none': {},
        },
        services: ['all', 'none', 'all', 'all', 'all', 'all', 'all'],
        holidays: const {},
      );
      final city = _city(road, [
        _bus('A', [0, 1], [0, 15], [h8]),
      ], metro);
      final trip = city.plan(road[0], (lat: z.lat, lon: z.lon), _at('08:00')).single;
      expect(_show(trip), 'A 08:00-08:15, metro 08:20-08:44');
      final leg = trip.legs.last as PlannerMetro;
      expect((leg.from.id, leg.to.id), ('X', 'Z'));
      expect(metro.trip('X', 'Z', _at('08:17'))!.legs.last.arr, leg.arr);
      // Tuesday has no trains.
      expect(city.plan(road[0], (lat: z.lat, lon: z.lon), _at('08:00', '2026-12-29')).where((t) => t.remainingM == null), isEmpty);
    });
  });

  group('Bengaluru', () {
    Future<ByteData> file() async => ByteData.sublistView(File('assets/timetable.json.gz').readAsBytesSync());
    Future<MetroNetwork> metro() async =>
        MetroDto.fromJson(jsonDecode(File('assets/metro.json').readAsStringSync()) as Map<String, dynamic>);
    final planner = OwnPlannerImpl(load: file, metro: metro);
    const tinFactory = (lat: 12.9968, lon: 77.6692), silkBoard = (lat: 12.9172, lon: 77.6228);
    const indiranagar = (lat: 12.9784, lon: 77.6386), majestic = (lat: 12.9767, lon: 77.5713);
    const whitefield = (lat: 12.9698, lon: 77.7500), electronicCity = (lat: 12.8452, lon: 77.6602);
    final day = _at('11:00');

    /// What must hold for any answer.
    void check(List<PlannerTrip> trips, PlannerPoint from, DateTime at) {
      expect(trips.map((t) => t.legs.map((l) => l is PlannerBus ? l.route : (l as PlannerMetro).to.id).join('|')).toSet().length,
          trips.length);
      for (final t in trips) {
        expect(t.legs.length, inInclusiveRange(1, 3));
        var free = at;
        for (final l in t.legs) {
          expect(l.dep.isBefore(free), isFalse, reason: _show(t));
          expect(l.arr.isAfter(l.dep), isTrue);
          free = l.arr.add(const Duration(minutes: 3));
        }
        expect(t.arriveAt.isBefore(t.legs.last.arr), isFalse);
        for (final (a, b) in [for (var i = 1; i < t.legs.length; i++) (t.legs[i - 1], t.legs[i])]) {
          if (a is! PlannerBus || b is! PlannerBus) continue;
          expect(routeNo(a.route), isNot(routeNo(b.route)));
          expect(distanceM(a.alight.lat, a.alight.lon, b.board.lat, b.board.lon), lessThanOrEqualTo(601));
        }
      }
    }

    test('Tin Factory to Silk Board has the 500-D without a change', () async {
      final trips = await planner.plan(tinFactory, silkBoard, day);
      check(trips, tinFactory, day);
      final direct = trips.where((t) => t.legs.length == 1).map((t) => t.legs.single).whereType<PlannerBus>();
      expect(direct.expand((b) => [b.route, ...b.alternatives]).map(routeNo), contains('500-D'));
      expect((await planner.direct(tinFactory, silkBoard, day)).map((b) => routeNo(b.route)), contains('500-D'));
    });

    test('Indiranagar to Majestic is best by the Purple line, and has a bus', () async {
      final trips = await planner.plan(indiranagar, majestic, day);
      check(trips, indiranagar, day);
      final best = trips.first.legs.single as PlannerMetro;
      expect([best.from.name, ...best.from.lines], ['Indiranagar', 'Purple']);
      expect(trips.any((t) => t.legs.every((l) => l is PlannerBus)), isTrue);
    });

    test('Whitefield to Electronic City gives several ways within two hours', () async {
      final trips = await planner.plan(whitefield, electronicCity, day);
      check(trips, whitefield, day);
      expect(trips.length, greaterThan(3));
      expect(trips.first.arriveAt.difference(day).inMinutes, lessThan(120));
      expect(trips.every((t) => t.remainingM == null), isTrue);
    });

    test('at 02:00 it plans for what runs next, never the past', () async {
      final at = _at('02:00');
      final trips = await planner.plan(indiranagar, majestic, at);
      check(trips, indiranagar, at);
      expect(trips, isNotEmpty);
    });

    test('nothing where there is no service, and the closest it gets towards such a place', () async {
      const sea = (lat: 12.0, lon: 75.0), hosur = (lat: 12.7409, lon: 77.8253);
      expect(await planner.plan(sea, majestic, day), isEmpty);
      expect(await planner.direct(sea, majestic, day), isEmpty);
      final trips = await planner.plan(electronicCity, hosur, day);
      expect(trips, isNotEmpty);
      expect(trips.every((t) => (t.remainingM ?? 0) > 1500), isTrue);
    });

    test('a failed load is tried again', () async {
      var broken = true;
      final p = OwnPlannerImpl(load: () => broken ? Future.error('no file') : file(), metro: metro);
      await expectLater(p.warmUp(), throwsA(anything));
      broken = false;
      await p.warmUp();
      expect(await p.plan(indiranagar, majestic, day, max: 2), hasLength(2));
    });
  });
}
