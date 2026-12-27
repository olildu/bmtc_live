import 'package:bmtc_live/core/di.dart';
import 'package:bmtc_live/domain/entities/entities.dart';
import 'package:bmtc_live/domain/entities/saved.dart';
import 'package:bmtc_live/domain/usecases/usecases.dart';
import 'package:bmtc_live/presentation/saved_cubit.dart';
import 'package:bmtc_live/presentation/shell/nav.dart';
import 'package:bmtc_live/presentation/track_route/route_view.dart';
import 'package:bmtc_live/presentation/tracking/tracking_cubit.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'fakes.dart';

void main() {
  waitingTests();
  testWidgets('the map frames the coming bus even when its arrival loads after the bus', (t) async {
    final f = await Fakes.register();
    sl
      ..registerFactory(() => WatchTrackedBuses(f.tracking))
      ..registerLazySingleton(Nav.new)
      ..registerLazySingleton(() => SavedCubit(const Saved()));
    const stops = [
      Stop(id: 'a', name: 'A', lat: 12.90, lon: 77.60),
      Stop(id: 'b', name: 'B', lat: 12.95, lon: 77.60),
      Stop(id: 'c', name: 'C', lat: 13.00, lon: 77.60),
    ];
    f.routes.routes['r'] = const RouteInfo(id: 'r', name: '1', from: 'A', to: 'C', tags: [], shape: [], stops: stops);
    await t.pumpWidget(BlocProvider(
        create: (_) => TrackingCubit(),
        child: const MaterialApp(home: Scaffold(body: RouteView(RouteRef('r', stopId: 'c', no: '1', to: 'C'))))));
    await t.pump(const Duration(seconds: 1));
    final map = sl<Nav>().map, now = DateTime.now();
    f.live.bus(LiveBus(key: 'bus', routeId: 'r', vNo: 'KA1', lat: 12.93, lon: 77.60, halted: false, nextStopId: 'b', ts: now));
    await t.pump(const Duration(seconds: 1));
    await t.pump();
    final before = map.scene.value;
    expect(before.buses.length, 1);
    expect(before.fit.length, 4, reason: 'your stop and the whole route, so the bus is in view');
    f.live.eta('c', 'r', 'bus', 600, now);
    await t.pump(const Duration(seconds: 1));
    await t.pump();
    final after = map.scene.value;
    expect(after.fit, [(lat: 13.0, lon: 77.6), (lat: 12.93, lon: 77.6)]);
    expect(after.key, isNot(before.key), reason: 'the camera only moves when the key changes');
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 1));
  });
}

/// Route 1 with [stops] stops, the first at S0, and a parked-bus fixture for its other direction.
Future<Fakes> waitingFixture({int stops = 3}) async {
  final f = await Fakes.register();
  sl
    ..registerFactory(() => WatchTrackedBuses(f.tracking))
    ..registerLazySingleton(Nav.new)
    ..registerLazySingleton(() => SavedCubit(const Saved()));
  f.location.at = null;
  f.routes.routes['r'] = RouteInfo(
      id: 'r', name: '1', from: 'S0', to: 'S${stops - 1}', tags: const [], shape: const [], stops: [for (var i = 0; i < stops; i++) stop('s$i', lat: 12.90 + i / 100)]);
  f.routes.routes['back'] = RouteInfo(
      id: 'back', name: '1', from: 'S${stops - 1}', to: 'S0', tags: const [], shape: const [], stops: [for (var i = 0; i < 3; i++) stop('c$i', lat: 12.90 + i / 100)]);
  f.routes.found = const [RouteSummary(id: 'back', name: '1', from: 'S${2}', to: 'S0')];
  f.routes.groups['c0'] = const ['back'];
  return f;
}

/// A bus standing at S0, on the other direction's trip.
LiveBus parkedAt(String key, {DateTime? ts, String? vNo}) => LiveBus(
    key: key, routeId: 'back', vNo: vNo ?? key, lat: 12.90, lon: 77.64, halted: true, nextStopId: 'c2', ts: ts ?? DateTime.now());

Future<void> pumpRoute(WidgetTester t, {String? stopId}) async {
  await t.pumpWidget(BlocProvider(
      create: (_) => TrackingCubit(),
      child: MaterialApp(home: Scaffold(body: RouteView(RouteRef('r', stopId: stopId, no: '1', to: 'S2'))))));
  await t.pump(const Duration(seconds: 1));
  await t.pump(const Duration(seconds: 1));
}

void waitingTests() {
  testWidgets('a bus parked at the first stop is noted there and is not counted as live', (t) async {
    final f = await waitingFixture();
    f.live.bus(parkedAt('p', vNo: 'KA57F1234'));
    await pumpRoute(t);
    expect(find.text('KA57F1234 waiting here'), findsOneWidget);
    expect(find.text('0 live buses on this route'), findsOneWidget);
  });

  testWidgets('several parked buses are counted at the first stop', (t) async {
    final f = await waitingFixture();
    f.live.bus(parkedAt('p'));
    f.live.bus(parkedAt('q'));
    await pumpRoute(t);
    expect(find.text('2 buses waiting here'), findsOneWidget);
  });

  testWidgets('a quiet parked bus is shown as last seen there', (t) async {
    final f = await waitingFixture();
    f.live.bus(parkedAt('p', vNo: 'KA57F1234', ts: DateTime.now().subtract(const Duration(minutes: 4))));
    await pumpRoute(t);
    expect(find.text('KA57F1234, last seen here 4 min ago'), findsOneWidget);
  });

  testWidgets('quiet parked buses are not counted as waiting', (t) async {
    final f = await waitingFixture(), old = DateTime.now().subtract(const Duration(minutes: 9));
    f.live.bus(parkedAt('p', ts: old));
    f.live.bus(parkedAt('q', ts: old));
    await pumpRoute(t);
    expect(find.text('2 buses last seen here'), findsOneWidget);
    f.live.bus(parkedAt('n', vNo: 'KA57F1234'));
    await t.pump(const Duration(seconds: 1));
    await t.pump();
    expect(find.text('KA57F1234 waiting here'), findsOneWidget);
  });

  testWidgets('when the first stop is your stop, the note keeps Your stop first', (t) async {
    final f = await waitingFixture();
    f.live.bus(parkedAt('p', vNo: 'KA57F1234'));
    await pumpRoute(t, stopId: 's0');
    expect(find.text('Your stop, KA57F1234 waiting here'), findsOneWidget);
  });

  testWidgets('with the first stops collapsed, a line above the control says what waits there', (t) async {
    final f = await waitingFixture(stops: 12);
    f.live.bus(parkedAt('p'));
    await pumpRoute(t, stopId: 's11');
    expect(find.text('Show 2 earlier stops'), findsOneWidget);
    expect(find.text('1 bus waiting at S0'), findsOneWidget);
  });

  testWidgets('a parked bus is drawn on the map without a pill, and tapping it follows nothing', (t) async {
    final f = await waitingFixture();
    f.live.bus(parkedAt('p'));
    await pumpRoute(t);
    final scene = sl<Nav>().map.scene.value;
    expect([for (final b in scene.buses) (b.key, b.label, b.faded)], [('p', '', false)]);
    scene.onBus!('p');
    await t.pump(const Duration(seconds: 1));
    expect(find.text('0 live buses on this route'), findsOneWidget, reason: 'the title stays as with no bus followed');
    expect(find.textContaining('Finding your bus'), findsNothing);
  });
}
