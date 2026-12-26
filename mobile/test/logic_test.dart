import 'package:bmtc_live/core/geo.dart';
import 'package:bmtc_live/domain/entities/entities.dart';
import 'package:bmtc_live/domain/logic/live_logic.dart';
import 'package:bmtc_live/domain/logic/nearby_logic.dart';
import 'package:bmtc_live/domain/logic/plan_logic.dart';
import 'package:bmtc_live/domain/logic/route_logic.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';

void main() {
  final now = DateTime(2026, 12, 20, 11, 20);
  DateTime ago(int secs) => now.subtract(Duration(seconds: secs));

  test('walk time is the straight line x1.3 at 80 m/min', () {
    final d = distanceM(12.97, 77.64, 12.97, 77.65);
    expect(walkSecs(12.97, 77.64, 12.97, 77.65), (d * 1.3 / 80 * 60).round());
    expect(walkSecs(12.97, 77.64, 12.97, 77.64), 0);
  });

  test('an ETA counts down from when it was reported, and never turns into passed', () {
    expect(EtaReading(300, ago(60)).at(now), 240);
    expect(EtaReading(30, ago(60)).at(now), 0);
    expect(EtaReading(-1, ago(60)).at(now), -1);
    expect(EtaReading(300, now.add(const Duration(seconds: 5))).at(now), 300);
  });

  test('only reporting, coming buses arrive, soonest first', () {
    final etas = newestEtas({
      'r1': {'a': EtaReading(600, ago(5)), 'ghost': EtaReading(60, ago(5)), 'passed': EtaReading(-1, ago(5))},
      'r2': {'b': EtaReading(120, ago(5)), 'frozen': EtaReading(90, ago(120))},
    });
    final buses = {'ghost': liveBus('ghost', 'r1', now.subtract(const Duration(days: 46))), 'a': liveBus('a', 'r1', now)};
    final all = liveArrivals(etas, buses, now);
    expect([for (final a in all) (a.vehicleKey, a.eta, a.routeId)], [('b', 115, 'r2'), ('a', 595, 'r1')]);
    expect(firstCatchable(all, 200)?.vehicleKey, 'a');
    expect(firstCatchable(all, 700), isNull);
  });

  test('a vehicle listed under two IDs uses its newest reading, whatever the order', () {
    final old = {'v': EtaReading(900, ago(600))}, fresh = {'v': EtaReading(60, ago(5))};
    expect(newestEtas({'old': old, 'new': fresh})['v']!.routeId, 'new');
    expect(newestEtas({'new': fresh, 'old': old})['v']!.routeId, 'new');
  });

  test('nearby groups by number, headsign and stop, and collects IDs', () {
    NearbyRoute r(String id, String name, String to, String at, [List<String> tags = const []]) =>
        NearbyRoute(routeId: id, name: name, headsign: to, boardStop: stop(at), tags: tags);
    final rows = groupNearby([
      r('1', '500-D', 'Hebbal', 's', ['Ordinary']),
      r('2', '500-D HBLB-BTM', 'Hebbal', 's', ['Vajra']),
      r('3', '500-D', 'Silk Board', 's'),
      r('4', '500-D', 'Hebbal', 't'),
    ]);
    expect([for (final x in rows) x.routeIds], [['1', '2'], ['3'], ['4']]);
    expect(rows.first.tags, ['Ordinary', 'Vajra']);
    final sorted = sortNearby([
      rows[0].live(10, const []),
      rows[1].live(10, const [Arrival(eta: 300, vehicleKey: 'a', routeId: '3')]),
      rows[2].live(10, const [Arrival(eta: 100, vehicleKey: 'b', routeId: '4')]),
    ]);
    expect([for (final x in sorted) x.routeIds.first], ['4', '3', '1']);
  });

  test('nearest stop respects the limit', () {
    final stops = [stop('far', lat: 13.1), stop('near', lat: 12.98)];
    expect(nearestStop(stops, (lat: 12.97, lon: 77.64), within: 3000)?.id, 'near');
    expect(nearestStop(stops, (lat: 12.5, lon: 77.64), within: 3000), isNull);
  });

  test('group pairs cover both halves and the middle', () {
    expect(groupPairs([for (final c in 'abcde'.split('')) stop(c)]), [('a', 'c'), ('c', 'e'), ('b', 'd')]);
    expect(groupPairs([stop('a')]), isEmpty);
    expect(groupPairs([stop('a'), stop('b')]).length, 1);
  });

  test('buses show only while on this route and not gone, stale ones flagged', () {
    final buses = {
      for (final b in [
        liveBus('live', 'r', ago(5), next: 'b'),
        liveBus('stale', 'r2', ago(200), next: 'a'),
        liveBus('gone', 'r', ago(1000), next: 'a'),
        liveBus('off', 'r2', ago(5), next: 'zz'),
      ])
        b.key: b,
    };
    expect([for (final b in busesOnRoute(buses, {'a': 0, 'b': 1}, now)) (b.bus.key, b.stale)],
        [('stale', true), ('live', false)]);
  });

  group('plan', () {
    Ride ride(String id, {int walk = 120, num? fare, int secs = 1000}) => Ride(
        routeId: id, routeNo: id, routeIds: [id], tags: const [], board: stop('b'), alight: stop('a'),
        walkStart: walk, walkEnd: 60, rideSecs: secs, fare: fare);
    Arrival at(String key, int eta) => Arrival(eta: eta, vehicleKey: key, routeId: 'x');

    test('catches the first bus after the walk and times the ride by that bus', () {
      final o = scoreRide(ride('x'), [at('early', 60), at('mine', 300)],
          {'early': EtaReading(500, now), 'mine': EtaReading(1500, now)}, now);
      expect((o.bus!.vehicleKey, o.leaveIn, o.rideSecs, o.liveRide), ('mine', 180, 1200, true));
      expect(o.arriveAt, now.add(const Duration(seconds: 1560)));
    });

    test('falls back to the planned ride without a usable ETA at the drop-off', () {
      for (final drop in [<String, EtaReading>{}, {'m': EtaReading(1500, ago(300))}, {'m': EtaReading(-1, now)}]) {
        final o = scoreRide(ride('x'), [at('m', 300)], drop, now);
        expect((o.rideSecs, o.liveRide), (1000, false));
      }
    });

    test('sorts three ways, rides without a bus last', () {
      final fast = scoreRide(ride('fast', walk: 290, fare: 30), [at('a', 300)], const {}, now);
      final lazy = scoreRide(ride('lazy', walk: 10), [at('b', 900)], const {}, now);
      final cheap = scoreRide(ride('cheap', walk: 100, fare: 5), [at('c', 600)], const {}, now);
      final none = scoreRide(ride('none', walk: 0, fare: 1), const [], const {}, now);
      expect((none.leaveIn, none.arriveAt), (null, null));
      List<String> by(PlanSort s) => [for (final o in sortOptions([none, lazy, cheap, fast], s)) o.ride.routeNo];
      expect(by(PlanSort.fastest), ['fast', 'cheap', 'lazy', 'none']);
      expect(by(PlanSort.leastWalking), ['lazy', 'cheap', 'fast', 'none']);
      expect(by(PlanSort.cheapest), ['cheap', 'fast', 'lazy', 'none']);
    });

    test('slices between the stops, cutting segments where the stops are', () {
      final shape = [for (var i = 0; i <= 4; i++) [12.9, 77.60 + i / 100]];
      final cut = sliceShape(shape, stop('b', lat: 12.9001, lon: 77.605), stop('a', lat: 12.9001, lon: 77.625));
      expect([for (final p in cut) (p[1] * 1000).round()], [77605, 77610, 77620, 77625]);
      final same = sliceShape(shape, stop('b', lat: 12.9, lon: 77.612), stop('a', lat: 12.9, lon: 77.618));
      expect([for (final p in same) (p[1] * 1000).round()], [77612, 77618]);
      expect(sliceShape(const [], stop('b'), stop('a')), isEmpty);
    });

    test('a road used both ways gives the pass in the riding direction', () {
      final shape = [for (final x in [0, 1, 2, 3, 2, 1, 0]) [12.9, 77.60 + x / 100]];
      List<int> cut(double b, double a) =>
          [for (final p in sliceShape(shape, stop('b', lat: 12.9, lon: b), stop('a', lat: 12.9, lon: a))) (p[1] * 1000).round()];
      expect(cut(77.605, 77.615), [77605, 77610, 77615]);
      expect(cut(77.615, 77.605), [77615, 77610, 77605]);
    });
  });
}
