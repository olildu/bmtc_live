import 'dart:async';
import 'dart:io';

import 'package:bmtc_live/core/di.dart';
import 'package:bmtc_live/core/failure.dart';
import 'package:bmtc_live/data/datasources/bmtc_api_remote.dart';
import 'package:bmtc_live/data/repositories/journey_repository_impl.dart';
import 'package:bmtc_live/data/repositories/route_repository_impl.dart';
import 'package:bmtc_live/data/repositories/timetable_repository_impl.dart';
import 'package:bmtc_live/domain/entities/entities.dart';
import 'package:bmtc_live/domain/logic/nearby_logic.dart';
import 'package:bmtc_live/domain/usecases/usecases.dart';
import 'package:bmtc_live/presentation/nearby/nearby_cubit.dart';
import 'package:bmtc_live/presentation/plan/plan_cubit.dart';
import 'package:bmtc_live/presentation/timetable/timetable_cubits.dart';
import 'package:bmtc_live/presentation/track_route/route_cubit.dart';
import 'package:bmtc_live/presentation/track_route/route_search_cubit.dart';
import 'package:bmtc_live/scenes/fakes.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'fakes.dart';

final _raw = RegExp(r'exception|error|null|[{}<>_]|http|instance|socket|\d{3}|TimeoutE|Type|Format');

void _friendly(Failure? f) {
  expect(f, isNotNull);
  for (final s in [f!.title, f.message, '$f']) {
    expect(s.trim(), isNotEmpty);
    expect(s, isNot(matches(_raw)));
    expect(s, isNot(contains('—')));
  }
  expect(f.title.length, lessThan(34));
}

final _nasty = <String, (Object, FailureKind)>{
  'SocketException': (const SocketException('Failed host lookup: x', osError: OSError('nodename', 8)), FailureKind.offline),
  'refused': (const SocketException('Connection refused', osError: OSError('Connection refused', 61)), FailureKind.server),
  'ClientException': (http.ClientException('Connection closed before full header was received'), FailureKind.offline),
  'TimeoutException': (TimeoutException('x', const Duration(seconds: 25)), FailureKind.slow),
  'HandshakeException': (const HandshakeException('CERTIFICATE_VERIFY_FAILED'), FailureKind.server),
  'FormatException': (const FormatException('Unexpected character', '<html>'), FailureKind.server),
  'PlatformException': (PlatformException(code: 'start_failed', message: 'ActivityKit 500'), FailureKind.unknown),
  'TypeError': (TypeError(), FailureKind.unknown),
  'old Failure': (const Failure('Server error 502 {"error":null}'), FailureKind.unknown),
};

void main() {
  test('every kind has friendly words', () {
    for (final k in FailureKind.values) {
      _friendly(Failure.of(k));
    }
    _friendly(trackLimit);
  });

  test('raw errors become the right kind, in friendly words', () {
    for (final MapEntry(key: name, value: (e, kind)) in _nasty.entries) {
      final f = Failure.from(e);
      expect(f.kind, kind, reason: name);
      _friendly(f);
    }
  });

  test('a bad answer from the server says nothing of what was in it', () async {
    Future<Failure> ask(http.Response r) async {
      try {
        await BmtcApiRemote(MockClient((_) async => r)).get('/api/plan', const {});
      } on Failure catch (f) {
        return f;
      }
      throw StateError('no failure');
    }

    for (final r in [
      http.Response('<html>502 Bad Gateway</html>', 502),
      http.Response('<html>Sign in to the Wi-Fi</html>', 200),
      http.Response('{"error":"upstream failed: TypeError at plan.js"}', 200),
    ]) {
      final f = await ask(r);
      expect(f.kind, FailureKind.server);
      _friendly(f);
    }
    expect((await ask(http.Response('', 404))).kind, FailureKind.nothing);
  });

  const place = Place(name: 'P', lat: 12.9, lon: 77.6), other = Place(name: 'Q', lat: 13, lon: 77.7);
  final row = NearbyRow(routeNo: '1', headsign: 'X', boardStop: stop('s'), routeIds: const ['r'], tags: const []);

  Future<void> everyCubit(WidgetTester t) async {
    Future<void> done(BlocBase<Object?> c) {
      c.close();
      return t.pump();
    }

    final near = NearbyCubit();
    await near.load();
    _friendly(near.state.error);
    _friendly(await near.track(row));
    await done(near);

    final plan = PlanCubit();
    await plan.setFrom(place);
    await plan.setTo(other);
    _friendly(plan.state.error);
    plan.search('x');
    await t.pump(const Duration(seconds: 1));
    _friendly(plan.state.searchError);
    expect(plan.state.searching, isFalse);
    _friendly(await plan.track());
    await done(plan);

    final route = RouteCubit('r');
    await route.load();
    _friendly(route.state.error);
    _friendly(await route.track());
    await done(route);

    final search = RouteSearchCubit()..changed('500');
    await t.pump(const Duration(seconds: 1));
    _friendly(search.state.error);
    await search.retry();
    _friendly(search.state.error);
    await done(search);

    final times = TimetableCubit(routeNo: 'G', to: '');
    await times.load();
    _friendly(times.state.error);
    await done(times);

    final night = NightCubit();
    await night.load();
    _friendly(night.state.error);
    await done(night);

    final between = BetweenCubit();
    await between.setFrom(place);
    await between.setTo(other);
    _friendly(between.state.error);
    await done(between);
  }

  for (final MapEntry(key: name, value: (e, _)) in _nasty.entries) {
    testWidgets('$name through every cubit', (t) async {
      await useScene(SceneData(fails: {for (final b in Broken.values) if (b != Broken.location) b: e}));
      await everyCubit(t);
      await useScene(SceneData(fails: {Broken.location: e}));
      final near = NearbyCubit(), plan = PlanCubit(), between = BetweenCubit();
      await near.load();
      await plan.setTo(other);
      await between.setTo(other);
      near.state.noLocation ? _friendly(near.state.error) : fail('no location expected');
      _friendly(plan.state.error);
      _friendly(between.state.error);
      near.close();
      plan.close();
      between.close();
      await t.pump(const Duration(seconds: 1));
    });
  }

  testWidgets('an HTML page with a 502 through every cubit', (t) async {
    await useScene(SceneData(fails: {Broken.track: const Failure('502')}));
    final api = BmtcApiRemote(MockClient((_) async => http.Response('<html>502 Bad Gateway</html>', 502)));
    final routes = RouteRepositoryImpl(api), trips = JourneyRepositoryImpl(api), times = TimetableRepositoryImpl(api);
    sl.allowReassignment = true;
    sl
      ..registerFactory(() => GetNearby(routes))
      ..registerFactory(() => GetRoute(routes))
      ..registerFactory(() => SearchRoutes(routes))
      ..registerFactory(() => FindTrips(trips))
      ..registerFactory(() => SearchPlaces(trips))
      ..registerFactory(() => FindTimetables(times))
      ..registerFactory(() => GetNightBuses(times))
      ..registerFactory(() => FindScheduledBuses(times));
    sl.allowReassignment = false;
    await everyCubit(t);
  });

  testWidgets('a failed refresh keeps the rows, a retry asks for the same place, and taps do not stack', (t) async {
    final f = await Fakes.register();
    f.routes.near = [NearbyRoute(routeId: '1', name: '1', headsign: 'X', boardStop: stop('s'))];
    final c = NearbyCubit(now: t.binding.clock.now);
    await c.loadAround(13, 77.5);
    f.routes.fails = const SocketException('x');
    await c.loadAround(13.1, 77.5);
    expect((c.state.rows.length, c.state.error?.kind, c.state.loading), (1, FailureKind.offline, false));
    f.routes.fails = null;
    f.routes.nearbyCalls.clear();
    c.retry();
    c.retry();
    await t.pump();
    expect(f.routes.nearbyCalls, [(lat: 13.1, lon: 77.5)]);
    expect((c.state.rows.length, c.state.error), (1, null));
    f.routes.nearbyCalls.clear();
    c.load();
    c.load();
    await t.pump();
    expect(f.routes.nearbyCalls.length, 1);
    c.close();
    await t.pump(const Duration(seconds: 1));
  });
}
