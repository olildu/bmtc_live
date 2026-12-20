import '../../domain/entities/entities.dart';

class Candidate {
  final String key;
  final String routeId;
  final int eta;
  final LiveBus? bus;
  const Candidate(this.key, this.routeId, this.eta, this.bus);
}

/// Only vehicles that are still reporting can be followed or announced.
List<Candidate> liveCandidates(
        Map<String, ({String routeId, EtaReading eta})> etas, Map<String, LiveBus> buses, DateTime now) =>
    [
      for (final e in etas.entries)
        if (freshness(e.value.eta.ts, now) == Freshness.live &&
            (buses[e.key] == null || freshness(buses[e.key]!.ts, now) == Freshness.live))
          Candidate(e.key, e.value.routeId, e.value.eta.at(now), buses[e.key]),
    ];

/// Index of [stopId] in [stops], or -1.
int stopIndex(List<Stop> stops, String? stopId) =>
    stopId == null ? -1 : stops.indexWhere((s) => s.id == stopId);

/// Stops between the bus and the boarding stop; 0 means the boarding stop is its next stop. Null if unknown,
/// negative if the bus is already past it.
int? stopsAway(List<Stop> stops, String boardStopId, LiveBus? bus) {
  final b = stopIndex(stops, boardStopId);
  final n = stopIndex(stops, bus?.nextStopId);
  if (b < 0 || n < 0) return null;
  return b - n;
}

bool hasPassed(int eta, int? away) => eta < 0 || (away != null && away < 0);

/// The bus to follow: the locked one if it is still reported, else the soonest bus still coming.
Candidate? pickCandidate(List<Candidate> all, String? locked, List<Stop> stops, String boardStopId) {
  if (locked != null) {
    for (final c in all) {
      if (c.key == locked) return c;
    }
    return null;
  }
  Candidate? best;
  for (final c in all) {
    if (hasPassed(c.eta, stopsAway(stops, boardStopId, c.bus))) continue;
    if (best == null || c.eta < best.eta) best = c;
  }
  return best;
}

BusState stateFor(Candidate? c, List<Stop> stops, String boardStopId, DateTime now) {
  if (c == null) return BusState(status: BusStatus.noBus, updatedAt: now);
  final away = stopsAway(stops, boardStopId, c.bus);
  final reg = c.bus?.vNo.isNotEmpty == true ? c.bus!.vNo : null;
  if (hasPassed(c.eta, away)) {
    return BusState(status: BusStatus.departed, stopsAway: 0, vehicleReg: reg, updatedAt: now);
  }
  return BusState(
    status: c.eta >= 60 ? BusStatus.approaching : BusStatus.arriving,
    eta: now.add(Duration(seconds: c.eta)),
    stopsAway: away,
    vehicleReg: reg,
    updatedAt: now,
  );
}

/// Whether a Live Activity update is worth spending: status or stops changed, or the ETA moved 30 s or more.
bool worthPushing(BusState? last, BusState next) {
  if (last == null) return true;
  if (last.status != next.status || last.stopsAway != next.stopsAway || last.vehicleReg != next.vehicleReg) return true;
  final a = last.eta, b = next.eta;
  if (a == null || b == null) return a != b;
  return a.difference(b).inSeconds.abs() >= 30;
}
