import '../entities/entities.dart';

abstract class TrackingRepository {
  Stream<List<TrackedBus>> watchTracked();
  List<TrackedBus> get current;
  Future<TrackedBus> track(TrackRequest r);
  Future<void> untrack(String id);
  Future<void> setAlert(String id, int mins);
  Future<void> restore();
}
