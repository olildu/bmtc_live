import '../../core/geo.dart';
import '../entities/entities.dart';
import 'live_logic.dart';

/// One route number to one headsign from one stop, whichever IDs run it.
class NearbyRow {
  final String routeNo;
  final String headsign;
  final List<String> tags;
  final Stop boardStop;
  final List<String> routeIds;
  final int walkSecs;
  final List<Arrival> arrivals;
  const NearbyRow({
    required this.routeNo,
    required this.headsign,
    required this.tags,
    required this.boardStop,
    required this.routeIds,
    this.walkSecs = 0,
    this.arrivals = const [],
  });

  /// The first bus you can still walk to in time.
  Arrival? get catchable => firstCatchable(arrivals, walkSecs);

  NearbyRow live(int walkSecs, List<Arrival> arrivals) => NearbyRow(
      routeNo: routeNo,
      headsign: headsign,
      tags: tags,
      boardStop: boardStop,
      routeIds: routeIds,
      walkSecs: walkSecs,
      arrivals: arrivals);
}

List<NearbyRow> groupNearby(List<NearbyRoute> routes) {
  final groups = <(String, String, String), List<NearbyRoute>>{};
  for (final r in routes) {
    (groups[(routeNo(r.name), r.headsign, r.boardStop.id)] ??= []).add(r);
  }
  return [
    for (final MapEntry(:key, value: list) in groups.entries)
      NearbyRow(
        routeNo: key.$1,
        headsign: key.$2,
        tags: {for (final r in list) ...r.tags}.toList(),
        boardStop: list.first.boardStop,
        routeIds: {for (final r in list) r.routeId}.toList(),
      ),
  ];
}

/// Rows with a live bus first, by the bus each row shows: the first you can catch, else the first. The rest by walk.
List<NearbyRow> sortNearby(List<NearbyRow> rows) => [...rows]..sort((a, b) {
    if (a.arrivals.isEmpty != b.arrivals.isEmpty) return a.arrivals.isEmpty ? 1 : -1;
    int shown(NearbyRow r) => (r.catchable ?? r.arrivals.first).eta;
    final eta = a.arrivals.isEmpty ? 0 : shown(a).compareTo(shown(b));
    return eta != 0 ? eta : a.walkSecs.compareTo(b.walkSecs);
  });

Stop? nearestStop(Iterable<Stop> stops, LatLon at, {double within = double.infinity}) {
  Stop? best;
  var min = within;
  for (final s in stops) {
    final d = distanceM(at.lat, at.lon, s.lat, s.lon);
    if (d <= min && (best == null || d < min)) {
      best = s;
      min = d;
    }
  }
  return best;
}
