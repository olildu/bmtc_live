import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bmtc_live/core/di.dart';
import 'package:bmtc_live/core/ist.dart';
import 'package:bmtc_live/data/models/metro_dto.dart';
import 'package:bmtc_live/domain/entities/entities.dart';
import 'package:bmtc_live/domain/entities/journey.dart';
import 'package:bmtc_live/domain/entities/timetable.dart';
import 'package:bmtc_live/domain/logic/journey_logic.dart';
import 'package:bmtc_live/domain/logic/live_logic.dart';
import 'package:bmtc_live/domain/logic/metro_logic.dart';
import 'package:bmtc_live/domain/logic/plan_logic.dart';
import 'package:bmtc_live/domain/repositories/metro_repository.dart';
import 'package:bmtc_live/domain/repositories/timetable_repository.dart';
import 'package:bmtc_live/domain/usecases/usecases.dart';
import 'package:bmtc_live/presentation/map/map_scene.dart';
import 'package:bmtc_live/presentation/plan/plan_cubit.dart';
import 'package:bmtc_live/presentation/plan/plan_view.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';

class _Metro implements MetroRepository {
  final MetroNetwork net;
  _Metro(this.net);
  @override
  Future<MetroNetwork> load() async => net;
}

class _Times implements TimetableRepository {
  final List<BetweenService> found;
  final ends = <String>[];
  _Times(this.found);
  @override
  Future<List<BetweenService>> between(Place from, Place to) async {
    ends.add(to.name);
    return found;
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

void main() {
  final net = MetroDto.fromJson(jsonDecode(File('assets/metro.json').readAsStringSync()) as Map<String, dynamic>);
  final now = DateTime.parse('2026-12-22T09:00:00+05:30');
  final idn = net.station('IDN')!, mg = net.station('MAGR')!;
  Place at(String name, double lat, double lon) => Place(name: name, lat: lat, lon: lon);
  final from = at('From', idn.lat + .003, idn.lon), to = at('To', mg.lat + .002, mg.lon);

  Ride ride(String id, {int walk = 120, num? fare, int rideSecs = 600}) => Ride(
      routeId: id, routeNo: id, routeIds: [id], tags: const [], board: stop('on$id', lat: from.lat, lon: from.lon),
      alight: stop('off$id', lat: idn.lat, lon: idn.lon), walkStart: walk, walkEnd: 90, rideSecs: rideSecs, fare: fare);
  RideOption live(Ride r, int? eta) =>
      scoreRide(r, [if (eta != null) Arrival(eta: eta, vehicleKey: 'v', routeId: r.routeId)], const {}, now);

  List<Journey> build({List<RideOption> rides = const [], List<RideOption> toIdn = const [], int walk = 15, String? keep,
          PlanSort sort = PlanSort.fastest, DateTime? when, bool metro = true}) =>
      buildJourneys(rides: rides, stationRides: [for (final o in toIdn) (option: o, stationId: 'IDN')], net: metro ? net : null,
          from: from, to: to, walkMaxMins: walk, sort: sort, now: when ?? now, keep: keep);

  test('a direct bus carries its live times', () {
    final j = build(rides: [live(ride('a', fare: 20), 300)], metro: false).single, s = j.segs.single;
    expect((j.key, j.leaveIn, j.walkSecs, j.fare, j.bus?.ride.routeNo), (rideKey(ride('a')), 180, 210, 20, 'a'));
    expect((s.dep, s.arr), (now.add(const Duration(seconds: 300)), now.add(const Duration(seconds: 900))));
    expect(j.arriveAt, now.add(const Duration(seconds: 990)));
  });

  test('metro leaves time to enter the station', () {
    final j = build().firstWhere((j) => j.key == 'M:IDN>MAGR'), m = j.segs.single as MetroSeg;
    expect(j.bus, isNull);
    expect(j.leaveIn, m.leg.dep.difference(now).inSeconds - j.walkStart - 180);
    expect(j.leaveIn, greaterThanOrEqualTo(0));
    expect((j.fare, m.toName, m.walkBefore), (net.fare('IDN', 'MAGR'), mg.name, j.walkStart));
    expect(build(when: DateTime.parse('2026-12-23T02:00:00+05:30')), isEmpty);
  });

  test('a bus to the metro catches a train after it, best 2 only', () {
    final rides = [for (final (i, id) in ['a', 'b', 'c', 'd'].indexed) live(ride(id), 300 + 600 * i)];
    final all = build(toIdn: rides).where((j) => j.bus != null).toList();
    expect(all.length, 2);
    final j = all.first, m = j.segs.last as MetroSeg, r = j.bus!.ride;
    expect(r.routeNo, 'a');
    expect(m.leg.dep.difference(j.segs.first.arr!).inSeconds, greaterThanOrEqualTo(90 + 180));
    expect(j.walkSecs, r.walkStart + r.walkEnd + j.walkEnd);
    expect(j.arriveAt, m.leg.arr.add(Duration(seconds: j.walkEnd)));
    expect(j.fare, isNull, reason: 'the bus fare is unknown');
  });

  test('a selected journey stays when its bus goes, last and without times', () {
    final o = [live(ride('a'), 300)], key = build(toIdn: o).firstWhere((j) => j.bus != null).key;
    final gone = [live(ride('a'), null)];
    expect(build(toIdn: gone).any((j) => j.bus != null), isFalse);
    final j = build(toIdn: gone, keep: key).last;
    expect((j.key, j.arriveAt, j.leaveIn, j.segs.first.dep), (key, null, null, null));
  });

  test('sorting keeps journeys without a bus last, and the walk limit hides far stops', () {
    final rides = [live(ride('a', walk: 60, fare: 5), null), live(ride('b', walk: 300, fare: 10), 400), live(ride('c', fare: 30), 300)];
    List<String> order(PlanSort s, {int walk = 15}) =>
        [for (final j in build(rides: rides, sort: s, walk: walk, metro: false)) j.bus!.ride.routeNo];
    expect(order(PlanSort.fastest), ['c', 'b', 'a']);
    expect(order(PlanSort.cheapest), ['b', 'c', 'a']);
    expect(order(PlanSort.leastWalking), ['c', 'b', 'a']);
    expect(order(PlanSort.fastest, walk: 4), ['c', 'a']);
  });

  BetweenService times(String no, List<(int, int)> trips, {double north = 0}) => BetweenService(
      name: no, boardStop: 'x', boardAt: (lat: from.lat + north, lon: from.lon), alightStop: 'y', trips: trips);

  test('the timetable gives the first trip after the walk, the next day if need be', () {
    final when = DateTime.parse('2026-12-22T10:00:00+05:30');
    final all = [times('A SHORT', [(602, 20), (601, 20), (660, 25)]), times('b', [(603, 5)]), times('a', [(604, 5)], north: .01)];
    final o = scheduleRide(ride('a'), all, when, now)!;
    expect((o.scheduledDep, o.rideSecs, o.bus), (DateTime.parse('2026-12-22T10:02:00+05:30').toLocal(), 1200, null));
    expect((o.leaveIn, o.totalSecs), (3600, 3600 + 120 + 1200 + 90));
    final late = scheduleRide(ride('a'), [times('a', [(1445, 10), (300, 10)])], DateTime.parse('2026-12-22T23:59:00+05:30'), now)!;
    expect(late.scheduledDep!.isAtSameMomentAs(DateTime.parse('2026-12-23T00:05:00+05:30')), isTrue);
    expect(scheduleRide(ride('z'), all, when, now), isNull);
  });

  test('a live bus must come after you get there later', () {
    final o = scoreRide(ride('a'), [for (final e in [300, 1000]) Arrival(eta: e, vehicleKey: '$e', routeId: 'a')], const {}, now, wait: 600);
    expect((o.bus?.vehicleKey, o.leaveIn), ('1000', 880));
  });

  test('metro later starts from that time', () {
    final start = now.add(const Duration(hours: 2));
    final j = metroJourneys(net, from, to, 15, start, now).first;
    expect(j.segs.first.dep!.difference(start).inSeconds, greaterThanOrEqualTo(j.walkStart + 180));
    expect(j.leaveIn, inInclusiveRange(7200, 7200 + 1800));
  });

  test('stations worth a bus ride are reachable and not the one you walk to', () {
    final s = boardingStations(net, from, at('W', net.station('WHTM')!.lat, net.station('WHTM')!.lon));
    expect(s.length, 3);
    expect(s.any((x) => x.id == 'IDN'), isFalse);
  });

  group('PlanCubit', () {
    Future<(Fakes, PlanCubit)> setup() async {
      final f = await Fakes.register();
      sl.registerFactory(() => LoadMetro(_Metro(net)));
      f.location.at = (lat: from.lat, lon: from.lon);
      f.journeys
        ..rides = [ride('a', fare: 20)]
        ..stationRides = [(ride: ride('m'), stationId: 'IDN')];
      for (final id in ['a', 'm']) {
        f.routes.routes[id] = RouteInfo(id: id, name: id, from: '', to: 'End', tags: const [], stops: const [],
            shape: [[from.lat, from.lon], [idn.lat, idn.lon]]);
        f.live.eta('on$id', id, 'v$id', 300, now);
      }
      return (f, PlanCubit(now: () => now));
    }

    testWidgets('lists buses, metro and both, and toggles metro', (t) async {
      final (f, c) = await setup();
      await c.setTo(to);
      await t.pump(const Duration(seconds: 1));
      bool has(bool Function(Journey) test) => c.state.journeys.any(test);
      bool combo(Journey j) => j.bus != null && j.segs.length > 1;
      expect(f.journeys.askedStations, isNotEmpty);
      expect((has(combo), has((j) => j.bus == null), has((j) => j.key == rideKey(ride('a')))), (true, true, true));
      expect(c.state.fromPos, (lat: from.lat, lon: from.lon));

      final key = c.state.journeys.firstWhere(combo).key;
      c.selectJourney(key);
      await t.pump(const Duration(seconds: 1));
      expect(c.state.journey?.key, key);
      expect(c.state.segments[rideKey(ride('m'))], hasLength(2));
      expect(await c.track(), isNull);
      expect(f.tracking.requests.single.routeNo, 'm');

      c.setIncludeMetro(false);
      expect((c.state.includeMetro, c.state.journeys.single.bus?.ride.routeNo), (false, 'a'));
      expect(f.live.open.keys.where((k) => k.contains('onm')), isEmpty);
      c.setIncludeMetro(true);
      expect(has(combo), isTrue);
      c.setWalkMax(1);
      expect(has((j) => j.bus != null), isFalse);
      c.close();
      await t.pump();
    });

    testWidgets('the map keeps the trip it shows until the road of a better one is there', (t) async {
      final (f, c) = await setup();
      final roads = _SlowRoads();
      sl.unregister<GetRoute>();
      sl.registerFactory(() => GetRoute(roads));
      c.setIncludeMetro(false);
      f.journeys.rides = [ride('a'), ride('b')];
      await c.setTo(to);
      await t.pump(const Duration(seconds: 1));
      String no(Journey? j) => j?.bus?.ride.routeNo ?? '';
      Iterable<SceneLine> roadsOn(Journey? j) => tripScene(c.state, j, 'plan').lines.where((l) => !l.dashed);
      expect((no(c.state.journeys.first), c.state.mapped), ('a', null));
      expect(roadsOn(c.state.journeys.first), isEmpty);

      final bend = [[from.lat, from.lon], [from.lat, idn.lon], [idn.lat, idn.lon]];
      roads.waits['a']!.complete(RouteInfo(id: 'a', name: 'a', from: '', to: '', tags: const [], stops: const [], shape: bend));
      await t.pump();
      expect((no(c.state.mapped), roadsOn(c.state.mapped).single.points.length), ('a', 3));

      f.live.eta('onb', 'b', 'vb', 150, now);
      await t.pump(const Duration(seconds: 1));
      expect((no(c.state.journeys.first), no(c.state.mapped)), ('b', 'a'));
      roads.waits['b']!.completeError(StateError('no network'));
      await t.pump();
      expect((no(c.state.mapped), roadsOn(c.state.mapped).single.points.length), ('b', 2));
      c.close();
      await t.pump();
    });

    testWidgets('leaving later uses live buses for half an hour, then the timetable', (t) async {
      final (f, c) = await setup();
      final repo = _Times([times('a', [(720, 20)]), times('m', [(725, 20)])]);
      sl.registerFactory(() => FindScheduledBuses(repo));
      await c.setTo(to);
      await t.pump(const Duration(seconds: 1));
      expect(repo.ends, isEmpty);
      Journey direct() => c.state.journeys.firstWhere((j) => j.key == rideKey(ride('a')));

      c.setWhen(now.add(const Duration(minutes: 2)));
      await t.pump();
      expect((direct().scheduled, direct().leaveIn), (false, 180));
      expect(repo.ends, ['To', 'Indiranagar']);

      final noon = DateTime.parse('2026-12-22T11:55:00+05:30');
      c.setWhen(noon);
      await t.pump();
      final j = direct();
      expect((c.state.when, j.scheduled, (j.segs.single as BusSeg).scheduled, j.bus?.bus), (noon, true, true, null));
      expect(istClock(j.segs.single.dep!), '12:00');
      final both = c.state.journeys.firstWhere((j) => j.segs.length > 1 && j.bus != null);
      expect((both.scheduled, both.arriveAt != null), (true, true));
      expect(c.state.journeys.every((j) => j.leaveIn! >= noon.difference(now).inSeconds), isTrue);
      expect((await c.track(option: j.bus))?.message, contains('timetable'));
      expect(f.tracking.requests, isEmpty);
      expect(repo.ends.length, 2);

      c.setWhen(now.subtract(const Duration(minutes: 1)));
      expect((c.state.when, direct().scheduled, direct().leaveIn), (null, false, 180));
      c.close();
      await t.pump();
    });

    testWidgets('swaps my location with the destination and back', (t) async {
      final (f, c) = await setup();
      await c.setTo(to);
      await c.swap();
      expect((c.state.from?.name, c.state.to?.name, f.journeys.from?.name), ('To', 'My location', 'To'));
      await c.swap();
      expect((c.state.from, c.state.to?.name), (null, 'To'));
      c.close();
      await t.pump();
    });

    testWidgets('metro still shows when the bus planner fails', (t) async {
      final (f, c) = await setup();
      f.journeys.fail = true;
      await c.setTo(to);
      await t.pump(const Duration(seconds: 1));
      expect((c.state.loading, c.state.error != null, c.state.journeys.isNotEmpty), (false, true, true));
      c.close();
      await t.pump();
    });
  });
}

class _SlowRoads extends FakeRoutes {
  final waits = <String, Completer<RouteInfo>>{};
  @override
  Future<RouteInfo> route(String id) => (waits[id] ??= Completer()).future;
}
