import '../entities/hail.dart';
import '../entities/metro.dart';

/// A stop of BMTC's published timetable. [index] is its place in the timetable file; it has no Chalo ID.
class PlannerStop {
  final int index; final String name; final double lat; final double lon;
  const PlannerStop(this.index, this.name, this.lat, this.lon);
}

sealed class PlannerLeg {
  final DateTime dep; final DateTime arr;
  const PlannerLeg({required this.dep, required this.arr});
}

/// [route] is the full name in the timetable, variant included. [alternatives] are other routes between the same two
/// stops that would do as well. [fare] is in rupees; with [fareAbout] it is a guess from the distance.
class PlannerBus extends PlannerLeg {
  final String route; final String headsign; final PlannerStop board; final PlannerStop alight; final int stops; final List<String> alternatives;
  final int? fare; final bool fareAbout;
  const PlannerBus({required this.route, required this.headsign, required this.board, required this.alight, required this.stops,
    this.alternatives = const [], this.fare, this.fareAbout = false, required super.dep, required super.arr});
}

class PlannerMetro extends PlannerLeg {
  final MetroStation from; final MetroStation to;
  const PlannerMetro({required this.from, required this.to, required super.dep, required super.arr});
}

/// Walks are what is left between the legs. [remainingM] when it only gets you closer.
class PlannerTrip {
  final List<PlannerLeg> legs; final DateTime arriveAt; final int walkM; final int? remainingM; final HailPart? hailStart; final HailPart? hailEnd;
  const PlannerTrip({required this.legs, required this.arriveAt, required this.walkM, this.remainingM, this.hailStart, this.hailEnd});
}

/// Trips that start or end with a bike taxi or auto, at most a few of each, whether they are worth it or not.
abstract class HailSearch {
  Future<List<PlannerTrip>> withHail(PlannerPoint from, PlannerPoint to, DateTime at, HailKind kind);
}

typedef PlannerPoint = ({double lat, double lon});

/// Trips from public timetables only: nothing is asked of Chalo or of any server.
abstract class OwnPlanner {
  /// Best first, a varied set (few changes, little walking, metro and bus), at most [max].
  Future<List<PlannerTrip>> plan(PlannerPoint from, PlannerPoint to, DateTime at, {int max = 25, int maxRides = 3});

  /// Every bus that runs between places near the two points on any time of day, one per route number.
  Future<List<PlannerBus>> direct(PlannerPoint from, PlannerPoint to, DateTime at);

  /// Loads the timetable ahead of the first question.
  Future<void> warmUp();
}
