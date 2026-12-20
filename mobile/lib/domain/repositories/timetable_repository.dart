import '../entities/entities.dart';
import '../entities/timetable.dart';

/// BMTC's published schedule, not live.
abstract class TimetableRepository {
  Future<List<TimetableService>> services(String routeNo);
  Future<TimetableDay> day(String key);
  Future<List<BetweenService>> between(Place from, Place to);
  Future<List<NightBus>> night();
}
