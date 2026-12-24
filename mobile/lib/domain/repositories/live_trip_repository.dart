import '../entities/live_trip.dart';

/// One trip at a time.
abstract class LiveTripRepository {
  /// Now, then on every change; null when no trip is running.
  Stream<LiveTrip?> watch();
  LiveTrip? get current;
  TripStart? get trip;

  /// The last trip was ended for running too long. False again once another starts.
  bool get timedOut;

  /// Replaces the trip that is running. Finds the other buses for each leg by itself.
  Future<void> start(TripStart trip);
  Future<void> stop();
  void answerOnBus(bool yes);
  void choose(String vehicleKey);

  /// Picks up a trip that was running when the app closed.
  Future<void> restore();
}
