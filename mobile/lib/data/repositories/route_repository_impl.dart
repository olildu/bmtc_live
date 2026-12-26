import '../../domain/entities/entities.dart';
import '../../domain/repositories/route_repository.dart';
import '../datasources/bmtc_api_remote.dart';
import '../models/dtos.dart';

class RouteRepositoryImpl implements RouteRepository {
  final BmtcApiRemote api;
  final _routes = <String, RouteInfo>{};
  RouteRepositoryImpl(this.api);

  @override
  Future<List<RouteSummary>> search(String q) async {
    if (q.trim().isEmpty) return const [];
    final j = await api.get('/api/route', {'q': q.trim()}) as List;
    return [for (final r in j) RouteSummaryDto.fromJson(r as Map<String, dynamic>)];
  }

  @override
  Future<RouteInfo> route(String id) async =>
      _routes[id] ??= RouteInfoDto.fromJson(await api.get('/api/route', {'id': id}) as Map<String, dynamic>);

  @override
  Future<List<NearbyRoute>> nearby(double lat, double lon) async {
    final j = await api.get('/api/nearby', {'lat': '$lat', 'lon': '$lon'}) as List;
    return [for (final r in j) ?NearbyRouteDto.fromJson(r as Map<String, dynamic>)];
  }

  @override
  Future<List<String>> group(String routeNo, List<(String, String)> pairs) async {
    if (pairs.isEmpty) return const [];
    final j = await api.get('/api/group', {'p': [for (final (a, b) in pairs) '$a>$b'].join(',')}) as Map<String, dynamic>;
    return {
      for (final list in j.values.whereType<List>())
        for (final r in list.whereType<Map>())
          if ('${r['name']}'.trim().split(' ').first == routeNo) '${r['routeId']}',
    }.toList();
  }
}
