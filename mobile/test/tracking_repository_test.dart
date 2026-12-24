import 'package:bmtc_live/data/datasources/location_device.dart';
import 'package:bmtc_live/data/datasources/notifications_local.dart';
import 'package:bmtc_live/data/repositories/tracking_repository_impl.dart';
import 'package:bmtc_live/domain/entities/entities.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes.dart';

class _Notes extends NotificationsLocal {
  final shown = <String>[];
  @override
  Future<void> init() async {}
  @override
  Future<bool> requestPermission() async => true;
  @override
  Future<void> show(int id, String title, String body) async => shown.add(body);
}

class _Device extends LocationDevice {
  @override
  Future<void> startBackground() async {}
  @override
  Future<void> stopBackground() async {}
}

void main() {
  late FakeLive live;
  late FakeRoutes routes;
  late _Notes notes;
  late FakeActivities activities;
  TrackingRepositoryImpl repo(WidgetTester t) {
    SharedPreferences.setMockInitialValues({});
    live = FakeLive();
    routes = FakeRoutes();
    routes.routes['r'] =
        RouteInfo(id: 'r', name: '1', from: '', to: '', tags: const [], shape: const [], stops: [for (final s in 'abc'.split('')) stop(s)]);
    return TrackingRepositoryImpl(
        live: live, routes: routes, activities: activities = FakeActivities(), notifications: notes = _Notes(),
        location: _Device(), now: t.binding.clock.now);
  }

  TrackRequest request({String? vehicle}) => TrackRequest(
      routeNo: '1', headsign: 'C', routeIds: const ['r', 'r2'], boardStop: stop('b'), vehicleKey: vehicle, serviceTag: 'AC');

  testWidgets('with Live Activities off the bus is tracked, and kept, all the same', (t) async {
    final r = repo(t);
    activities.off = true;
    final bus = await r.track(request(vehicle: 'v'));
    expect(r.current, [bus]);
    expect(bus.activityId, isNull);
    expect((await SharedPreferences.getInstance()).getString('bmtc.tracked.v1'), contains(bus.id));
    await r.untrack(bus.id);
    expect(r.current, isEmpty);
  });

  testWidgets('a chosen vehicle that never reports is replaced by the next live bus', (t) async {
    final r = repo(t), now = t.binding.clock.now;
    live.eta('b', 'r', 'ghost', 60, now().subtract(const Duration(days: 46)));
    final bus = await r.track(request(vehicle: 'ghost'));
    void report() => live.eta('b', 'r2', 'real', 900, now());
    for (var i = 0; i < 4; i++) {
      report();
      await t.pump(const Duration(seconds: 10));
    }
    expect(bus.state.eta, isNull, reason: 'still waiting for the chosen bus');
    report();
    await t.pump(const Duration(seconds: 10));
    expect(bus.state.status, BusStatus.approaching);
    expect(bus.state.eta, isNotNull);
    await r.untrack(bus.id);
  });

  testWidgets('a frozen bus is held for two minutes, then given up', (t) async {
    final r = repo(t), now = t.binding.clock.now;
    live.eta('b', 'r', 'v', 1200, now());
    final bus = await r.track(request(vehicle: 'v'));
    await t.pump(const Duration(seconds: 5));
    final eta = bus.state.eta!;
    await t.pump(const Duration(seconds: 60));
    expect(bus.state.eta!.difference(eta).inSeconds.abs(), lessThanOrEqualTo(1), reason: 'an old reading does not slide');
    for (var i = 0; i < 30; i++) {
      await t.pump(const Duration(seconds: 5));
    }
    expect(bus.state.status, isNot(BusStatus.departed));
    for (var i = 0; i < 6; i++) {
      await t.pump(const Duration(seconds: 5));
    }
    expect(bus.state.status, BusStatus.noBus);
    await r.untrack(bus.id);
  });

  testWidgets('a live bus past the stop has departed', (t) async {
    final r = repo(t), now = t.binding.clock.now;
    live.eta('b', 'r', 'v', 30, now());
    live.bus(liveBus('v', 'r', now(), next: 'b'));
    final bus = await r.track(request(vehicle: 'v'));
    await t.pump(const Duration(seconds: 5));
    expect(bus.state.status, BusStatus.arriving);
    expect(notes.shown, ['Arriving at B now']);
    live.eta('b', 'r', 'v', -1, now());
    live.bus(liveBus('v', 'r', now(), next: 'c'));
    await t.pump(const Duration(seconds: 5));
    expect(bus.state.status, BusStatus.departed);
    expect(activities.ended, ['activity']);
    await t.pump(const Duration(minutes: 6));
    expect(r.current, isEmpty);
  });

  testWidgets('each alert comes once, even when the bus waits at the stop and its ETA jumps', (t) async {
    final r = repo(t), now = t.binding.clock.now;
    live.eta('b', 'r', 'v', 290, now());
    live.bus(liveBus('v', 'r', now(), next: 'b'));
    final bus = await r.track(request(vehicle: 'v'));
    for (final eta in [280, 320, 200, 50, 75, 40, 0, 65, for (var i = 0; i < 20; i++) 0]) {
      live.eta('b', 'r', 'v', eta, now());
      live.bus(liveBus('v', 'r', now(), next: 'b'));
      await t.pump(const Duration(seconds: 15));
    }
    expect(notes.shown, ['5 min from B', 'Arriving at B now']);
    await r.untrack(bus.id);
  });
}
