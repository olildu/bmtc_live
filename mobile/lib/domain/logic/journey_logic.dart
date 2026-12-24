import '../../core/walking.dart';
import '../entities/entities.dart';
import '../entities/journey.dart';
import '../entities/metro.dart';
import 'live_logic.dart';
import 'metro_logic.dart';
import 'plan_logic.dart';
import 'trip_logic.dart';

const _maxStationRides = 2;
const _destinationMetres = 1900.0;

Journey busJourney(RideOption o, DateTime now) {
  final bus = o.bus, dep = bus == null ? o.scheduledDep : now.add(Duration(seconds: bus.eta));
  return Journey(
    key: rideKey(o.ride),
    segs: [BusSeg(option: o, walkBefore: o.ride.walkStart, dep: dep, arr: dep?.add(Duration(seconds: o.rideSecs)))],
    walkStart: o.ride.walkStart,
    walkEnd: o.ride.walkEnd,
    leaveIn: o.leaveIn,
    arriveAt: o.arriveAt,
    fare: o.ride.fare,
    fareAbout: o.ride.fareAbout,
  );
}

/// Stations close enough to walk from at the end.
List<MetroStation> destinationStations(MetroNetwork net, Place to) =>
    [for (final s in net.near(to.lat, to.lon, within: _destinationMetres).take(2)) s.station];

/// Up to 3 stations worth taking a bus to: least time on that bus and the metro after it.
List<MetroStation> boardingStations(MetroNetwork net, Place from, Place to) {
  final end = destinationStations(net, to).firstOrNull;
  if (end == null) return const [];
  final scored = [
    for (final s in net.near(from.lat, from.lon, within: 9000))
      if (s.metres > 1200)
        if (net.estimate(s.station.id, end.id) case final secs?) (s.station, s.metres * 1.4 / busMetresPerMin * 60 + secs),
  ]..sort((a, b) => a.$2.compareTo(b.$2));
  return [for (final (s, _) in scored.take(3)) s];
}

/// Walking to a station from [start] on, then metro to one near the destination.
List<Journey> metroJourneys(MetroNetwork net, Place from, Place to, int walkMaxMins, DateTime start, DateTime now) {
  final out = <Journey>[];
  // Stations are sparser than stops, so they get 400 m more than the walk limit.
  for (final (station: a, metres: _) in net.near(from.lat, from.lon, within: walkMaxMins * 61 + 400).take(2)) {
    final walk = walkSecs(from.lat, from.lon, a.lat, a.lon);
    for (final b in destinationStations(net, to)) {
      final t = tripSoon(net, a.id, b.id, start.add(Duration(seconds: walk)));
      if (t == null) continue;
      final end = walkSecs(b.lat, b.lon, to.lat, to.lon);
      out.add(Journey(
        key: 'M:${a.id}>${b.id}',
        segs: [for (final (i, l) in t.legs.indexed) MetroSeg(leg: l, walkBefore: i == 0 ? walk : 0)],
        walkStart: walk,
        walkEnd: end,
        leaveIn: t.legs.first.dep.difference(now).inSeconds - stationEntry.inSeconds - walk,
        arriveAt: t.legs.last.arr.add(Duration(seconds: end)),
        fare: t.fare,
      ));
    }
  }
  return out;
}

/// The best 2 ways of taking a bus to the metro. Without a bus to catch there is none, except the one called [keep],
/// so that a journey on screen doesn't vanish with its bus.
List<Journey> busMetroJourneys(
    MetroNetwork net, List<({RideOption option, String stationId})> rides, Place to, DateTime now, {String? keep}) {
  final out = <Journey>[];
  for (final (:option, :stationId) in rides) {
    final r = option.ride;
    for (final end in destinationStations(net, to)) {
      final key = '${rideKey(r)}+M:$stationId>${end.id}';
      if (option.arriveAt == null && key != keep) continue;
      final ride = busJourney(option, now);
      final ready = option.arriveAt ?? now.add(Duration(seconds: option.totalSecs));
      final t = tripSoon(net, stationId, end.id, ready);
      if (t == null) continue;
      final walk = walkSecs(end.lat, end.lon, to.lat, to.lon), busFare = r.fare, metroFare = t.fare;
      out.add(Journey(
        key: key,
        segs: [...ride.segs, for (final (i, l) in t.legs.indexed) MetroSeg(leg: l, walkBefore: i == 0 ? r.walkEnd : 0)],
        walkStart: r.walkStart,
        walkEnd: walk,
        leaveIn: option.leaveIn,
        arriveAt: option.arriveAt == null ? null : t.legs.last.arr.add(Duration(seconds: walk)),
        fare: busFare == null || metroFare == null ? null : busFare + metroFare,
        fareAbout: r.fareAbout,
      ));
    }
  }
  final best = sortJourneys(out, PlanSort.fastest);
  return [for (final (i, j) in best.indexed) if (i < _maxStationRides || j.key == keep) j];
}

/// Journeys without a bus to catch always come last.
List<Journey> sortJourneys(List<Journey> all, PlanSort sort) => [...all]..sort((a, b) {
    final x = a.arriveAt, y = b.arriveAt;
    if ((x == null) != (y == null)) return x == null ? 1 : -1;
    final by = switch (sort) {
      PlanSort.fastest => 0,
      PlanSort.leastWalking => a.walkSecs.compareTo(b.walkSecs),
      PlanSort.cheapest => (a.fare ?? double.infinity).compareTo(b.fare ?? double.infinity),
    };
    if (by != 0) return by;
    final t = x == null || y == null ? 0 : x.compareTo(y);
    return t != 0 ? t : a.key.compareTo(b.key);
  });

/// Every way there setting off at [start], best first. [rides], [stationRides] and [trips] are already scored for it.
List<Journey> buildJourneys({
  required List<RideOption> rides,
  required List<({RideOption option, String stationId})> stationRides,
  required MetroNetwork? net,
  required Place from,
  required Place to,
  required int walkMaxMins,
  required PlanSort sort,
  required DateTime now,
  DateTime? start,
  String? keep,
  List<Journey> trips = const [],
}) {
  bool near(RideOption o) => o.ride.walkStart <= walkMaxMins * 60;
  // Stations are sparser than stops, so a walk to one can be 400 m longer.
  bool close(Journey j) => j.walkStart <= walkMaxMins * 60 + (j.segs.first is MetroSeg ? walkTime(400) : 0);
  return dedupe(sortJourneys([
    for (final o in rides) if (near(o)) busJourney(o, now),
    if (net != null) ...metroJourneys(net, from, to, walkMaxMins, start ?? now, now),
    if (net != null)
      ...busMetroJourneys(net, [for (final r in stationRides) if (near(r.option)) r], to, now, keep: keep),
    for (final j in trips)
      if (close(j) && (net != null || !j.byMetro)) j,
  ], sort), keep: keep);
}
