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
