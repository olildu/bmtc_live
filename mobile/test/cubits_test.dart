import 'dart:async';


import 'package:bmtc_live/core/di.dart';
import 'package:bmtc_live/core/geo.dart';
import 'package:bmtc_live/domain/entities/entities.dart';
import 'package:bmtc_live/domain/entities/hail.dart';
import 'package:bmtc_live/domain/entities/journey.dart';
import 'package:bmtc_live/domain/entities/trip.dart';
import 'package:bmtc_live/domain/repositories/journey_repository.dart';
import 'package:bmtc_live/domain/usecases/usecases.dart';
import 'package:bmtc_live/domain/logic/plan_logic.dart';
import 'package:bmtc_live/presentation/nearby/nearby_cubit.dart';
import 'package:bmtc_live/presentation/plan/plan_cubit.dart';
import 'package:bmtc_live/presentation/track_route/route_cubit.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';

const _s = Duration(seconds: 1);

// Awaiting a cancel or close directly never returns under the fake clock.
Future<void> _close(WidgetTester t, BlocBase<Object?> c) {
  c.close();
  return t.pump();
}

class _Hails implements HailRepository {
  final List<TripPlan> found;
  _Hails(this.found);
  @override
  Future<List<TripPlan>> hailTrips(Place from, Place to, HailKind kind, {DateTime? at}) async => found;
}

void main() {
  group('NearbyCubit', () {
    NearbyRoute r(String id, String name, String at) =>
        NearbyRoute(routeId: id, name: name, headsign: 'X', tags: const ['Ordinary'], boardStop: stop(at, lat: 12.972));

    testWidgets('groups IDs, hides ghosts, and drops a bus that freezes without sending anything', (t) async {
      final f = await Fakes.register(), now = t.binding.clock.now;
      f.routes.near = [r('1', '500-D', 's'), r('2', '500-D HBLB', 's'), r('3', '335-E', 's')];
      f.live.eta('s', '1', 'ghost', 30, now().subtract(const Duration(days: 46)));
      f.live.eta('s', '2', 'soon', 60, now());
      f.live.eta('s', '2', 'later', 900, now());
      f.live.bus(liveBus('later', '2', now()));
      final c = NearbyCubit(now: now);
      await c.load();
      await t.pump(_s);
      expect(c.state.rows.length, 2);
      final row = c.state.rows.first;
      expect((row.routeNo, row.walkSecs), ('500-D', 217));
      expect(row.routeIds, ['1', '2']);
      expect([for (final a in row.arrivals) a.vehicleKey], ['soon', 'later']);
      expect(row.catchable?.vehicleKey, 'later');
      expect([for (final b in c.state.buses) (b.routeNo, b.bus.key)], [('500-D', 'later')]);
      expect((c.state.quietRows, c.state.stopName), (1, 'S'));
      expect(await c.track(row), isNull);
      expect(f.tracking.requests.single.routeIds, ['1', '2']);
      expect(f.tracking.requests.single.vehicleKey, 'later');
      await t.pump(const Duration(seconds: 110));
      await t.pump(_s);
      expect(c.state.rows.every((r) => r.arrivals.isEmpty), isTrue);
      await _close(t, c);
      expect(f.live.open, isEmpty);
    });

    testWidgets('emits at most twice a second', (t) async {
      final f = await Fakes.register(), now = t.binding.clock.now;
      f.routes.near = [r('1', '1', 's')];
      final c = NearbyCubit(now: now);
      await c.load();
      var n = 0;
      final sub = c.stream.listen((_) => n++);
      for (var i = 0; i < 100; i++) {
        f.live.eta('s', '1', 'v', 500 - i, now());
        await t.pump(const Duration(milliseconds: 20));
      }
      expect(n, inInclusiveRange(2, 4));
      sub.cancel();
      await _close(t, c);
    });

    testWidgets('reloads 400 m away, but not in a searched area', (t) async {
      final f = await Fakes.register();
      final c = NearbyCubit(now: t.binding.clock.now);
      await c.load();
      await c.moved((lat: 12.973, lon: 77.64));
      expect(f.routes.nearbyCalls.length, 1);
      f.location.at = (lat: 12.975, lon: 77.64);
      await t.pump(const Duration(seconds: 31));
      await t.pump(_s);
      expect(f.routes.nearbyCalls.last, (lat: 12.975, lon: 77.64));
      await c.loadAround(13.1, 77.5);
      expect((c.state.isArea, c.state.center), (true, (lat: 13.1, lon: 77.5)));
      await c.moved((lat: 12.9, lon: 77.64));
      expect(f.routes.nearbyCalls.length, 3);
      await c.load();
      expect((c.state.isArea, c.state.center), (false, f.location.at));
      await _close(t, c);
    });

    testWidgets('no location', (t) async {
      final f = await Fakes.register();
      f.location.at = null;
      final c = NearbyCubit(now: t.binding.clock.now);
      await c.load();
      expect((c.state.noLocation, c.state.loading), (true, false));
      await _close(t, c);
    });
  });

  group('RouteCubit', () {
    Future<Fakes> setup() async {
      final f = await Fakes.register();
      f.routes.routes['r'] = RouteInfo(
          id: 'r', name: '500-D', from: 'A', to: 'Hebbal', tags: const ['Vajra'], shape: const [],
          stops: [for (var i = 0; i < 20; i++) stop('s$i', lat: 12.90 + i / 100)]);
      f.routes.ids = ['r', 'r2'];
      return f;
    }

    // The other direction, from the first stop's end: its stops are c0..c9, and it is listed as the reverse of this route.
    void reverse(Fakes f, {String to = 'A'}) {
      f.routes.found = [RouteSummary(id: 'back', name: '500-D', from: 'Hebbal', to: to)];
      f.routes.routes['back'] = RouteInfo(
          id: 'back', name: '500-D', from: 'Hebbal', to: 'A', tags: const [], shape: const [], stops: [for (var i = 0; i < 10; i++) stop('c$i')]);
      f.routes.groups['c0'] = ['back', 'back2'];
    }

    /// A bus at the first stop, on the other direction's trip that has ended there.
    LiveBus parked(String key, DateTime ts) => LiveBus(
        key: key, routeId: 'back', vNo: key, lat: 12.90, lon: 77.64, halted: true, nextStopId: 'c9', ts: ts);

    testWidgets('shows the whole group, your stop and its arrivals, and tracks with every ID', (t) async {
      final f = await setup(), now = t.binding.clock.now;
      f.live.bus(liveBus('own', 'r', now(), next: 's2'));
      f.live.bus(liveBus('variant', 'r2', now(), next: 's9'));
      f.live.bus(liveBus('elsewhere', 'r2', now(), next: 'zz'));
      f.live.bus(liveBus('stale', 'r', now().subtract(const Duration(minutes: 3)), next: 's1'));
      f.live.bus(liveBus('gone', 'r', now().subtract(const Duration(days: 46)), next: 's1'));
      f.live.eta('s7', 'r', 'own', 400, now());
      f.live.eta('s7', 'r2', 'variant', 10, now());
      final c = RouteCubit('r', now: now);
      await c.load();
      await t.pump(_s);
      expect(f.routes.pairs.length, 3);
      expect(c.state.routeIds, ['r', 'r2']);
      expect([for (final b in c.state.buses) (b.bus.key, b.stale)], [('stale', true), ('own', false), ('variant', false)]);
      expect(c.state.yourStop?.id, 's7');
      expect([for (final a in c.state.arrivals) a.vehicleKey], ['own']);
      expect((await c.track(vehicleKey: 'variant'))?.message, contains('already passed'));
      expect(await c.track(), isNull);
      final q = f.tracking.requests.single;
      expect(q.routeIds, ['r', 'r2']);
      expect((q.vehicleKey, q.boardStop.id, q.serviceTag), ('own', 's7', 'AC'));
      c.setYourStop(c.state.route!.stops[3]);
      expect(f.live.open.keys.where((k) => k.startsWith('etas')), unorderedEquals(['etas:s3:r', 'etas:s3:r2']));
      await _close(t, c);
      expect(f.live.open, isEmpty);
    });

    testWidgets('a bus parked at the first stop on the other direction waits there, in no bus or arrival list', (t) async {
      final f = await setup(), now = t.binding.clock.now;
      reverse(f);
      f.live.bus(parked('p', now()));
      f.live.eta('s7', 'r', 'p', 400, now());
      final c = RouteCubit('r', focusStopId: 's7', now: now);
      await c.load();
      await t.pump(_s);
      await t.pump(_s);
      expect([for (final w in c.state.waiting) w.bus.key], ['p']);
      expect(c.state.buses, isEmpty);
      expect(c.state.arrivals, isEmpty);
      expect(c.state.routeIds, ['r', 'r2']);
      expect(f.live.open.keys, contains('routes:back'));
      expect((await c.track(vehicleKey: 'p'))?.message, contains('not left'));
      expect(f.tracking.requests, isEmpty);
      await _close(t, c);
      expect(f.live.open, isEmpty);
    });

    testWidgets('once a bus with the same plate reports on this direction, it moves to the buses and leaves the waiting', (t) async {
      final f = await setup(), now = t.binding.clock.now;
      reverse(f);
      f.live.bus(parked('p', now()));
      final c = RouteCubit('r', now: now);
      await c.load();
      await t.pump(_s);
      await t.pump(_s);
      expect(c.state.waiting, hasLength(1));
      // A new trip has a new key; the old trip keeps reporting for a while.
      f.live.bus(LiveBus(key: 'p2', routeId: 'r', vNo: 'p', lat: 12.93, lon: 77.64, halted: false, nextStopId: 's2', ts: now()));
      await t.pump(_s);
      expect([for (final b in c.state.buses) b.bus.key], ['p2']);
      expect(c.state.waiting, isEmpty);
      await _close(t, c);
    });

    testWidgets('a reverse lookup that never answers holds up neither the screen nor tracking', (t) async {
      final f = await setup(), now = t.binding.clock.now;
      reverse(f);
      f.routes.searchHeld = Completer<void>().future;
      f.live.bus(liveBus('own', 'r', now(), next: 's2'));
      f.live.eta('s7', 'r', 'own', 400, now());
      final c = RouteCubit('r', focusStopId: 's7', now: now);
      await c.load();
      await t.pump(_s);
      expect(c.state.loading, isFalse);
      expect([for (final a in c.state.arrivals) a.vehicleKey], ['own']);
      expect(await c.track(), isNull);
      await _close(t, c);
    });

    testWidgets('a reverse lookup that fails or finds nothing leaves the screen as before', (t) async {
      final now = t.binding.clock.now;
      for (final arrange in <void Function(Fakes)>[
        (f) {},
        (f) => f.routes.searchFails = 'down',
        (f) => reverse(f, to: 'Elsewhere'),
        (f) {
          reverse(f);
          f.routes.routes.remove('back');
        },
      ]) {
        final f = await setup();
        arrange(f);
        f.live.bus(parked('p', now()));
        final c = RouteCubit('r', now: now);
        await c.load();
        await t.pump(_s);
        await t.pump(_s);
        expect(c.state.waiting, isEmpty);
        expect(c.state.routeIds, ['r', 'r2']);
        expect(c.state.buses, isEmpty);
        expect(f.routes.pairs.length, 3);
        expect(f.live.open.keys.where((k) => k.startsWith('routes:')), unorderedEquals(['routes:r', 'routes:r2']));
        await _close(t, c);
        expect(f.live.open, isEmpty);
      }
    });

    testWidgets('a followed bus is watched at its next 10 stops under its own ID, as it moves', (t) async {
      final f = await setup(), now = t.binding.clock.now;
      f.location.at = null;
      f.live.bus(liveBus('v', 'r2', now(), next: 's2'));
      f.live.eta('s2', 'r2', 'v', 30, now());
      f.live.eta('s3', 'r2', 'v', 90, now());
      final c = RouteCubit('r', focusBusKey: 'v', focusStopId: 's5', now: now);
      await c.load();
      await t.pump(_s);
      await t.pump(_s);
      List<String> watched() => [for (final k in f.live.open.keys) if (k.startsWith('etas:') && k.endsWith(':r2')) k.split(':')[1]];
      expect(watched(), unorderedEquals([for (var i = 2; i < 12; i++) 's$i']));
      expect(c.state.yourStop?.id, 's5');
      expect([for (final u in c.state.upcoming.take(3)) (u.stop.id, u.eta)], [('s2', 29), ('s3', 89), ('s4', null)]);
      f.live.bus(liveBus('v', 'r2', now(), next: 's14'));
      await t.pump(_s);
      expect(watched(), unorderedEquals(['s5', for (var i = 14; i < 20; i++) 's$i']));
      await _close(t, c);
    });
  });

  group('PlanCubit', () {
    Ride ride(String id, {int walk = 60, num? fare}) => Ride(
        routeId: id, routeNo: id, routeIds: [id, '${id}b'], tags: const ['Ordinary'], board: stop('on$id', lat: 12.9, lon: 77.605),
        alight: stop('off$id', lat: 12.9, lon: 77.615), walkStart: walk, walkEnd: 60, rideSecs: 600, fare: fare);

    Future<Fakes> setup() async {
      final f = await Fakes.register();
      f.journeys.rides = [ride('a', fare: 30), ride('b', walk: 30, fare: 10), ride('c')];
      for (final id in ['a', 'b', 'c']) {
        f.routes.routes[id] = RouteInfo(id: id, name: id, from: '', to: 'End', tags: const [], stops: const [],
            shape: const [[12.9, 77.60], [12.9, 77.61], [12.9, 77.62]]);
      }
      return f;
    }

    testWidgets('scores live, keeps the selected ride through a reorder, slices and tracks it', (t) async {
      final f = await setup(), now = t.binding.clock.now;
      f.live.eta('ona', 'ab', 'va', 300, now());
      f.live.eta('offa', 'ab', 'va', 700, now());
      f.live.eta('onb', 'b', 'vb', 600, now());
      final c = PlanCubit(now: now);
      await c.setTo(const Place(name: 'There', lat: 12.9, lon: 77.62));
      expect(f.journeys.from?.name, 'My location');
      await t.pump(_s);
      List<String> order() => [for (final o in c.state.options) o.ride.routeNo];
      expect(order(), ['a', 'b', 'c']);
      expect((c.state.option!.rideSecs, c.state.option!.liveRide), (400, true));
      expect(c.state.segment.length, 3);
      c.select(1);
      f.live.eta('onb', 'b', 'vb', 60, now());
      await t.pump(_s);
      expect(order(), ['b', 'a', 'c']);
      expect(c.state.selected, 0);
      c.setSort(PlanSort.cheapest);
      expect(order(), ['b', 'a', 'c']);
      expect(await c.track(), isNull);
      final q = f.tracking.requests.single;
      expect(q.routeIds, ['b', 'bb']);
      expect((q.vehicleKey, q.headsign, q.boardStop.id), ('vb', 'End', 'onb'));
      await _close(t, c);
      expect(f.live.open, isEmpty);
    });

    testWidgets('to the airport with no KIA-4A running: a bike to Tin Factory for the live KIA-8, 26 km away', (t) async {
      await setup();
      final f = await Fakes.register(), now = t.binding.clock.now;
      const clinic = Place(name: 'MM Clinic', lat: 12.97435, lon: 77.63858), airport = Place(name: 'Airport', lat: 13.1989, lon: 77.7068);
      Ride bus(String no, double lat, double lon) => Ride(routeId: no, routeNo: no, routeIds: [no], tags: const ['Vayu Vajra'], board: stop('on$no', lat: lat, lon: lon),
          alight: stop('off$no', lat: 13.1985, lon: 77.7065), walkStart: 300, walkEnd: 60, rideSecs: 5400, fare: 350);
      final k4 = bus('KIA-4A', 12.9735, 77.6400), k7 = bus('KIA-7A', 12.9610, 77.6380), k8 = bus('KIA-8', 12.9968, 77.6695);
      TripPlan plan(Ride r, {bool bike = true}) => TripPlan(key: '${bike ? 'HS:' : ''}${r.routeNo}', legs: [PlanBus(r, dep: now().add(const Duration(minutes: 40)), arr: now().add(const Duration(minutes: 130)))],
          hailStart: bike ? HailPart.over(HailKind.bike, distanceM(clinic.lat, clinic.lon, r.board.lat, r.board.lon), now(), careful: true) : null);
      f.journeys.rides = [k4];
      sl.registerFactory(() => FindHailTrips(_Hails([plan(k7), plan(k8)])));
      f.live.eta('onKIA-8', 'KIA-8', 'v8', 2700, now());
      f.live.eta('offKIA-8', 'KIA-8', 'v8', 8100, now());
      f.live.bus(liveBus('v8', 'KIA-8', now()));
      final c = PlanCubit(now: now)..setHail(HailKind.bike);
      await c.setFrom(clinic);
      await c.setTo(airport);
      await t.pump(_s);
      await t.pump(_s);
      final j = c.state.journeys.firstWhere((j) => j.arriveAt != null);
      expect(j.hailStart?.kind, HailKind.bike);
      expect((j.segs.single as BusSeg).option.ride.routeNo, 'KIA-8');
      expect(c.state.whole, isNotNull);
      await _close(t, c);
    });

    testWidgets('place search is debounced', (t) async {
      final f = await setup();
      final c = PlanCubit(now: t.binding.clock.now);
      for (final q in ['k', 'ko', 'kor']) {
        c.search(q);
        await t.pump(const Duration(milliseconds: 100));
      }
      await t.pump(_s);
      expect(f.journeys.searches, ['kor']);
      expect((c.state.searching, c.state.places.single.name), (false, 'kor'));
      await _close(t, c);
    });

    testWidgets('no location is reported, and a typed start works without it', (t) async {
      final f = await setup();
      f.location.at = null;
      final c = PlanCubit(now: t.binding.clock.now);
      const p = Place(name: 'P', lat: 1, lon: 1);
      await c.setTo(p);
      expect((c.state.noLocation, c.state.loading), (true, false));
      await c.setFrom(p);
      expect((c.state.noLocation, c.state.planned, c.state.options.length), (false, true, 3));
      await _close(t, c);
    });
  });
}
