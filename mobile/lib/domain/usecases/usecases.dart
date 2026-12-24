import '../../core/failure.dart';
import '../../core/ist.dart';
import '../entities/entities.dart';
import '../entities/hail.dart';
import '../entities/live_trip.dart';
import '../entities/metro.dart';
import '../entities/saved.dart';
import '../entities/timetable.dart';
import '../entities/trip.dart';
import '../logic/metro_logic.dart' show stationEntry;
import '../repositories/access_repository.dart';
import '../repositories/journey_repository.dart';
import '../repositories/live_repository.dart';
import '../repositories/live_trip_repository.dart';
import '../repositories/location_repository.dart';
import '../repositories/metro_repository.dart';
import '../repositories/reminder_repository.dart';
import '../repositories/route_repository.dart';
import '../repositories/saved_repository.dart';
import '../repositories/timetable_repository.dart';
import '../repositories/tracking_repository.dart';

const maxTracked = 5;
const trackLimit = Failure.of(FailureKind.trackLimit, title: 'You are tracking $maxTracked buses');

class SearchRoutes {
  final RouteRepository repo;
  SearchRoutes(this.repo);
  Future<List<RouteSummary>> call(String q) => repo.search(q);
}

class GetRoute {
  final RouteRepository repo;
  GetRoute(this.repo);
  Future<RouteInfo> call(String id) => repo.route(id);
}

class GetNearby {
  final RouteRepository repo;
  GetNearby(this.repo);
  Future<List<NearbyRoute>> call(double lat, double lon) => repo.nearby(lat, lon);
}

class GetRouteGroup {
  final RouteRepository repo;
  GetRouteGroup(this.repo);
  Future<List<String>> call(String routeNo, List<(String, String)> pairs) => repo.group(routeNo, pairs);
}

class WatchRouteBuses {
  final LiveRepository repo;
  WatchRouteBuses(this.repo);
  Stream<Map<String, LiveBus>> call(String routeId) => repo.watchRoute(routeId);
}

class WatchEtas {
  final LiveRepository repo;
  WatchEtas(this.repo);
  Stream<Map<String, EtaReading>> call(String stopId, String routeId) => repo.watchEtas(stopId, routeId);
}

class TrackBus {
  final TrackingRepository repo;
  TrackBus(this.repo);
  Future<TrackedBus> call(TrackRequest r) {
    if (repo.current.length >= maxTracked) throw trackLimit;
    return repo.track(r);
  }
}

class UntrackBus {
  final TrackingRepository repo;
  UntrackBus(this.repo);
  Future<void> call(String id) => repo.untrack(id);
}

class WatchTrackedBuses {
  final TrackingRepository repo;
  WatchTrackedBuses(this.repo);
  Stream<List<TrackedBus>> call() => repo.watchTracked();
  List<TrackedBus> get current => repo.current;
}

class SetTrackAlert {
  final TrackingRepository repo;
  SetTrackAlert(this.repo);
  Future<void> call(String id, int mins) => repo.setAlert(id, mins);
}

class SearchPlaces {
  final JourneyRepository repo;
  SearchPlaces(this.repo);
  Future<List<Place>> call(String q) => repo.searchPlaces(q);
}

class FindTrips {
  final JourneyRepository repo;
  FindTrips(this.repo);
  Future<FoundTrips> call(Place from, Place to, {DateTime? at}) => repo.trips(from, to, at: at);
}

class FindHailTrips {
  final HailRepository repo;
  FindHailTrips(this.repo);
  Future<List<TripPlan>> call(Place from, Place to, HailKind kind, {DateTime? at}) => repo.hailTrips(from, to, kind, at: at);
}

class FindDirectRides {
  final JourneyRepository repo;
  FindDirectRides(this.repo);
  Future<List<Ride>> call(Place from, Place to) => repo.directRides(from, to);
}

class RestoreTracking {
  final TrackingRepository repo;
  RestoreTracking(this.repo);
  Future<void> call() => repo.restore();
}

class StartTrip {
  final LiveTripRepository repo;
  StartTrip(this.repo);
  Future<void> call(TripStart trip) => repo.start(trip);
}

class StopTrip {
  final LiveTripRepository repo;
  StopTrip(this.repo);
  Future<void> call() => repo.stop();
}

class WatchTrip {
  final LiveTripRepository repo;
  WatchTrip(this.repo);
  Stream<LiveTrip?> call() => repo.watch();
  LiveTrip? get current => repo.current;
  TripStart? get trip => repo.trip;
  bool get timedOut => repo.timedOut;
}

class AnswerOnBus {
  final LiveTripRepository repo;
  AnswerOnBus(this.repo);
  void call(bool yes) => repo.answerOnBus(yes);
}

class ChooseTripBus {
  final LiveTripRepository repo;
  ChooseTripBus(this.repo);
  void call(String vehicleKey) => repo.choose(vehicleKey);
}

/// Once as the app opens, then each time it comes back to the front.
class RestoreTrip {
  final LiveTripRepository repo;
  RestoreTrip(this.repo);
  Future<void> call() => repo.restore();
}

class PhoneAccess {
  final AccessRepository repo;
  PhoneAccess(this.repo);
  Future<Set<FailureKind>> missing() => repo.missing();
  bool get liveDown => repo.liveDown;
  Future<void> openSettings() => repo.openSettings();
}

class GetCurrentLocation {
  final LocationRepository repo;
  GetCurrentLocation(this.repo);
  Future<({double lat, double lon})?> call() => repo.current();
}

class FindStationRides {
  final JourneyRepository repo;
  FindStationRides(this.repo);
  Future<List<StationRide>> call(Place from, List<MetroStation> stations) => repo.ridesToStations(from, stations);
}

class LoadMetro {
  final MetroRepository repo;
  LoadMetro(this.repo);
  Future<MetroNetwork> call() => repo.load();
}

class FindTimetables {
  final TimetableRepository repo;
  FindTimetables(this.repo);
  Future<List<TimetableService>> call(String routeNo) => repo.services(routeNo);
}

class GetTimetable {
  final TimetableRepository repo;
  GetTimetable(this.repo);
  Future<TimetableDay> call(String key) => repo.day(key);
}

/// The published times of each ride's route between its two stops.
class FindRideTimes {
  final TimetableRepository repo;
  FindRideTimes(this.repo);
  Future<List<List<(int, int)>>> call(List<Ride> rides) => repo.rideTimes(rides);
}

class FindScheduledBuses {
  final TimetableRepository repo;
  FindScheduledBuses(this.repo);
  Future<List<BetweenService>> call(Place from, Place to) => repo.between(from, to);
}

class GetNightBuses {
  final TimetableRepository repo;
  GetNightBuses(this.repo);
  Future<List<NightBus>> call() => repo.night();
}

class LoadSaved {
  final SavedRepository repo;
  LoadSaved(this.repo);
  Future<Saved> call() => repo.load();
}

class StoreSaved {
  final SavedRepository repo;
  StoreSaved(this.repo);
  Future<void> call(Saved s) => repo.save(s);
}

enum ReminderResult { scheduled, tooLate, denied }

/// One notification when it is time to walk to the station. Setting it again for the same train replaces it.
class SetMetroReminder {
  final ReminderRepository repo;
  final DateTime Function() now;
  SetMetroReminder(this.repo, {this.now = DateTime.now});

  Future<ReminderResult> call(String stationName, DateTime train, int walkSecs) async {
    final at = train.subtract(stationEntry + Duration(seconds: walkSecs));
    if (!at.isAfter(now())) return ReminderResult.tooLate;
    if (!await repo.requestPermission()) return ReminderResult.denied;
    // The permission question can stay open for minutes.
    if (!at.isAfter(now())) return ReminderResult.tooLate;
    await repo.schedule('$stationName ${train.millisecondsSinceEpoch}', at, 'Leave now for $stationName metro',
        'Train at ${istClock(train)}');
    return ReminderResult.scheduled;
  }
}
