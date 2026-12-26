// The smallest case of each bug the stress runs of 24 Dec 2026 found. Each states what a rider should see.
// ignore_for_file: avoid_print
import 'package:bmtc_live/domain/entities/entities.dart';
import 'package:bmtc_live/domain/entities/journey.dart';
import 'package:bmtc_live/domain/entities/live_trip.dart';
import 'package:bmtc_live/domain/entities/trip.dart';
import 'package:bmtc_live/domain/logic/live_logic.dart' show Arrival;
import 'package:bmtc_live/domain/logic/own_planner.dart';
import 'package:bmtc_live/domain/logic/trip_logic.dart';
import 'package:flutter_test/flutter_test.dart';

import 'lab.dart';
import 'trips.dart';
import 'world.dart';

/// A town trip with one bus (the 500-A, at the stop from 630 s to 642 s) and the next one far behind.
World quietTown([Cfg? cfg]) => townTrip((cfg ?? Cfg())..headway = 1500);

void main() {
  const debug = bool.fromEnvironment('TRACE');
  void show(World w) {
    if (debug) print(w.trace());
  }

  List<String> codes(World w) => [for (final f in w.findings) f.code];

  group('the phone stands still', () {
    test('B1 waiting at the stop for the next bus is not a ride, and never an arrival', () {
      final w = quietTown();
      final l = w.legs.first as BusLegTruth, stop = move(l.boardAt, 4, 3), home = (lat: w.start.from.lat, lon: w.start.from.lon);
      // Walks to the stop, is there at 500 s, lets the 500-A go at 642 s and stays.
      w.script = (t) => t < 300 ? (Act.home, home) : (t < 500 ? (Act.walkToStop, mix(home, stop, (t - 300) / 200)) : (Act.atStop, stop));
      w.run(maxSecs: 1800);
      show(w);
      final riding = w.steps.where((s) => s.riding).firstOrNull, arrived = w.steps.where((s) => s.card.phase == TripPhase.arrived).firstOrNull;
      expect(riding, isNull, reason: 'at ${riding?.t}s the card says "${riding?.card.title}" (${riding?.card.foot}) while they stand at the stop');
      expect(arrived, isNull, reason: 'at ${arrived?.t}s the card says "${arrived?.card.title}" while they stand at the stop');
    });

    test('B2 a bus missed while standing at the stop is said within a minute', () {
      final w = quietTown();
      final l = w.legs.first as BusLegTruth, stop = move(l.boardAt, 4, 3), home = (lat: w.start.from.lat, lon: w.start.from.lon);
      w.script = (t) => t < 300 ? (Act.home, home) : (t < 500 ? (Act.walkToStop, mix(home, stop, (t - 300) / 200)) : (Act.atStop, stop));
      w.run(maxSecs: 1100);
      show(w);
      final left = l.buses.first.depart[l.board], missed = w.steps.where((s) => s.t > left && s.card.phase == TripPhase.missedBus).firstOrNull;
      expect(missed, isNotNull, reason: 'never said');
      expect(missed!.t - left, lessThan(60));
    });

    test('B3 driven 1.5 km off the route after the bus left: off route or missed, not a ride', () {
      final w = quietTown();
      final l = w.legs.first as BusLegTruth, stop = move(l.boardAt, 4, 3), gone = l.buses.first.depart[l.board];
      // At the stop from the start; 20 s after the bus has left, 1.5 km north in two minutes, and stays there.
      w.script = (t) => t < gone + 20 ? (Act.atStop, stop) : (Act.gaveUp, move(stop, 0, 1500 * ((t - gone - 20) / 120).clamp(0.0, 1.0)));
      w.run(maxSecs: 2400);
      show(w);
      final riding = w.steps.where((s) => s.t > gone + 140 && s.riding).firstOrNull;
      expect(riding, isNull, reason: 'at ${riding?.t}s: "${riding?.card.title}" / ${riding?.card.foot}, 1.5 km from the road');
      expect(w.steps.any((s) => s.card.phase == TripPhase.offRoute || s.card.phase == TripPhase.missedBus), isTrue);
      expect(w.steps.any((s) => s.card.phase == TripPhase.arrived), isFalse, reason: 'said arrived, 5 km away');
    });

    test('B4 waiting on the platform is not riding the train, and the right train is not "you passed your stop"', () {
      final lab = Lab.load();
      final t = realTrips(lab, day: '2026-12-22', clock: '08:30', pairs: 90, perShape: 5)['bus+metro']![2];
      final w = t.world(Cfg()..seed = 102, lead: 300 + 102 * 37 % 420)
        ..run()
        ..judge();
      show(w);
      expect(codes(w), isNot(contains('saysOnTrainWhileOnPlatform')), reason: '${w.findings}');
      expect(codes(w), isNot(contains('passedStopNotPassed')), reason: '${w.findings}');
    });
  });

  test('B5 getting straight onto the second bus is not "Get off now, you passed your stop"', () {
    // The 600 is at the stop 10 s after the 500 gets there: off one bus and onto the next.
    final w = townTwoBuses(Cfg(), gapSecs: 10)
      ..run()
      ..judge();
    show(w);
    expect(w.rides.map((r) => r.bus.key), ['500-A', '600-A']);
    expect(codes(w), isNot(contains('passedStopNotPassed')), reason: '${w.findings}');
    expect(codes(w), isNot(contains('legBehind')), reason: '${w.findings}');
  });

  test('B6 "Get off next stop" comes before the stop when the feed is 45 s old and the phone knows where it is', () {
    final w = townTrip(Cfg()
      ..lag = 45
      ..gps = 'good')
      ..run()
      ..judge();
    show(w);
    expect(codes(w), isNot(contains('getOffSaidLateOrNever')), reason: '${w.findings}');
  });

  test('B7 a long last walk round a block is not "Off your route"', () {
    // 1.4 km as the crow flies, walked as two sides of a square.
    final w = townTrip(Cfg()..detour = 1.41, workOff: 1400)
      ..run()
      ..judge();
    show(w);
    expect(codes(w), isNot(contains('offRouteOnRoute')), reason: '${w.findings}');
  });

  group('controls: the same stories pass when the simulator gives the app what it needs, so the faults are not the simulator\'s', () {
    test('a good trip in the town has nothing wrong with it', () {
      final w = townTrip(Cfg())
        ..run()
        ..judge();
      expect(w.findings, isEmpty);
      expect(w.steps.last.card.phase, TripPhase.arrived);
    });

    test('B1 and B2 with a fix every 5 s even standing still: missed is said in under a minute, and no ride is made up', () {
      final w = quietTown(Cfg()..gps = 'good');
      final l = w.legs.first as BusLegTruth, stop = move(l.boardAt, 4, 3), home = (lat: w.start.from.lat, lon: w.start.from.lon);
      w.script = (t) => t < 300 ? (Act.home, home) : (t < 500 ? (Act.walkToStop, mix(home, stop, (t - 300) / 200)) : (Act.atStop, stop));
      w.run(maxSecs: 1800);
      final left = l.buses.first.depart[l.board], missed = w.steps.where((s) => s.t > left && s.card.phase == TripPhase.missedBus).first;
      expect(missed.t - left, lessThan(60));
      expect(w.steps.any((s) => s.riding || s.card.phase == TripPhase.arrived), isFalse);
    });

    test('B5 with a minute between the buses', () {
      final w = townTwoBuses(Cfg(), gapSecs: 90)
        ..run()
        ..judge();
      expect(codes(w), isNot(contains('passedStopNotPassed')));
      expect(codes(w), isNot(contains('legBehind')));
    });
  });

  group('planning', () {
    test('B8 no plan makes you wait over two hours at a change', () {
      final lab = Lab.load(), at = DateTime.parse('2026-12-22T21:30:00+05:30').toLocal();
      final (from, to) = lab.pairs(150, 7)[6];
      lab.begin(at);
      final waits = <String>[];
      for (final t in lab.engine.plan(from, to, at)) {
        for (var k = 1; k < t.legs.length; k++) {
          final mins = t.legs[k].dep.difference(t.legs[k - 1].arr).inMinutes;
          if (mins > 120) waits.add('${t.legs.map((l) => l is PlannerBus ? l.route : 'metro').join(' > ')}: $mins min at change $k');
        }
      }
      expect(waits, isEmpty);
    });

    test('B9 leaving now, a change to a timetabled bus keeps the planner\'s 3 minutes', () {
      const a = Place(name: 'A', lat: 12.90, lon: 77.60), z = Place(name: 'Z', lat: 12.99, lon: 77.60);
      Stop s(String id, double lat) => Stop(id: id, name: id, lat: lat, lon: 77.60);
      Ride ride(String no, double from, double to) => Ride(
          routeId: no, routeNo: no, routeIds: [no], tags: const [], board: s('$no-on', from), alight: s('$no-off', to), walkStart: 0, walkEnd: 0, rideSecs: 600);
      final now = DateTime.parse('2026-12-22T10:00:00+05:30'), first = ride('1', 12.90, 12.95), second = ride('2', 12.95, 12.99);
      // The first bus is live and 5 min away, so it is at the change at 10:15:00. The second leaves at 10:15 and at 10:25.
      final j = scorePlan(TripPlan(key: 'k', legs: [PlanBus(first), PlanBus(second)]),
          from: a,
          to: z,
          net: null,
          arrivals: (r) => identical(r, first) ? [const Arrival(eta: 300, vehicleKey: 'v', routeId: '1')] : const [],
          drops: (_) => const {},
          timetable: (r) => identical(r, second) ? const [(615, 10), (625, 10)] : const [],
          now: now)!;
      final change = j.segs[1] as BusSeg, spare = change.dep!.difference(j.segs[0].arr!).inSeconds - change.walkBefore;
      expect(spare, greaterThanOrEqualTo(180), reason: 'the planner (raptor.dart changeSecs) never offers under 180 s; this journey has $spare s');
    });
  });
}
