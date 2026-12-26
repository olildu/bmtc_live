import '../entities/entities.dart';

abstract class RouteRepository {
  Future<List<RouteSummary>> search(String q);
  Future<RouteInfo> route(String id);
  Future<List<NearbyRoute>> nearby(double lat, double lon);
  /// Route IDs of [routeNo] that run between any of the given stop pairs.
  Future<List<String>> group(String routeNo, List<(String, String)> pairs);
}
