import 'dart:async';

import 'package:bmtc_live/core/di.dart';
import 'package:bmtc_live/core/geo.dart';
import 'package:bmtc_live/domain/entities/entities.dart';
import 'package:bmtc_live/domain/entities/metro.dart';
import 'package:bmtc_live/domain/entities/trip.dart';
import 'package:bmtc_live/domain/repositories/journey_repository.dart';
import 'package:bmtc_live/domain/repositories/live_activity_gateway.dart';
import 'package:bmtc_live/domain/repositories/live_repository.dart';
import 'package:bmtc_live/domain/repositories/location_repository.dart';
import 'package:bmtc_live/domain/repositories/route_repository.dart';
import 'package:bmtc_live/domain/repositories/tracking_repository.dart';
import 'package:bmtc_live/domain/usecases/usecases.dart';
import 'package:flutter/services.dart';

class FakeLive implements LiveRepository {
  final _out = StreamController<String>.broadcast(sync: true);
  final _data = <String, Map<String, Object>>{};
  final open = <String, int>{};

  Stream<Map<String, T>> _watch<T>(String ref) {
    late final StreamController<Map<String, T>> c;
    StreamSubscription<String>? sub;
    void send() => c.add(Map<String, T>.from(_data[ref]!));
    c = StreamController(onListen: () {
      open[ref] = (open[ref] ?? 0) + 1;
      sub = _out.stream.where((r) => r == ref).listen((_) => send());
      if (_data[ref] != null) send();
    }, onCancel: () {
      sub?.cancel();
      if ((open[ref] = open[ref]! - 1) == 0) open.remove(ref);
    });
    return c.stream;
  }

  void bus(LiveBus b) => _put('routes:${b.routeId}', b.key, b);
  void eta(String stop, String route, String key, int secs, DateTime ts) =>
      _put('etas:$stop:$route', key, EtaReading(secs, ts));
  void _put(String ref, String key, Object v) {
    (_data[ref] ??= {})[key] = v;
    _out.add(ref);
  }

  @override
  Stream<Map<String, LiveBus>> watchRoute(String routeId) => _watch('routes:$routeId');
  @override
  Stream<Map<String, EtaReading>> watchEtas(String stopId, String routeId) => _watch('etas:$stopId:$routeId');
}

class FakeRoutes implements RouteRepository {
  List<NearbyRoute> near = const [];
  final routes = <String, RouteInfo>{};
  List<String> ids = const [];

  /// Group IDs by the first stop of the pairs asked for, for the other direction. [ids] otherwise.
  final groups = <String, List<String>>{};
  List<RouteSummary> found = const [];
  Object? searchFails;

  /// Holds every search back until it completes.
  Future<void>? searchHeld;
  final nearbyCalls = <LatLon>[];
  Object? fails;
  List<(String, String)> pairs = const [];

  @override
  Future<List<NearbyRoute>> nearby(double lat, double lon) async {
    nearbyCalls.add((lat: lat, lon: lon));
    if (fails case final e?) throw e;
    return near;
  }

  @override
  Future<RouteInfo> route(String id) async => routes[id]!;
  @override
  Future<List<RouteSummary>> search(String q) async {
    await searchHeld;
    if (searchFails case final e?) throw e;
    return found;
  }
  @override
  Future<List<String>> group(String routeNo, List<(String, String)> pairs) async {
    this.pairs = pairs;
    return groups[pairs.firstOrNull?.$1] ?? ids;
  }
}

class FakeLocation implements LocationRepository {
  LatLon? at = (lat: 12.97, lon: 77.64);
  @override
  Future<LatLon?> current() async => at;
}

class FakeJourneys implements JourneyRepository {
  List<Ride> rides = const [];
  List<Ride> direct = const [];
  List<TripPlan> plans = const [];
  final asked = <DateTime?>[];
  bool fail = false;
  List<StationRide> stationRides = const [];
  List<String> askedStations = const [];
  final searches = <String>[];
  Place? from;
  @override
  Future<FoundTrips> trips(Place from, Place to, {DateTime? at}) async {
    this.from = from;
    asked.add(at);
    if (fail) throw 'down';
    return FoundTrips(rides: rides, plans: plans);
  }

  @override
  Future<List<Ride>> directRides(Place from, Place to) async => direct;

  @override
  Future<List<StationRide>> ridesToStations(Place from, List<MetroStation> stations) async {
    askedStations = [for (final s in stations) s.id];
    return stationRides;
  }

  @override
  Future<List<Place>> searchPlaces(String q) async {
    searches.add(q);
    return [Place(name: q, lat: 1, lon: 1)];
  }
}

class FakeTracking implements TrackingRepository {
  final requests = <TrackRequest>[];
  @override
  List<TrackedBus> get current => const [];
  @override
  Future<TrackedBus> track(TrackRequest r) async {
    requests.add(r);
    return TrackedBus(
        id: '1',
        routeNo: r.routeNo,
        headsign: r.headsign,
        routeIds: r.routeIds,
        boardStop: r.boardStop,
        serviceTag: r.serviceTag,
        state: BusState(status: BusStatus.approaching, updatedAt: DateTime.now()));
  }

  @override
  Future<void> restore() async {}
  @override
  Future<void> setAlert(String id, int mins) async {}
  @override
  Future<void> untrack(String id) async {}
  @override
  Stream<List<TrackedBus>> watchTracked() => const Stream.empty();
}

class FakeActivities implements LiveActivityGateway {
  final ended = <String>[];

  /// Live Activities are switched off.
  bool off = false;
  @override
  Future<String?> start({required String routeNo, required String headsign, required String boardStopName,
          required String serviceTag, required BusState state}) async => off ? throw PlatformException(code: 'start_failed') : 'activity';
  @override
  Future<void> update(String activityId, BusState s) async {}
  @override
  Future<void> end(String activityId, {BusState? finalState}) async => ended.add(activityId);
  @override
  Future<void> endAll() async {}
}

class Fakes {
  final live = FakeLive();
  final routes = FakeRoutes();
  final location = FakeLocation();
  final journeys = FakeJourneys();
  final tracking = FakeTracking();

  static Future<Fakes> register() async {
    await sl.reset();
    final f = Fakes();
    sl
      ..registerFactory(() => GetRoute(f.routes))
      ..registerFactory(() => GetNearby(f.routes))
      ..registerFactory(() => GetRouteGroup(f.routes))
      ..registerFactory(() => SearchRoutes(f.routes))
      ..registerFactory(() => WatchRouteBuses(f.live))
      ..registerFactory(() => WatchEtas(f.live))
      ..registerFactory(() => TrackBus(f.tracking))
      ..registerFactory(() => SearchPlaces(f.journeys))
      ..registerFactory(() => FindTrips(f.journeys))
      ..registerFactory(() => FindDirectRides(f.journeys))
      ..registerFactory(() => FindStationRides(f.journeys))
      ..registerFactory(() => GetCurrentLocation(f.location));
    return f;
  }
}

Stop stop(String id, {double lat = 12.97, double lon = 77.64}) => Stop(id: id, name: id.toUpperCase(), lat: lat, lon: lon);

LiveBus liveBus(String key, String routeId, DateTime ts, {String? next}) =>
    LiveBus(key: key, routeId: routeId, vNo: key, lat: 12.9, lon: 77.6, halted: false, nextStopId: next, ts: ts);
