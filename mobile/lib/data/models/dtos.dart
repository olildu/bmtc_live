import '../../core/geo.dart';
import '../../domain/entities/entities.dart';
import '../../domain/entities/trip.dart';
import '../../domain/logic/live_logic.dart';
import '../../domain/logic/trip_logic.dart';

double _d(Object? v) => v is num ? v.toDouble() : double.tryParse('$v') ?? double.nan;
String _s(Object? v) => v == null ? '' : '$v';

class StopDto {
  static Stop fromJson(Map<String, dynamic> j) =>
      Stop(id: _s(j['id']), name: _s(j['name']), lat: _d(j['lat']), lon: _d(j['lon']));
}

class RouteSummaryDto {
  static RouteSummary fromJson(Map<String, dynamic> j) =>
      RouteSummary(id: _s(j['routeId']), name: _s(j['name']), from: _s(j['from']), to: _s(j['to']));
}

class RouteInfoDto {
  static RouteInfo fromJson(Map<String, dynamic> j) => RouteInfo(
        id: _s(j['routeId']),
        name: _s(j['name']),
        from: _s(j['from']),
        to: _s(j['to']),
        tags: [for (final t in (j['tags'] as List? ?? const [])) '$t'],
        shape: decodePolyline(_s(j['polyline'])),
        stops: [
          for (final s in (j['stops'] as List? ?? const []))
            if (s is Map<String, dynamic>) StopDto.fromJson(s)
        ],
      );
}

class NearbyRouteDto {
  static NearbyRoute? fromJson(Map<String, dynamic> j) {
    final stop = j['stop'];
    if (stop is! Map<String, dynamic>) return null;
    return NearbyRoute(
        routeId: _s(j['routeId']), name: _s(j['name']), headsign: _s(j['towards']),
        tags: [for (final t in (j['tags'] as List? ?? const [])) '$t'], boardStop: StopDto.fromJson(stop));
  }
}

class EtaReadingDto {
  static EtaReading? fromJson(Map<String, dynamic> d) {
    final eta = d['eta'], ts = d['tS'];
    if (eta is! num) return null;
    return EtaReading(eta.toInt(), ts is num ? DateTime.fromMillisecondsSinceEpoch(ts.toInt()) : DateTime.now());
  }
}

class PlaceDto {
  static Place? fromPhoton(Map<String, dynamic> f) {
    final p = f['properties'], c = (f['geometry'] as Map?)?['coordinates'];
    if (p is! Map || c is! List || c.length < 2) return null;
    final name = _s(p['name'] ?? p['street']);
    if (name.isEmpty) return null;
    final detail = {for (final k in ['locality', 'district', 'city']) _s(p[k])}..removeWhere((s) => s.isEmpty || s == name);
    return Place(name: name, detail: detail.take(2).join(', '), lat: _d(c[1]), lon: _d(c[0]));
  }
}

class LiveBusDto {
  static LiveBus? fromJson(String key, String routeId, Map<String, dynamic> d) {
    final lat = d['_latitude'], lon = d['_longitude'];
    if (lat == null || lon == null) return null;
    final ts = d['tS'];
    return LiveBus(
      key: key,
      routeId: routeId,
      vNo: _s(d['vNo']),
      lat: _d(lat),
      lon: _d(lon),
      bearing: d['bearing'] == null ? null : _d(d['bearing']),
      halted: d['_isHalted'] == true,
      nextStopId: d['sId'] == null ? null : _s(d['sId']),
      ts: ts is num ? DateTime.fromMillisecondsSinceEpoch(ts.toInt()) : DateTime.now(),
    );
  }
}

List<List<double>> decodePolyline(String s) {
  final out = <List<double>>[];
  var i = 0, lat = 0, lon = 0;
  while (i < s.length) {
    for (var k = 0; k < 2; k++) {
      var shift = 0, result = 0, b = 0;
      do {
        b = s.codeUnitAt(i++) - 63;
        result |= (b & 0x1f) << shift;
        shift += 5;
      } while (b >= 0x20 && i < s.length);
      final delta = (result & 1) != 0 ? ~(result >> 1) : result >> 1;
      if (k == 0) {
        lat += delta;
      } else {
        lon += delta;
      }
    }
    out.add([lat / 1e5, lon / 1e5]);
  }
  return out;
}

class RideDto {
  /// Without a travel time the ride is guessed from the distance.
  static Ride fromJson(Map<String, dynamic> j, {required LatLon walkFrom, required LatLon walkTo}) {
    final a = StopDto.fromJson(j['board'] as Map<String, dynamic>), b = StopDto.fromJson(j['alight'] as Map<String, dynamic>);
    final t = j['travelTime'], no = routeNo(_s(j['name']));
    return Ride(
      routeId: _s(j['routeId']),
      routeNo: no,
      routeIds: [_s(j['routeId'])],
      tags: [for (final t in j['tags'] as List? ?? const []) '$t'],
      board: a,
      alight: b,
      walkStart: walkSecs(walkFrom.lat, walkFrom.lon, a.lat, a.lon),
      walkEnd: walkSecs(b.lat, b.lon, walkTo.lat, walkTo.lon),
      rideSecs: t is num && t > 0 ? t.round() : (distanceM(a.lat, a.lon, b.lat, b.lon) * 1.4 / busMetresPerMin * 60).round(),
      fare: j['fare'] as num?,
    );
  }
}

class TripPlanDto {
  static TripPlan? fromJson(Map<String, dynamic> j, Place from, Place to) {
    DateTime? time(Object? v) => v is num ? DateTime.fromMillisecondsSinceEpoch(v.toInt()) : null;
    final raw = [for (final l in j['legs'] as List? ?? const []) if (l is Map<String, dynamic> && l['mode'] != 'walk') l];
    if (raw.isEmpty || raw.any((l) => l['board'] is! Map || l['alight'] is! Map)) return null;
    var at = (lat: from.lat, lon: from.lon);
    final legs = <PlanLeg>[];
    for (final (i, l) in raw.indexed) {
      final b = l['alight'] as Map, a = l['board'] as Map;
      final next = i + 1 < raw.length ? raw[i + 1]['board'] as Map : null;
      final end = next == null ? (lat: to.lat, lon: to.lon) : (lat: _d(next['lat']), lon: _d(next['lon']));
      legs.add(l['mode'] == 'bus'
          ? PlanBus(RideDto.fromJson(l, walkFrom: at, walkTo: end), dep: time(l['dep']), arr: time(l['arr']))
          : PlanMetro(fromLat: _d(a['lat']), fromLon: _d(a['lon']), toLat: _d(b['lat']), toLon: _d(b['lon']),
              rideSecs: l['travelTime'] is num ? (l['travelTime'] as num).round() : 0));
      at = (lat: _d(b['lat']), lon: _d(b['lon']));
    }
    final left = j['remainingM'];
    return TripPlan(
        key: '${left == null ? 'P' : 'R'}:${_s(j['key'])}', legs: joinMetro(legs), fare: j['fare'] as num?, remainingM: left is num ? left.round() : null);
  }
}
