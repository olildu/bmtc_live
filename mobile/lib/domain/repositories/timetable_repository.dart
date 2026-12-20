import '../entities/entities.dart';
import '../entities/timetable.dart';

/// BMTC's published schedule, not live.
abstract class TimetableRepository {
  Future<List<TimetableService>> services(String routeNo);
  Future<TimetableDay> day(String key);
  Future<List<BetweenService>> between(Place from, Place to);

  /// For each ride, when its route leaves the boarding stop (minutes of the day) and how many minutes it takes.
  Future<List<List<(int, int)>>> rideTimes(List<Ride> rides);
  Future<List<NightBus>> night();
}
