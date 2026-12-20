import '../entities/entities.dart';

abstract class LiveActivityGateway {
  Future<String?> start({required String routeNo, required String headsign, required String boardStopName,
      required String serviceTag, required BusState state});
  Future<void> update(String activityId, BusState s);
  Future<void> end(String activityId, {BusState? finalState});
  Future<void> endAll();
}
