import 'package:material_ui/material_ui.dart';

import '../domain/entities/entities.dart';
import '../domain/entities/saved.dart';
import '../domain/entities/timetable.dart';
import '../presentation/nearby/nearby_page.dart';
import '../presentation/onboarding/onboarding_page.dart';
import '../presentation/settings/settings_page.dart';
import '../presentation/timetable/timetable_pages.dart';
import '../presentation/track_route/route_search_page.dart';
import '../presentation/tracking/tracking_page.dart';
import 'fakes.dart';
import 'scene_kit.dart';

const _stop = Stop(id: 's1', name: 'Indiranagar 100 Feet Road', lat: 12.9723, lon: 77.6408);

/// Half a minute past the whole one, so the shown minutes hold for about 30 s after goto.
Duration _mins(int m) => Duration(minutes: m, seconds: 30);

SceneData _nearby(int routes) {
  final now = DateTime.now();
  return SceneData(
    near: [
      for (var i = 0; i < routes; i++)
        NearbyRoute(routeId: 'r$i', name: '${201 + i}-A', headsign: 'Terminal ${i + 1}', boardStop: _stop),
    ],
    buses: {
      for (var i = 0; i < routes; i++)
        'r$i': {
          'b$i': LiveBus(key: 'b$i', routeId: 'r$i', vNo: 'KA01F${1000 + i}', lat: 12.965, lon: 77.64, bearing: 0, halted: false, ts: now),
        },
    },
    etas: {
      for (var i = 0; i < routes; i++) ('s1', 'r$i'): {'b$i': EtaReading(_mins(4 + i).inSeconds, now)},
    },
  );
}

TrackedBus _tracked(String id, String no, BusStatus status, {int? mins, int? stops}) {
  final now = DateTime.now();
  return TrackedBus(
    id: id,
    routeNo: no,
    headsign: 'Majestic',
    routeIds: ['r$id'],
    boardStop: _stop,
    serviceTag: 'Non-AC',
    state: BusState(status: status, eta: mins == null ? null : now.add(_mins(mins)), stopsAway: stops, vehicleReg: 'KA01F1234', updatedAt: now),
  );
}

/// KIA-4 runs both ways, 2 buses are coming to your stop on the way to HAL. G-2 only runs the other way.
SceneData _savedRoutes() {
  final now = DateTime.now();
  RouteInfo r(String id, String no, String from, String to, {bool near = false}) => RouteInfo(
      id: id, name: no, from: from, to: to, tags: const [], shape: const [], stops: [
        const Stop(id: 'far', name: 'Far', lat: 13.2, lon: 77.7),
        if (near) _stop,
        const Stop(id: 'end', name: 'End', lat: 12.5, lon: 77.2),
      ]);
  LiveBus bus(String key, String route) =>
      LiveBus(key: key, routeId: route, vNo: 'KA01F$key', lat: 13.1, lon: 77.7, bearing: 0, halted: false, nextStopId: 'far', ts: now);
  return SceneData(
    saved: const Saved(onboarded: true, routes: {'KIA-4', 'G-2'}, routeTo: {'KIA-4': 'HAL Main Gate'}),
    routes: [
      r('k1', 'KIA-4', 'HAL Main Gate', 'Kempegowda International Airport'),
      r('k2', 'KIA-4', 'Kempegowda International Airport', 'HAL Main Gate', near: true),
      r('g1', 'G-2', 'Brigade Road', 'Kempapura'),
      r('g2', 'G-2', 'Kempapura', 'Brigade Road'),
    ],
    buses: {'k2': {'1': bus('1', 'k2'), '2': bus('2', 'k2')}, 'g2': {'3': bus('3', 'g2')}},
    etas: {('s1', 'k2'): {'1': EtaReading(_mins(9).inSeconds, now), '2': EtaReading(_mins(49).inSeconds, now)}},
  );
}

final scenes = <Scene>[
  Scene('routes_saved',
      setUp: () => useScene(_savedRoutes()),
      build: (_) => const Scaffold(body: RoutesPage()),
      expect: '1 live the other way',
      steps: const [
        Do('Show KIA-4 to Kempegowda International Airport', see: 'Kempegowda International Airport', gone: 'At Indiranagar'),
        Do('Show KIA-4 to HAL Main Gate', see: 'At Indiranagar', gone: 'Kempegowda International Airport'),
      ]),
  Scene('onboarding', setUp: () => useScene(const SceneData(saved: Saved())), build: (_) => OnboardingPage(onDone: () {}), expect: 'See your bus move', steps: const [Do('Continue', see: 'Find buses near you')]),
  Scene('nearby_buses', setUp: () => useScene(_nearby(20)), build: (_) => const Scaffold(body: NearbyPage()), expect: 'Terminal 1', motion: SceneMotion.scroll, note: 'The page without the map behind it'),
  Scene('nearby_no_location', setUp: () => useScene(const SceneData(here: null)), build: (_) => const Scaffold(body: NearbyPage()), expect: 'Location is off'),
  Scene('tracking_two',
      setUp: () => useScene(SceneData(tracked: [_tracked('1', '201-A', BusStatus.approaching, mins: 7, stops: 4), _tracked('2', '500-D', BusStatus.noBus)])),
      build: (_) => const Scaffold(body: TrackingPage()),
      expect: '2 of 5.'),
  Scene('tracking_alert',
      setUp: () => useScene(SceneData(tracked: [_tracked('1', '201-A', BusStatus.approaching, mins: 7, stops: 4)])),
      build: (_) => const Scaffold(body: TrackingPage()),
      expect: '1 of 5.',
      steps: const [Do('5 min', see: 'Alert me before 201-A arrives'), Do('Done', gone: 'Alert me before 201-A arrives')]),
  Scene('tracking_settings',
      setUp: () => useScene(SceneData(tracked: [_tracked('1', '201-A', BusStatus.approaching, mins: 7, stops: 4)])),
      build: (_) => const Scaffold(body: TrackingPage()),
      expect: '1 of 5.',
      steps: const [Do('Settings', see: 'Include metro'), Do('Back', gone: 'Include metro')]),
  Scene('tracking_settings_double',
      setUp: () => useScene(SceneData(tracked: [_tracked('1', '201-A', BusStatus.approaching, mins: 7, stops: 4)])),
      build: (_) => const Scaffold(body: TrackingPage()),
      expect: '1 of 5.',
      steps: const [Do('Settings', see: 'Include metro', taps: 2), Do('Back', gone: 'Include metro')]),
  Scene('settings',
      setUp: () => useScene(const SceneData(saved: Saved(onboarded: true, home: Place(name: 'Cubbon Park', lat: 12.976, lon: 77.593)))),
      build: (_) => const SettingsPage(),
      expect: 'Cubbon Park'),
  Scene('night_buses',
      setUp: () => useScene(SceneData(night: [
            for (var i = 0; i < 30; i++)
              NightBus(routeNo: 'KIA-${i + 1}', from: 'Stand ${i + 1}', to: 'Airport', kind: i < 10 ? 'airport' : 'city', first: '23:${10 + i}', last: '03:${10 + i}', count: 4),
          ])),
      build: (_) => const NightPage(),
      expect: 'Stand 1',
      motion: SceneMotion.scroll),
];
