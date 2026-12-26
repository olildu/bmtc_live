import 'entities.dart';
import 'hail.dart';

/// One ride of a planned trip, before any live times.
sealed class PlanLeg {
  const PlanLeg();
  double get fromLat; double get fromLon; double get toLat; double get toLon; int get rideSecs;
}

class PlanBus extends PlanLeg { final Ride ride;
  /// The planner's own timetable times, for leaving later.
  final DateTime? dep; final DateTime? arr;
  const PlanBus(this.ride, {this.dep, this.arr});
  @override double get fromLat => ride.board.lat;
  @override double get fromLon => ride.board.lon;
  @override double get toLat => ride.alight.lat;
  @override double get toLon => ride.alight.lon;
  @override int get rideSecs => ride.rideSecs; }

/// The planner names stations its own way, so only where they are counts.
class PlanMetro extends PlanLeg {
  @override final double fromLat; @override final double fromLon; @override final double toLat; @override final double toLon;
  @override final int rideSecs;
  const PlanMetro({required this.fromLat, required this.fromLon, required this.toLat, required this.toLon, this.rideSecs = 0}); }

class TripPlan { final String key; final List<PlanLeg> legs; final num? fare;
  /// Metres still to go at the end, if this only gets you closer.
  final int? remainingM;

  /// Instead of the walk at either end.
  final HailPart? hailStart; final HailPart? hailEnd;
  const TripPlan({required this.key, required this.legs, this.fare, this.remainingM, this.hailStart, this.hailEnd});
  Iterable<Ride> get rides => legs.whereType<PlanBus>().map((l) => l.ride); }

/// [rides] are single buses all the way, [plans] everything that takes more than one ride.
class FoundTrips { final List<Ride> rides; final List<TripPlan> plans;
  const FoundTrips({this.rides = const [], this.plans = const []}); }
