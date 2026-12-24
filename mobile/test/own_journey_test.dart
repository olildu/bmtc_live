import 'dart:async';

import 'package:bmtc_live/data/repositories/live_ids.dart';
import 'package:bmtc_live/data/repositories/own_journey_repository.dart';
import 'package:bmtc_live/data/repositories/switching_journey_repository.dart';
import 'package:bmtc_live/domain/entities/entities.dart';
import 'package:bmtc_live/domain/entities/metro.dart';
import 'package:bmtc_live/domain/entities/saved.dart';
import 'package:bmtc_live/domain/entities/trip.dart';
import 'package:bmtc_live/domain/logic/own_planner.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';

class _Planner implements OwnPlanner {
  List<PlannerTrip> trips = const [];
  List<PlannerBus> buses = const [];
  final times = <DateTime>[];
  @override
  Future<List<PlannerTrip>> plan(PlannerPoint from, PlannerPoint to, DateTime at, {int max = 25, int maxRides = 3}) async {
    times.add(at);
    return trips;
  }

  @override
  Future<List<PlannerBus>> direct(PlannerPoint from, PlannerPoint to, DateTime at) async => buses;
  @override
  Future<void> warmUp() async {}
}

class _Ids implements LiveIds {
  final found = <String, LiveMatch>{};
  final asked = <String>[];
  final never = <String>{};
  @override
  Future<LiveMatch?> find(TimetableRide r) async {
    asked.add(r.route);
    if (never.contains(r.route)) return Completer<LiveMatch?>().future;
    if (r.route == 'down') throw 'down';
    return found[r.route];
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

void main() {
  final now = DateTime(2026, 12, 24, 9);
  DateTime m(int mins) => now.add(Duration(minutes: mins));
  const from = Place(name: 'From', lat: 12.9, lon: 77.6), to = Place(name: 'To', lat: 13, lon: 77.6);
  PlannerStop at(int i) => PlannerStop(i, 'S$i', 12.9 + i / 1000, 77.6);
  PlannerBus bus(String route, int a, int b, int dep, int arr, {int? fare = 10, bool about = false}) =>
      PlannerBus(fare: fare, fareAbout: about, route: route, headsign: 'End', board: at(a), alight: at(b), stops: 5, dep: m(dep), arr: m(arr));
  PlannerTrip trip(List<PlannerLeg> legs, int arrive, {int? left}) => PlannerTrip(legs: legs, arriveAt: m(arrive), walkM: 100, remainingM: left);
  MetroStation station(String id, int i) => MetroStation(id: id, name: id, lat: 12.9 + i / 1000, lon: 77.6, lines: const []);

  group('own planner', () {
    late _Planner planner;
    late _Ids ids;
    late OwnJourneyRepository repo;
    late FakeJourneys chalo;
    setUp(() {
      planner = _Planner();
      ids = _Ids();
      chalo = FakeJourneys();
      repo = OwnJourneyRepository(planner, ids, chalo: chalo, matchFor: const Duration(milliseconds: 50), now: () => now);
    });

    test('single buses are rides, the rest plans with their times', () async {
      ids.found['500-D KRP'] = LiveMatch(board: stop('b', lat: 12.901), alight: stop('a', lat: 12.999), routeIds: ['r1', 'r2'], tags: ['Vajra']);
      planner.trips = [
        trip([bus('500-D KRP', 1, 99, 5, 45)], 47),
        trip([bus('500-D', 2, 99, 8, 50)], 52),
        trip([bus('G-3', 1, 40, 5, 20), PlannerMetro(from: station('A', 41), to: station('B', 98), dep: m(25), arr: m(40))], 43),
        trip([PlannerMetro(from: station('A', 2), to: station('B', 98), dep: m(25), arr: m(40))], 44),
        trip([bus('down', 1, 60, 5, 30)], 30, left: 4400),
      ];
      final f = await repo.trips(from, to);
      final r = f.rides.single;
      expect((r.routeId, r.routeNo, r.board.id, r.alight.id, r.rideSecs, r.fare), ('r1', '500-D', 'b', 'a', 2400, 10));
      expect([...r.routeIds, ...r.tags], ['r1', 'r2', 'Vajra']);
      expect(planner.times, [now]);
      expect(f.plans.length, 2);
      final [mixed, closer] = f.plans;
      final first = mixed.legs.first as PlanBus;
      expect((first.dep, first.arr, mixed.legs.last is PlanMetro, mixed.legs.last.rideSecs, mixed.fare), (m(5), m(20), true, 900, null));
      expect(first.ride.walkStart > 0 && first.ride.walkEnd > 0, isTrue);
      expect(TimetableRide.isStandIn(first.ride.routeIds.single), isTrue, reason: 'not found: never the IDs of something else');
      expect((closer.remainingM, TimetableRide.isStandIn(closer.rides.single.routeId)), (4400, true));
      expect(ids.asked.first, '500-D KRP');
      expect(ids.asked, isNot(contains('500-D')));
    });

    test('Chalo is asked only for fares the timetable lacks, once, and a guess stays when it has none', () async {
      Ride sold(String no, int a, int b, num fare) => Ride(routeId: no, routeNo: no, routeIds: [no], tags: const [], rideSecs: 60, walkStart: 0, walkEnd: 0, fare: fare,
          board: Stop(id: 'a', name: 'a', lat: at(a).lat, lon: 77.6), alight: Stop(id: 'b', name: 'b', lat: at(b).lat, lon: 77.6));
      planner.buses = [bus('1', 0, 50, 5, 30, fare: 18)];
      expect([for (final r in await repo.directRides(from, to)) (r.fare, r.fareAbout)], [(18, false)]);
      expect(chalo.asked, isEmpty);

      planner.buses = [bus('KIA-4', 0, 50, 5, 30, fare: null), bus('2', 0, 50, 5, 30, fare: 35, about: true), bus('3', 0, 50, 5, 30, fare: null)];
      chalo.fail = true;
      Future<Map<String, (num?, bool)>> fares() async => {for (final r in await repo.directRides(from, to)) r.routeNo: (r.fare, r.fareAbout)};
      expect(await fares(), {'KIA-4': (null, false), '2': (35, true), '3': (null, false)});

      chalo
        ..fail = false
        ..rides = [sold('KIA-4', 0, 50, 235), sold('3', 0, 90, 60)];
      expect(await fares(), {'KIA-4': (235, false), '2': (35, true), '3': (null, false)}, reason: 'bus 3 is priced to another stop');
      final before = chalo.asked.length;
      await fares();
      expect(chalo.asked.length - before, 2, reason: 'KIA-4 is known by now');
    });

    test('slow matching does not hold up the answer', () async {
      ids.never.add('G-3');
      ids.found['5'] = LiveMatch(board: stop('b'), alight: stop('a'), routeIds: ['r5']);
      planner.trips = [trip([bus('G-3', 1, 99, 5, 45)], 47), trip([bus('5', 1, 99, 5, 46)], 48)];
      final f = await repo.trips(from, to, at: m(60)).timeout(const Duration(seconds: 1));
      expect([for (final r in f.rides) TimetableRide.isStandIn(r.routeId)], [true, false]);
      expect(planner.times, [m(60)]);
    });

    test('a bus due soon is not pushed out by many with less walking that are hours away', () async {
      planner.buses = [for (var i = 0; i < 30; i++) bus('N$i', 1, 99, 400, 440), bus('500-D', 9, 90, 20, 50)];
      final got = [for (final r in await repo.directRides(from, to)) r.routeNo];
      expect((got.first, got.length), ('500-D', 18));
    });

    test('direct rides start with the least walk, and end by the station', () async {
      planner.buses = [bus('B', 9, 99, 5, 45), bus('A', 1, 99, 5, 45), bus('C', 1, 90, 5, 45)];
      expect([for (final r in await repo.directRides(from, to)) r.routeNo], ['A', 'B', 'C']);
      final s = await repo.ridesToStations(from, [station('X', 100)]);
      expect([for (final r in s) (r.stationId, r.ride.routeNo)], [('X', 'A'), ('X', 'B')]);
    });
  });

  group('switching', () {
    late _Side own, chalo;
    var choice = TripPlanner.own;
    late SwitchingJourneyRepository repo;
    setUp(() {
      choice = TripPlanner.own;
      own = _Side('own');
      chalo = _Side('chalo');
      repo = SwitchingJourneyRepository(own: own, chalo: chalo, choice: () => choice, patience: const Duration(milliseconds: 40));
    });
    Future<String> ask([String name = 'To']) async => (await repo.directRides(from, Place(name: name, lat: 13, lon: 77.6))).single.routeNo;

    test('the chosen one answers alone', () async {
      expect(await ask(), 'own To');
      expect(chalo.calls, 0);
      choice = TripPlanner.chalo;
      expect(await ask(), 'chalo To');
      expect((await repo.trips(from, to)).rides.single.routeNo, 'chalo To');
      expect(own.calls, 1);
    });

    test('Chalo steps in when ours fails, is slow or finds nothing', () async {
      own.fail = true;
      expect(await ask(), 'chalo To');
      own
        ..fail = false
        ..empty = true;
      expect(await ask(), 'chalo To');
      expect((await repo.trips(from, to)).rides.single.routeNo, 'chalo To');
      own
        ..empty = false
        ..wait = const Duration(milliseconds: 200);
      expect(await ask(), 'chalo To');
    });

    test('ours steps in when Chalo fails', () async {
      choice = TripPlanner.chalo;
      chalo.fail = true;
      expect(await ask(), 'own To');
      own.fail = true;
      await expectLater(ask(), throwsA('chalo down'));
    });

    test('when Chalo fails too, a slow or empty answer of ours still counts', () async {
      chalo.fail = true;
      own.wait = const Duration(milliseconds: 60);
      expect(await ask(), 'own To');
      own
        ..wait = Duration.zero
        ..empty = true;
      expect(await repo.directRides(from, to), isEmpty);
      own.fail = true;
      await expectLater(ask(), throwsA('chalo down'));
    });

    test('two searches at once keep their own answers', () async {
      own.waits['Slow'] = const Duration(milliseconds: 100);
      expect(await Future.wait([ask('Slow'), ask('Quick')]), ['chalo Slow', 'own Quick']);
    });

    test('no stations, no question', () async {
      expect(await repo.ridesToStations(from, const []), isEmpty);
      expect(own.calls + chalo.calls, 0);
    });
  });
}

class _Side extends FakeJourneys {
  final String name;
  _Side(this.name);
  bool empty = false;
  int calls = 0;
  Duration wait = Duration.zero;
  final waits = <String, Duration>{};

  @override
  Future<List<Ride>> directRides(Place from, Place to) async {
    calls++;
    await Future<void>.delayed(waits[to.name] ?? wait);
    if (this.fail) throw '$name down';
    return [
      if (!empty)
        Ride(routeId: name, routeNo: '$name ${to.name}', routeIds: [name], tags: const [], board: stop('b'), alight: stop('a'), walkStart: 0, walkEnd: 0, rideSecs: 60),
    ];
  }

  @override
  Future<FoundTrips> trips(Place from, Place to, {DateTime? at}) async => FoundTrips(rides: await directRides(from, to));
}
