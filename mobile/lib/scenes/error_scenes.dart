import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../core/failure.dart';
import '../domain/entities/entities.dart';
import '../domain/entities/live_trip.dart';
import '../domain/entities/saved.dart';
import '../domain/usecases/usecases.dart';
import '../presentation/kit/problem.dart';
import '../presentation/metro/metro_views.dart';
import '../presentation/nearby/nearby_cubit.dart';
import '../presentation/nearby/nearby_page.dart';
import '../presentation/plan/plan_cubit.dart';
import '../presentation/plan/plan_view.dart';
import '../presentation/search/place_search_page.dart';
import '../presentation/shell/nav.dart';
import '../presentation/timetable/timetable_pages.dart';
import '../presentation/track_route/route_search_page.dart';
import '../presentation/track_route/route_view.dart';
import '../presentation/tracking/tracking_page.dart';
import 'fakes.dart';
import 'scene_kit.dart';

// What really gets thrown, not what is shown.
const _noNet = SocketException('Failed host lookup: bmtc.olildu.dpdns.org', osError: OSError('nodename nor servname provided', 8));
const _down = Failure('/api/plan 502', kind: FailureKind.server);
final _odd = PlatformException(code: 'start_failed', message: 'The operation could not be completed. (ActivityKit error 1.)');

const _work = Place(name: 'Manyata Tech Park', lat: 13.0477, lon: 77.6207);
const _stop = Stop(id: 's1', name: 'Indiranagar 100 Feet Road', lat: 12.9723, lon: 77.6408);

Widget _on(Widget page) => Scaffold(body: page);

Scene _plan(String name, SceneData d, String expect) => Scene(name,
    setUp: () => useScene(d), build: (_) => _on(const PlanPage()), open: (c) => c.read<PlanCubit>().setTo(_work), expect: expect);

Scene _nearby(String name, SceneData d, String expect) =>
    Scene(name, setUp: () => useScene(d), build: (_) => _on(const NearbyPage()), expect: expect);

LiveTrip _trip() => LiveTrip(
    phase: TripPhase.waitBus, badge: '500-D', badgeTag: 'Non-AC', badgeKind: TripPartKind.bus, title: 'Wait at Tin Factory',
    subtitle: 'Towards Central Silk Board', big: '4 min', bigCaption: 'until bus', tone: TripTone.live, foot: '2 stops away, live',
    footTone: TripTone.live, arrival: 'Work 10:14', updatedAt: DateTime.now());

Scene _tracking(String name, String expect, {Set<FailureKind> off = const {}, bool timedOut = false}) => Scene(name,
    setUp: () => useScene(SceneData(trip: timedOut ? null : _trip(), off: off, timedOut: timedOut)),
    build: (_) => _on(const TrackingPage()),
    expect: expect);

/// Every way the app fails, as the user sees it.
final errorScenes = <Scene>[
  _plan('error_plan_offline', const SceneData(fails: {Broken.plan: _noNet}), 'No internet'),
  _plan('error_plan_server', const SceneData(fails: {Broken.plan: _down}), 'Our server is not answering'),
  _plan('error_plan_none', const SceneData(), 'No way found'),
  _plan('error_plan_location_denied', const SceneData(here: null, off: {FailureKind.locationDenied}), 'Location is not allowed'),
  _plan('error_unknown', SceneData(fails: {Broken.plan: TypeError()}), 'Could not plan this trip'),
  Scene('error_place_search',
      setUp: () => useScene(SceneData(fails: {Broken.places: TimeoutException('10 s')})),
      build: (_) => const PlaceSearchPage(hint: 'Where to?'),
      open: (c) => _type('Manyata'),
      expect: 'This is taking too long'),
  _nearby('error_nearby_offline', const SceneData(fails: {Broken.nearby: _noNet}), 'No internet'),
  _nearby('error_nearby_no_updates', const SceneData(near: [NearbyRoute(routeId: 'r', name: '201-A', headsign: 'Majestic', boardStop: _stop)], liveDown: true),
      'No live updates'),
  Scene('error_nearby_old',
      setUp: () {
        final now = DateTime.now(), fails = <Broken, Object>{};
        _breakLater = () => fails[Broken.nearby] = _noNet;
        return useScene(SceneData(
          near: const [NearbyRoute(routeId: 'r', name: '201-A', headsign: 'Majestic', boardStop: _stop)],
          etas: {('s1', 'r'): {'b': EtaReading(570, now)}},
          fails: fails,
        ));
      },
      build: (_) => _on(const NearbyPage()),
      open: (c) => _refresh(c.read<NearbyCubit>()),
      expect: 'These are the buses from before.'),
  _nearby('error_location_off', const SceneData(here: null, off: {FailureKind.locationOff}), 'Location is off'),
  _nearby('error_location_denied', const SceneData(here: null, off: {FailureKind.locationDenied}), 'Location is not allowed'),
  Scene('error_route',
      setUp: () => useScene(const SceneData(fails: {Broken.route: _noNet})),
      build: (_) => _on(const RouteView(RouteRef('r1', no: '500-D', to: 'Central Silk Board'))),
      expect: 'No internet'),
  Scene('error_timetable',
      setUp: () => useScene(const SceneData(fails: {Broken.times: _down})), build: (_) => const NightPage(), expect: 'Our server is not answering'),
  Scene('error_metro',
      setUp: () => useScene(const SceneData(fails: {Broken.metro: FormatException('Unexpected end of input')})),
      build: (_) => _on(const StationView('s')),
      expect: 'Our server is not answering'),
  Scene('error_track_limit',
      setUp: () => useScene(const SceneData()),
      build: (_) => _on(const NearbyPage()),
      open: (c) => showFailure(c, trackLimit),
      kind: 'sheet',
      expect: 'You are tracking 5 buses'),
  Scene('error_reminder_notifications',
      setUp: () => useScene(const SceneData()),
      build: (_) => _on(const TrackingPage()),
      open: (c) => showFailure(c, const Failure.of(FailureKind.notificationsOff)),
      kind: 'sheet',
      expect: 'Notifications are off'),
  Scene('error_trip_start',
      setUp: () => useScene(const SceneData()),
      build: (_) => _on(const TrackingPage()),
      open: (c) => showFailure(c, Failure.from(_odd), what: 'Could not start the trip'),
      kind: 'snackbar',
      expect: 'Could not start the trip. Try again.'),
  _tracking('error_trip_location', 'Turn on location so the trip can follow you.', off: {FailureKind.locationDenied, FailureKind.liveCardOff}),
  _tracking('error_live_card_off', 'Lock screen card is off', off: {FailureKind.liveCardOff}),
  _tracking('error_notifications_off', 'Notifications are off', off: {FailureKind.notificationsOff}),
  _tracking('error_trip_ended', 'Your trip ended', timedOut: true),
  Scene('error_saved_offline',
      setUp: () => useScene(const SceneData(
          saved: Saved(onboarded: true, routes: {'500-D', 'KIA-4'}), fails: {Broken.search: _noNet, Broken.nearby: _noNet})),
      build: (_) => _on(const RoutesPage()),
      expect: 'Tap to try again'),
];

void Function() _breakLater = () {};

/// Loads once, then again with no internet.
Future<void> _refresh(NearbyCubit c) async {
  while (c.state.rows.isEmpty) {
    await Future<void>.delayed(const Duration(milliseconds: 100));
    if (c.isClosed) return;
  }
  _breakLater();
  await c.load();
}

/// Into the only text field on screen.
void _type(String text) {
  void down(Element e) {
    if (e is StatefulElement && e.state is EditableTextState) {
      (e.state as EditableTextState).userUpdateTextEditingValue(TextEditingValue(text: text), SelectionChangedCause.keyboard);
      return;
    }
    e.visitChildren(down);
  }

  WidgetsBinding.instance.rootElement?.visitChildren(down);
}
