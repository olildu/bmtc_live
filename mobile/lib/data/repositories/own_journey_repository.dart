import 'dart:async';

import '../../core/geo.dart';
import '../../domain/entities/entities.dart';
import '../../domain/entities/hail.dart';
import '../../domain/entities/metro.dart';
import '../../domain/entities/trip.dart';
import '../../domain/logic/live_logic.dart';
import '../../domain/logic/own_planner.dart';
import '../../domain/logic/trip_logic.dart';
import '../../domain/repositories/journey_repository.dart';
import 'live_ids.dart';

const _maxRides = 10, _maxStationRides = 14, _stationMetres = 350.0;

/// Of the buses that go straight there, first those due soon, then a few more: one that is late or off the timetable
/// can be on the road too.
const _dueSoon = Duration(minutes: 90), _maxDue = 12, _maxDirect = 18;

/// A Chalo fare counts when its stops are ours, give or take the other side of the road.
const _sameStopM = 150.0, _maxFareAsks = 4;

/// What is known of the rides beyond the timetable, by stand-in route ID.
typedef _Extra = ({Map<String, LiveMatch> live, Map<String, num> fares});
const _Extra _none = (live: {}, fares: {});

/// Trips worked out on the phone, with Chalo's IDs added for the live buses. A ride not matched within [matchFor] comes
/// with stand-in IDs, and gets its live buses through [MatchingLive] if the match is found after all. Fares are BMTC's
/// from the timetable file; the few it lacks are asked of [chalo] in the same time, and stay a guess or unknown without.
class OwnJourneyRepository implements JourneyRepository, HailRepository {
  final OwnPlanner planner; final LiveIds ids; final JourneyRepository chalo; final Duration matchFor; final DateTime Function() now;
  final _asked = <String, num>{};
  OwnJourneyRepository(this.planner, this.ids, {required this.chalo, this.matchFor = const Duration(seconds: 3), this.now = DateTime.now});

  @override
  Future<List<Place>> searchPlaces(String q) => chalo.searchPlaces(q);

  @override
  Future<FoundTrips> trips(Place from, Place to, {DateTime? at}) async {
    final found = await planner.plan((lat: from.lat, lon: from.lon), (lat: to.lat, lon: to.lon), at ?? now());
    final single = <String, PlannerTrip>{}, more = <String, PlannerTrip>{};
    for (final t in found) {
      if (t.legs.isEmpty) continue;
      if (t.legs case [final PlannerBus b] when t.remainingM == null) {
        final seen = single[routeNo(b.route)];
        if (seen == null || t.arriveAt.isBefore(seen.arriveAt)) single[routeNo(b.route)] = t;
      } else {
        more.putIfAbsent(_key(t), () => t);
      }
    }
    final direct = (single.values.toList()..sort((a, b) => a.arriveAt.compareTo(b.arriveAt))).take(_maxRides).toList();
    final picked = pickPlans([
      for (final t in more.values)
        if (_plan(t, from, to, _none) case final p when p.remainingM != null || p.legs.length > 1) p,
    ], from, to);
    final shown = {...direct, for (final p in picked) more[p.key]!};
    final matches = await _match([for (final t in found) if (shown.contains(t)) ...t.legs.whereType<PlannerBus>()]);
    return FoundTrips(
      rides: [for (final t in direct) _plan(t, from, to, matches).rides.single],
      plans: [for (final p in picked) _plan(more[p.key]!, from, to, matches)],
    );
  }

  @override
  Future<List<TripPlan>> hailTrips(Place from, Place to, HailKind kind, {DateTime? at}) async {
    final search = planner;
    if (search is! HailSearch || kind == HailKind.off) return const [];
    final found = await (search as HailSearch).withHail((lat: from.lat, lon: from.lon), (lat: to.lat, lon: to.lon), at ?? now(), kind);
    final matches = await _match([for (final t in found) ...t.legs.whereType<PlannerBus>()]);
    return [for (final t in found) _plan(t, from, to, matches)];
  }

  @override
  Future<List<Ride>> directRides(Place from, Place to) async {
    final all = await _direct(from, to.lat, to.lon), until = now().add(_dueSoon);
    DateTime there(PlannerBus b) => b.arr.add(Duration(seconds: walkSecs(b.alight.lat, b.alight.lon, to.lat, to.lon)));
    final due = [for (final b in all) if (b.dep.isBefore(until)) b]..sort((a, b) => there(a).compareTo(there(b)));
    final best = <String, PlannerBus>{};
    void add(List<PlannerBus> from, int most) {
      for (final b in from) {
        if (best.length < most) best.putIfAbsent(routeNo(b.route), () => b);
      }
    }

    add(due, _maxDue);
    add(all, _maxDirect);
    final matches = await _match(best.values);
    return [for (final b in best.values) _ride(b, matches, (lat: from.lat, lon: from.lon), (lat: to.lat, lon: to.lon))];
  }

  @override
  Future<List<StationRide>> ridesToStations(Place from, List<MetroStation> stations) async {
    final found = await Future.wait([for (final s in stations) _direct(from, s.lat, s.lon)]);
    final best = <(String, String), (PlannerBus, MetroStation)>{};
    for (final (i, s) in stations.indexed) {
      for (final b in found[i]) {
        if (distanceM(b.alight.lat, b.alight.lon, s.lat, s.lon) <= _stationMetres) best.putIfAbsent((routeNo(b.route), s.id), () => (b, s));
      }
    }
    final top = (best.values.toList()..sort((a, b) => _walkTo(from, a.$1).compareTo(_walkTo(from, b.$1)))).take(_maxStationRides).toList();
    final matches = await _match([for (final (b, _) in top) b]);
    return [
      for (final (b, s) in top) (stationId: s.id, ride: _ride(b, matches, (lat: from.lat, lon: from.lon), (lat: s.lat, lon: s.lon))),
    ];
  }

  static double _walkTo(Place from, PlannerBus b) => distanceM(from.lat, from.lon, b.board.lat, b.board.lon);

  /// Least walking first.
  Future<List<PlannerBus>> _direct(Place from, double lat, double lon) async {
    double walk(PlannerBus b) => _walkTo(from, b) + distanceM(b.alight.lat, b.alight.lon, lat, lon);
    return [...await planner.direct((lat: from.lat, lon: from.lon), (lat: lat, lon: lon), now())]..sort((a, b) => walk(a).compareTo(walk(b)));
  }

  static TimetableRide _of(PlannerBus b) => TimetableRide(
      route: b.route, headsign: b.headsign, stops: b.stops, board: (lat: b.board.lat, lon: b.board.lon), alight: (lat: b.alight.lat, lon: b.alight.lon));

  /// The matches that are there in time, by stand-in route ID. The first of [buses] are looked up first.
  Future<_Extra> _match(Iterable<PlannerBus> buses) async {
    final done = <String, LiveMatch>{}, rides = {for (final b in buses) _of(b).routeId: _of(b)};
    final unpriced = {for (final b in buses) if (b.fare == null || b.fareAbout) _of(b).routeId: b}..removeWhere((k, _) => _asked.containsKey(k));
    await Future.wait([
      for (final MapEntry(:key, value: b) in unpriced.entries.take(_maxFareAsks)) _askFare(key, b),
      for (final MapEntry(:key, value: r) in rides.entries)
        () async {
          try {
            if (await ids.find(r) case final m?) done[key] = m;
          } catch (_) {}
        }(),
    ]).timeout(matchFor, onTimeout: () => const []);
    return (live: Map.of(done), fares: Map.of(_asked));
  }

  Future<void> _askFare(String key, PlannerBus b) async {
    try {
      final found = await chalo.trips(
          Place(name: b.board.name, lat: b.board.lat, lon: b.board.lon), Place(name: b.alight.name, lat: b.alight.lat, lon: b.alight.lon));
      for (final r in found.rides) {
        if (r.fare == null || r.routeNo != routeNo(b.route)) continue;
        if (distanceM(r.board.lat, r.board.lon, b.board.lat, b.board.lon) > _sameStopM) continue;
        if (distanceM(r.alight.lat, r.alight.lon, b.alight.lat, b.alight.lon) > _sameStopM) continue;
        _asked[key] = r.fare!;
        return;
      }
    } catch (_) {}
  }

  static Ride _ride(PlannerBus b, _Extra matches, LatLon walkFrom, LatLon walkTo) {
    final t = _of(b), m = matches.live[t.routeId], asked = matches.fares[t.routeId];
    final on = m?.board ?? Stop(id: t.boardId, name: b.board.name, lat: b.board.lat, lon: b.board.lon);
    final off = m?.alight ?? Stop(id: t.alightId, name: b.alight.name, lat: b.alight.lat, lon: b.alight.lon);
    return Ride(
      routeId: m?.routeIds.first ?? t.routeId,
      routeNo: routeNo(b.route),
      routeIds: m?.routeIds ?? [t.routeId],
      tags: m?.tags ?? const [],
      board: on,
      alight: off,
      walkStart: walkSecs(walkFrom.lat, walkFrom.lon, on.lat, on.lon),
      walkEnd: walkSecs(off.lat, off.lon, walkTo.lat, walkTo.lon),
      rideSecs: b.arr.difference(b.dep).inSeconds,
      fare: asked ?? b.fare,
      fareAbout: asked == null && b.fareAbout,
    );
  }

  /// The same for the same rides at any time, so a trip keeps its key when it is planned again.
  static String _key(PlannerTrip t) => '${t.hailStart != null ? 'HS' : t.hailEnd != null ? 'HE' : t.remainingM == null ? 'P' : 'R'}:own:${[
        for (final l in t.legs)
          switch (l) {
            PlannerBus() => '${routeNo(l.route)}@${l.board.index}>${l.alight.index}',
            PlannerMetro() => 'm${l.from.id}>${l.to.id}',
          },
      ].join('|')}';

  static TripPlan _plan(PlannerTrip t, Place from, Place to, _Extra matches) {
    LatLon start(PlannerLeg l) => switch (l) {
          PlannerBus() => (lat: l.board.lat, lon: l.board.lon),
          PlannerMetro() => (lat: l.from.lat, lon: l.from.lon),
        };
    var at = (lat: from.lat, lon: from.lon);
    final legs = <PlanLeg>[];
    for (final (i, l) in t.legs.indexed) {
      final next = i + 1 < t.legs.length ? start(t.legs[i + 1]) : (lat: to.lat, lon: to.lon);
      final leg = switch (l) {
        PlannerBus() => PlanBus(_ride(l, matches, at, next), dep: l.dep, arr: l.arr),
        PlannerMetro() => PlanMetro(
            fromLat: l.from.lat, fromLon: l.from.lon, toLat: l.to.lat, toLon: l.to.lon, rideSecs: l.arr.difference(l.dep).inSeconds),
      };
      legs.add(leg);
      at = (lat: leg.toLat, lon: leg.toLon);
    }
    return TripPlan(key: _key(t), legs: joinMetro(legs), remainingM: t.remainingM, hailStart: t.hailStart, hailEnd: t.hailEnd);
  }
}
