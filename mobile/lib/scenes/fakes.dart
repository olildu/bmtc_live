import 'dart:async';

import '../core/di.dart';
import '../domain/entities/entities.dart';
import '../domain/entities/saved.dart';
import '../domain/entities/timetable.dart';
import '../domain/logic/metro_logic.dart';
import '../domain/repositories/live_repository.dart';
import '../domain/repositories/location_repository.dart';
import '../domain/repositories/metro_repository.dart';
import '../domain/repositories/route_repository.dart';
import '../domain/repositories/saved_repository.dart';
import '../domain/repositories/timetable_repository.dart';
import '../domain/repositories/tracking_repository.dart';
import '../domain/usecases/usecases.dart';
import '../presentation/saved_cubit.dart';
import '../presentation/shell/nav.dart';

/// Everything a scene's screens read, in memory. No network, no storage, no location prompt.
class SceneData {
  const SceneData({
    this.saved = const Saved(onboarded: true),
    this.here = (lat: 12.9719, lon: 77.6412),
    this.near = const [],
    this.buses = const {},
    this.etas = const {},
    this.tracked = const [],
    this.night = const [],
    this.routes = const [],
  });

  final Saved saved;
  final ({double lat, double lon})? here;
  final List<NearbyRoute> near;

  /// Route ID to its live buses by key.
  final Map<String, Map<String, LiveBus>> buses;

  /// Stop ID and route ID to the readings by bus key.
  final Map<(String, String), Map<String, EtaReading>> etas;
  final List<TrackedBus> tracked;
  final List<NightBus> night;

  /// What a search finds and a route page opens.
  final List<RouteInfo> routes;
}

/// Empties get_it and registers fakes over [d]. A use case no fake covers throws, which names what to add.
Future<void> useScene(SceneData d) async {
  await sl.reset();
  final routes = _Routes(d), live = _Live(d), tracking = _Tracking(d), times = _Times(d);
  sl
    ..registerSingleton(Nav())
    ..registerFactory(() => GetNearby(routes))
    ..registerFactory(() => GetRoute(routes))
    ..registerFactory(() => GetRouteGroup(routes))
    ..registerFactory(() => SearchRoutes(routes))
    ..registerFactory(() => WatchRouteBuses(live))
    ..registerFactory(() => WatchEtas(live))
    ..registerFactory(() => WatchTrackedBuses(tracking))
    ..registerFactory(() => TrackBus(tracking))
    ..registerFactory(() => UntrackBus(tracking))
    ..registerFactory(() => SetTrackAlert(tracking))
    ..registerFactory(() => GetNightBuses(times))
    ..registerFactory(() => LoadMetro(_Metro()))
    ..registerFactory(() => GetCurrentLocation(_Location(d)))
    ..registerFactory(() => StoreSaved(_Saved(d)))
    ..registerSingleton(SavedCubit(d.saved));
}

class _Routes implements RouteRepository {
  _Routes(this.d);
  final SceneData d;
  @override
  Future<List<NearbyRoute>> nearby(double lat, double lon) async => d.near;
  @override
  Future<RouteInfo> route(String id) async => d.routes.where((r) => r.id == id).firstOrNull ??
      RouteInfo(id: id, name: id, from: '', to: '', tags: const [], shape: const [], stops: const []);
  @override
  Future<List<RouteSummary>> search(String q) async =>
      [for (final r in d.routes) if (r.name.startsWith(q)) RouteSummary(id: r.id, name: r.name, from: r.from, to: r.to)];
  @override
  Future<List<String>> group(String routeNo, List<(String, String)> pairs) async => const [];
}

/// Sends once and stays open, as the socket does between updates.
class _Live implements LiveRepository {
  _Live(this.d);
  final SceneData d;
  Stream<T> _once<T>(T value) {
    late final StreamController<T> c;
    c = StreamController<T>(onListen: () => c.add(value));
    return c.stream;
  }

  @override
  Stream<Map<String, LiveBus>> watchRoute(String routeId) => _once(d.buses[routeId] ?? const {});
  @override
  Stream<Map<String, EtaReading>> watchEtas(String stopId, String routeId) => _once(d.etas[(stopId, routeId)] ?? const {});
}

class _Tracking implements TrackingRepository {
  _Tracking(this.d);
  final SceneData d;
  @override
  List<TrackedBus> get current => d.tracked;
  @override
  Stream<List<TrackedBus>> watchTracked() => const Stream.empty();
  @override
  Future<TrackedBus> track(TrackRequest r) async => d.tracked.first;
  @override
  Future<void> untrack(String id) async {}
  @override
  Future<void> setAlert(String id, int mins) async {}
  @override
  Future<void> restore() async {}
}

class _Times implements TimetableRepository {
  _Times(this.d);
  final SceneData d;
  @override
  Future<List<NightBus>> night() async => d.night;
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

/// No trains: their times follow the real clock, so they would differ in every picture.
class _Metro implements MetroRepository {
  @override
  Future<MetroNetwork> load() async => MetroNetwork(
      lines: const [], stations: const [], offsets: const {}, runs: const {}, services: List.filled(7, 'weekday'), holidays: const {});
}

class _Location implements LocationRepository {
  _Location(this.d);
  final SceneData d;
  @override
  Future<({double lat, double lon})?> current() async => d.here;
}

class _Saved implements SavedRepository {
  _Saved(this.d);
  final SceneData d;
  @override
  Future<Saved> load() async => d.saved;
  @override
  Future<void> save(Saved s) async {}
}
