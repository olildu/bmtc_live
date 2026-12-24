import 'dart:convert';
import 'dart:io';

import 'package:bmtc_live/data/datasources/bmtc_api_remote.dart';
import 'package:bmtc_live/data/models/metro_dto.dart';
import 'package:bmtc_live/data/repositories/journey_repository_impl.dart';
import 'package:bmtc_live/domain/entities/entities.dart';
import 'package:bmtc_live/domain/entities/journey.dart';
import 'package:bmtc_live/domain/entities/trip.dart';
import 'package:bmtc_live/domain/logic/journey_logic.dart';
import 'package:bmtc_live/domain/logic/live_logic.dart';
import 'package:bmtc_live/domain/logic/plan_logic.dart';
import 'package:bmtc_live/domain/logic/timetable_logic.dart';
import 'package:bmtc_live/domain/logic/trip_logic.dart';
import 'package:bmtc_live/presentation/plan/plan_cubit.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'fakes.dart';

/// A trimmed answer of the planner for Indiranagar to the airport, taken on 20 December 2026.
final _json = File('test/fixtures/plan_airport.json').readAsStringSync();
const _from = Place(name: 'Indiranagar', lat: 12.9719, lon: 77.6412);
const _to = Place(name: 'Airport', lat: 13.1989, lon: 77.7068);

void main() {
  final net = MetroDto.fromJson(jsonDecode(File('assets/metro.json').readAsStringSync()) as Map<String, dynamic>);
  final now = DateTime.parse('2026-12-22T13:00:00+05:30');
  late List<http.Request> calls;
  JourneyRepositoryImpl repo() {
    calls = [];
    return JourneyRepositoryImpl(BmtcApiRemote(MockClient((r) async {
      calls.add(r);
      if (r.url.path == '/api/plan') return http.Response(_json, 200);
      if (r.url.path == '/api/direct') {
        Map<String, Object> s(String id) => {'id': id, 'name': id, 'lat': 12.97, 'lon': 77.64};
        return http.Response(
            jsonEncode([for (final n in ['KIA-9', 'KIA-9 X', 'KIA-4A']) {'routeId': n, 'name': n, 'board': s('a'), 'alight': s('b')}]), 200);
      }
      // Every pair is also run by a second ID of KIA-8A and by some other route.
      return http.Response(
          jsonEncode({
            for (final p in r.url.queryParameters['p']!.split(','))
              p: [{'routeId': 'twin', 'name': 'KIA-8A DEPOT'}, {'routeId': 'other', 'name': '999'}],
          }),
          200);
    })));
  }

  Journey? score(TripPlan p, {Map<String, int> eta = const {}, DateTime? start, int age = 0, bool metro = true, List<(int, int)> times = const []}) => scorePlan(p,
      timetable: (_) => times,
      from: _from,
      to: _to,
      net: metro ? net : null,
      now: now,
      start: start,
      arrivals: (r) => liveArrivals({
            if (eta[r.routeNo] case final e?)
              'v${r.routeNo}': (routeId: r.routeId, eta: EtaReading(e, now.subtract(Duration(seconds: age)))),
          }, const {}, now),
      drops: (_) => const {});

  String shape(TripPlan p) => [for (final l in p.legs) l is PlanBus ? l.ride.routeNo : 'metro'].join('+');

  test('the planner answer keeps every kind of trip', () async {
    final found = await repo().trips(_from, _to);
    expect(found.rides.map((r) => r.routeNo), contains('KIA-4A'));
    expect([for (final p in found.plans) if (p.remainingM == null) shape(p)], containsAll(['metro+KIA-8A', 'metro+281-AP', 'MF-5+KIA-4A']));
    expect(found.plans.every((p) => p.legs.length > 1), isTrue);
    expect(found.plans.where((p) => p.remainingM != null).map((p) => p.remainingM), [4076, 4076, 4076]);
    final ride = found.plans.firstWhere((p) => shape(p) == 'metro+KIA-8A').rides.single;
    expect(ride.routeIds, contains('twin'));
    expect(ride.routeIds, isNot(contains('other')));
    expect(calls.singleWhere((c) => c.url.path == '/api/group').url.queryParameters['p']!.split(',').length, lessThanOrEqualTo(30));
  });

  test('direct buses come once per route number', () async {
    expect([for (final r in await repo().directRides(_from, _to)) r.routeNo], ['KIA-9', 'KIA-4A']);
  });

  test('metro then bus: an unseen bus is estimated, a live one is not, a frozen one never counts', () async {
    final p = (await repo().trips(_from, _to)).plans.firstWhere((p) => shape(p) == 'metro+KIA-8A');
    final j = score(p)!, m = j.segs.first as MetroSeg, b = j.segs.last as BusSeg;
    expect((j.kind, m.leg.lineName, j.estimated, j.liveBus), (TripKind.busMetro, 'Purple', true, null));
    expect(j.leaveIn, greaterThanOrEqualTo(0));
    expect(b.dep!.difference(m.arr!), greaterThanOrEqualTo(unseenBusWait));
    expect(j.arriveAt, b.arr!.add(Duration(seconds: j.walkEnd)));

    final live = score(p, eta: {'KIA-8A': 5400})!;
    expect((live.estimated, live.liveBus?.ride.routeNo), (false, 'KIA-8A'));
    expect(live.segs.last.dep, now.add(const Duration(seconds: 5400)));
    final soon = score(p, eta: {'KIA-8A': 60})!, o = (soon.segs.last as BusSeg).option;
    expect((soon.estimated, soon.liveBus, soon.trackable, o.seen?.eta), (true, null, o, 60), reason: 'it passes before the train gets there');
    expect(o.missedBy, m.arr!.difference(now).inSeconds + b.walkBefore - 60);
    expect(j.trackable, isNull);
    expect(score(p, eta: {'KIA-8A': 5400}, age: 200)!.estimated, isTrue, reason: 'it stopped reporting');
    expect(score(p, metro: false), isNull);
  });

  test('an unseen later bus leaves when the timetable says, not after a guessed wait', () async {
    final p = (await repo().trips(_from, _to)).plans.firstWhere((p) => shape(p) == 'metro+KIA-8A');
    final at = (score(p)!.segs.last.dep!).subtract(unseenBusWait), ready = minuteNow(at);
    final j = score(p, times: [(60, 90), (ready + 25, 94), (ready + 90, 94)])!, b = j.segs.last as BusSeg;
    expect((b.scheduled, b.estimated, b.option.rideSecs), (true, false, 94 * 60));
    expect(b.dep!.difference(at).inMinutes, inInclusiveRange(24, 25));
    expect(score(p, times: [(60, 90)]), isNull, reason: 'no more today');
  });

  test('a live bus that comes too soon is the timetabled one closest to it', () {
    DateTime t(String hm) => DateTime.parse('2026-12-22T$hm:00+05:30');
    const times = [(786, 94), (836, 94), (901, 94)]; // 13:06, 13:56, 15:01
    expect(nextTimetabled(times, t('13:53'))!.$1, t('13:56').toLocal());
    expect(nextTimetabled(times, t('13:53'), missedAt: t('13:47'))!.$1, t('15:01').toLocal());
    expect(nextTimetabled(const [], t('13:53')), isNull);
    expect(nextTimetabled(const [(10, 60)], t('23:50'))!.$1, t('23:50').add(const Duration(minutes: 20)).toLocal());
  });

  test('only a missing first bus leaves a trip without times', () async {
    final p = (await repo().trips(_from, _to)).plans.firstWhere((p) => shape(p) == 'MF-5+KIA-4A');
    final none = score(p, eta: {'KIA-4A': 5000})!;
    expect((none.arriveAt, none.leaveIn, none.segs.first.dep, none.kind), (null, null, null, TripKind.transfer));
    final j = score(p, eta: {'MF-5': 900})!;
    expect((j.arriveAt != null, j.estimated, j.liveBus?.ride.routeNo), (true, true, 'MF-5'));
    expect((j.segs.first as BusSeg).estimated, isFalse);
    final late = score(p, eta: {'MF-5': 5})!;
    expect((late.arriveAt, late.trackable?.seen?.eta, late.trackable?.bus), (null, 5, null));
  });

  test('leaving later uses the planner times that fit, else a guess', () {
    final start = now.add(const Duration(hours: 3)), dep = start.add(const Duration(minutes: 20));
    Ride r(String id) => Ride(routeId: id, routeNo: id, routeIds: [id], tags: const [], board: stop(id), alight: stop('off$id'), walkStart: 0, walkEnd: 0, rideSecs: 600);
    TripPlan plan(DateTime at) => TripPlan(key: 'k', legs: [PlanBus(r('a'), dep: at, arr: at.add(const Duration(minutes: 12))), PlanBus(r('b'))]);
    final j = score(plan(dep), start: start, eta: {'a': 12000})!;
    final [a as BusSeg, b as BusSeg] = j.segs;
    expect((a.scheduled, a.dep, a.option.rideSecs, a.option.bus), (true, dep, 720, null), reason: 'live buses say nothing 3 hours ahead');
    expect((b.estimated, b.dep!.isAfter(a.arr!)), (true, true));
    final late = score(plan(now), start: start)!;
    expect(((late.segs.first as BusSeg).scheduled, late.estimated, late.arriveAt != null), (false, true, true));
  });

  test('a trip costs what its rides cost, a guess when one is, and nothing is said when one is unknown', () {
    final start = now.add(const Duration(hours: 3));
    Ride r(String id, num? fare, {bool about = false}) => Ride(routeId: id, routeNo: id, routeIds: [id], tags: const [], board: stop(id), alight: stop('off$id'),
        walkStart: 0, walkEnd: 0, rideSecs: 600, fare: fare, fareAbout: about);
    String? fare(Ride a, Ride b, {num? total}) => score(TripPlan(key: 'k', fare: total, legs: [PlanBus(a), PlanBus(b)]), start: start)!.fareText;
    expect(fare(r('a', 10), r('b', 35)), '₹45');
    expect(fare(r('a', 10), r('b', 35, about: true)), 'about ₹45');
    expect(fare(r('a', 10), r('b', null)), isNull);
    expect(fare(r('a', 10), r('b', 35), total: 40), '₹40', reason: "Chalo's own total");
  });

  test('a trip that stops short has no walk at the end', () async {
    final p = (await repo().trips(_from, _to)).plans.firstWhere((p) => p.remainingM != null);
    final j = score(p, eta: {p.rides.first.routeNo: 900})!;
    expect((j.walkEnd, j.remainingM, j.arriveAt == j.segs.last.arr), (0, 4076, true));
  });

  test('the same rides from two sources are one journey', () async {
    final j = score((await repo().trips(_from, _to)).plans.firstWhere((p) => p.legs.first is PlanMetro))!;
    List<Journey> build({bool metro = true}) => buildJourneys(rides: const [], stationRides: const [], net: metro ? net : null,
        from: _from, to: _to, walkMaxMins: 15, sort: PlanSort.fastest, now: now, trips: [j, j]);
    expect(build().where((x) => x.signature == j.signature).length, 1);
    expect(build(metro: false), isEmpty);
  });

  test('the same bus to two stops is shown once, as the sooner arrival', () async {
    final plans = (await repo().trips(_from, _to)).plans.where((p) => shape(p) == 'metro+KIA-8A').toList();
    expect(plans.length, 2);
    final both = [for (final p in plans) score(p, eta: {'KIA-8A': 5400})!]..sort((a, b) => a.arriveAt!.compareTo(b.arriveAt!));
    expect([for (final j in dedupe(both)) j.key], [both.first.key]);
    expect(dedupe(both, keep: both.last.key).length, 2, reason: 'the opened one stays');
  });

  testWidgets('two-bus trips are offered, shown when nothing else can be caught, and switched on', (t) async {
    final f = await Fakes.register();
    Ride r(String id) => Ride(routeId: id, routeNo: id, routeIds: [id], tags: const [], board: stop('on$id', lat: 12.972, lon: 77.641),
        alight: stop('off$id', lat: 13.0, lon: 77.65), walkStart: 60, walkEnd: 60, rideSecs: 600);
    for (final id in ['a', 'd', 'x', 'y', 'z']) {
      f.routes.routes[id] = RouteInfo(id: id, name: id, from: '', to: 'End', tags: const [], stops: const [], shape: const [[12.97, 77.64], [13.0, 77.65]]);
    }
    f.location.at = (lat: _from.lat, lon: _from.lon);
    f.journeys
      ..rides = [r('a')]
      ..direct = [r('a'), r('d')]
      ..plans = [
        TripPlan(key: 'P:two', legs: [PlanBus(r('x')), PlanBus(r('y'))]),
        TripPlan(key: 'R:near', legs: [PlanBus(r('x')), PlanBus(r('z'))], remainingM: 900),
      ];
    var at = now;
    final c = PlanCubit(now: () => at);
    await c.setTo(_to);
    f.live.eta('ona', 'a', 'va', 900, at);
    f.live.eta('onx', 'x', 'vx', 900, at);
    await t.pump(const Duration(seconds: 1));
    expect([for (final j in c.state.journeys) j.bus!.ride.routeNo], ['a', 'd']);
    expect((c.state.twoBusHidden, c.state.twoBusOnly, c.state.settled, c.state.closer.single.remainingM), (1, false, false, 900));

    // The only simple bus freezes; the two-bus trip's is still reporting.
    at = now.add(const Duration(seconds: 120));
    f.live.eta('onx', 'x', 'vx', 900, at);
    await t.pump(const Duration(seconds: 7));
    expect((c.state.settled, c.state.twoBusOnly, c.state.journeys.first.key), (true, true, 'P:two'));
    expect(await c.track(), isNull);
    expect(f.tracking.requests.single.routeNo, 'x');

    c.setIncludeTwoBus(true);
    expect((c.state.includeTwoBus, c.state.twoBusOnly, c.state.twoBusHidden), (true, false, 0));
    c.close();
    await t.pump();
    expect(f.live.open, isEmpty);
  });
}
