import '../../core/geo.dart';
import '../entities/entities.dart';
import 'live_logic.dart';

/// Stop pairs along the first half, second half and middle of a route. Every ID of the route number that runs one of
/// them is the same route: duplicates cover all three, short runs and depot runs at least one.
List<(String, String)> groupPairs(List<Stop> stops) {
  if (stops.length < 2) return const [];
  String at(double f) => stops[(f * (stops.length - 1)).round()].id;
  return {
    for (final (a, b) in const [(0.0, .5), (.5, 1.0), (.25, .75)])
      if (at(a) != at(b)) (at(a), at(b)),
  }.toList();
}

class RouteBus {
  final LiveBus bus;

  /// Stopped reporting a while ago: show it as last seen, not as live.
  final bool stale;

  /// Index of its next stop on the route shown.
  final int nextIndex;
  const RouteBus(this.bus, {required this.stale, required this.nextIndex});
}

/// Buses of any ID of the group, while their next stop is on this route.
List<RouteBus> busesOnRoute(Map<String, LiveBus> buses, Map<String, int> stopIndex, DateTime now) => [
      for (final b in buses.values)
        if (freshness(b.ts, now) != Freshness.gone && stopIndex[b.nextStopId] != null)
          RouteBus(b, stale: freshness(b.ts, now) == Freshness.stale, nextIndex: stopIndex[b.nextStopId]!),
    ]..sort((a, b) => a.nextIndex.compareTo(b.nextIndex));

/// Arrivals at the stop at [index], without buses whose next stop is already beyond it.
List<Arrival> arrivalsAt(List<Arrival> all, Map<String, int> stopIndex, int index) =>
    [for (final a in all) if ((stopIndex[a.bus?.nextStopId] ?? 0) <= index) a];

const _waitingWithinM = 300.0;
const _handover = Duration(minutes: 2);

/// A bus standing at the first stop that has not started its trip. Chalo keeps it under the trip it finished, in the
/// other direction, until it leaves. When it leaves, and for certain where to, is not known.
class WaitingBus {
  final LiveBus bus;

  /// Stopped reporting a while ago: show it as last seen, not as there now.
  final bool quiet;
  const WaitingBus(this.bus, {required this.quiet});
}

/// The buses of [reverse] (the other direction's IDs, whose stops are [reverseStops]) that wait at [first].
/// [outbound] are the buses of the route shown.
List<WaitingBus> waitingAtStart({
  required Map<String, LiveBus> reverse,
  required Map<String, LiveBus> outbound,
  required List<Stop> reverseStops,
  required Stop first,
  required DateTime now,
}) {
  final last = {for (final (i, s) in reverseStops.indexed) s.id: i};
  // By number plate, as a bus gets a new key with each trip.
  final started = <String, DateTime>{}, out = <String, WaitingBus>{};
  for (final b in outbound.values) {
    if (started[b.vNo]?.isAfter(b.ts) ?? false) continue;
    started[b.vNo] = b.ts;
  }
  for (final b in reverse.values) {
    final fresh = freshness(b.ts, now), next = last[b.nextStopId];
    if (b.vNo.isEmpty || fresh == Freshness.gone || distanceM(b.lat, b.lon, first.lat, first.lon) > _waitingWithinM) continue;
    // Longer variants of the other direction drive on past this stop: their next stop is not on the list.
    if (b.nextStopId != null && (next == null || next < reverseStops.length - 3)) continue;
    // The finished trip keeps reporting for up to a minute after the new one has started.
    if (started[b.vNo]?.isAfter(b.ts.subtract(_handover)) ?? false) continue;
    if (out[b.vNo]?.bus.ts.isAfter(b.ts) ?? false) continue;
    out[b.vNo] = WaitingBus(b, quiet: fresh == Freshness.stale);
  }
  return out.values.toList()
    ..sort((a, b) => a.quiet != b.quiet ? (a.quiet ? 1 : -1) : b.bus.ts.compareTo(a.bus.ts));
}
