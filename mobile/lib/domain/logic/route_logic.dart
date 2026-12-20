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
