import '../../core/geo.dart';
import '../entities/entities.dart';

/// A city bus, stops and traffic included.
const busMetresPerMin = 250;

/// Straight line x1.3 at 80 m/min.
int walkSecs(double lat1, double lon1, double lat2, double lon2) =>
    (distanceM(lat1, lon1, lat2, lon2) * 1.3 / 80 * 60).round();

/// A vehicle can be listed under several IDs of a route, frozen on one and reporting on another: the newest wins.
Map<String, LiveBus> newestBuses(Iterable<Map<String, LiveBus>> byRoute) {
  final out = <String, LiveBus>{};
  for (final m in byRoute) {
    m.forEach((k, b) {
      final seen = out[k];
      if (seen == null || b.ts.isAfter(seen.ts)) out[k] = b;
    });
  }
  return out;
}

Map<String, ({String routeId, EtaReading eta})> newestEtas(Map<String, Map<String, EtaReading>> byRoute) {
  final out = <String, ({String routeId, EtaReading eta})>{};
  byRoute.forEach((routeId, m) => m.forEach((k, eta) {
        final seen = out[k];
        if (seen == null || eta.ts.isAfter(seen.eta.ts)) out[k] = (routeId: routeId, eta: eta);
      }));
  return out;
}

/// A bus that is still reporting and still coming to a stop.
class Arrival {
  final int eta;
  final String vehicleKey;
  final String routeId;
  final LiveBus? bus;
  const Arrival({required this.eta, required this.vehicleKey, required this.routeId, this.bus});
}

/// Soonest first.
List<Arrival> liveArrivals(
        Map<String, ({String routeId, EtaReading eta})> etas, Map<String, LiveBus> buses, DateTime now) =>
    [
      for (final e in etas.entries)
        if (e.value.eta.seconds >= 0 &&
            freshness(e.value.eta.ts, now) == Freshness.live &&
            (buses[e.key] == null || freshness(buses[e.key]!.ts, now) == Freshness.live))
          Arrival(eta: e.value.eta.at(now), vehicleKey: e.key, routeId: e.value.routeId, bus: buses[e.key]),
    ]..sort((a, b) => a.eta.compareTo(b.eta));

Arrival? firstCatchable(List<Arrival> arrivals, int walkSecs) => arrivals.where((a) => a.eta >= walkSecs).firstOrNull;
