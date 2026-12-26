import '../entities/entities.dart';

abstract class LiveRepository {
  Stream<Map<String, LiveBus>> watchRoute(String routeId);
  Stream<Map<String, EtaReading>> watchEtas(String stopId, String routeId);
}
