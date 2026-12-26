// Trips for the world: real ones from the planner over the real timetable, and a small made-up town for the smallest
// failing cases.
import 'dart:math' as math;

import 'package:bmtc_live/core/geo.dart';
import 'package:bmtc_live/data/planner/timetable_data.dart' show walkSecs;
import 'package:bmtc_live/domain/entities/entities.dart';
import 'package:bmtc_live/domain/entities/hail.dart';
import 'package:bmtc_live/domain/entities/live_trip.dart';
import 'package:bmtc_live/domain/entities/trip.dart';
import 'package:bmtc_live/domain/logic/live_logic.dart' show Arrival;
import 'package:bmtc_live/domain/logic/own_planner.dart';
import 'package:bmtc_live/domain/logic/trip_logic.dart';
import 'package:bmtc_live/domain/logic/trip_start.dart';

import 'lab.dart';
import 'world.dart';

String shapeOf(Iterable<bool> buses) => buses.map((b) => b ? 'bus' : 'metro').join('+');

/// A trip the planner found, to be lived through under any config.
class RealTrip {
  final Lab lab;
  final PlannerTrip trip;
  final PlannerPoint from, to;
  final String name;
  RealTrip(this.lab, this.trip, this.from, this.to, this.name);

  String get shape => shapeOf(trip.legs.map((l) => l is PlannerBus));

  /// [lead] is how long before they have to leave the trip is started.
  World world(Cfg cfg, {int lead = 420}) {
    final d = lab.data, first = trip.legs.first;
    final w0 = walkSecs(switch (first) {
      PlannerBus b => distanceM(from.lat, from.lon, b.board.lat, b.board.lon),
      PlannerMetro m => distanceM(from.lat, from.lon, m.from.lat, m.from.lon),
    });
    // Home is then [bikeM] from the first stop, on the side it was already.
    HailPart bike(DateTime at, {bool careful = false}) => HailPart.over(HailKind.bike, bikeM, at, careful: careful);
    final before = cfg.hail == 'start' ? bike(first.dep, careful: true) : null;
    final t0 = first.dep.subtract(Duration(seconds: (before?.secs ?? w0) + lead + (first is PlannerMetro ? 180 : 0)));
    lab.begin(t0);
    final r = math.Random(cfg.seed), truths = <BusLegTruth>[], legs = <PlanLeg>[], tables = <Ride, List<(int, int)>>{};
    var at = from;
    for (final (k, l) in trip.legs.indexed) {
      final next = k + 1 < trip.legs.length
          ? switch (trip.legs[k + 1]) { PlannerBus b => (lat: b.board.lat, lon: b.board.lon), PlannerMetro m => (lat: m.from.lat, lon: m.from.lon) }
          : to;
      if (l is PlannerMetro) {
        legs.add(PlanMetro(fromLat: l.from.lat, fromLon: l.from.lon, toLat: l.to.lat, toLon: l.to.lon, rideSecs: l.arr.difference(l.dep).inSeconds));
        at = (lat: l.to.lat, lon: l.to.lon);
        continue;
      }
      final b = l as PlannerBus, no = routeNo(b.route);
      final lanes = lab.lanesBetween({no}, b.board.index, b.alight.index, within: 1);
      final (lane, i, j) = lanes.firstWhere((x) => d.routes[d.laneRoute[x.$1]] == b.route, orElse: () => lanes.first);
      final lo = math.max(0, i - 14), hi = math.min(d.laneLength(lane) - 1, j + 5);
      final stops = [
        for (var p = lo; p <= hi; p++)
          Stop(id: 'S${d.stopAt(lane, p)}_$p', name: d.stopNames[d.stopAt(lane, p)], lat: d.lat[d.stopAt(lane, p)], lon: d.lon[d.stopAt(lane, p)]),
      ];
      final info = RouteInfo(id: 'R$k-$no', name: no, from: stops.first.name, to: stops.last.name, tags: const [], shape: [for (final s in stops) [s.lat, s.lon]], stops: stops);
      final ride = Ride(
          routeId: info.id,
          routeNo: no,
          routeIds: [info.id],
          tags: const [],
          board: stops[i - lo],
          alight: stops[j - lo],
          walkStart: walkSecs(distanceM(at.lat, at.lon, b.board.lat, b.board.lon)),
          walkEnd: walkSecs(distanceM(b.alight.lat, b.alight.lon, next.lat, next.lon)),
          rideSecs: b.arr.difference(b.dep).inSeconds);
      final truth = BusLegTruth(info, i - lo, j - lo, b.dep.difference(t0).inSeconds.toDouble(), ride.rideSecs);
      makeBuses(truth, cfg, r);
      truths.add(truth);
      legs.add(PlanBus(ride, dep: b.dep, arr: b.arr));
      tables[ride] = [
        for (final (lane, i, j) in lab.lanesBetween({no}, b.board.index, b.alight.index, within: 1))
          for (var t = d.laneTripsAt[lane]; t < d.laneTripsAt[lane + 1]; t++) (lab.raptor.timeAt(t, 0, i) ~/ 60, (lab.raptor.timeAt(t, 0, j) - lab.raptor.timeAt(t, 0, i)) ~/ 60),
      ];
      at = (lat: b.alight.lat, lon: b.alight.lon);
    }
    final plan = TripPlan(key: name, legs: joinMetro(legs));
    final a = Place(name: 'Home', lat: from.lat, lon: from.lon), z = Place(name: 'Work', lat: to.lat, lon: to.lon);
    BusLegTruth truthOf(Ride ride) => truths.firstWhere((t) => t.route.id == ride.routeId);
    DateTime clock(double t) => t0.add(Duration(milliseconds: (t * 1000).round()));
    // What the plan page would have of the buses when "Start trip" is tapped.
    List<Arrival> arrivals(Ride ride) {
      final l = truthOf(ride), out = <Arrival>[];
      for (final b in l.buses) {
        final rep = reportOf(b, 0, cfg.lag);
        if (rep == null) continue;
        final eta = EtaReading(b.eta(rep.$2, l.board), clock(rep.$1));
        if (eta.seconds >= 0) out.add(Arrival(eta: eta.at(t0), vehicleKey: b.key, routeId: ride.routeId));
      }
      return out..sort((x, y) => x.eta.compareTo(y.eta));
    }

    Map<String, EtaReading> drops(Ride ride) {
      final l = truthOf(ride);
      return {
        for (final b in l.buses)
          if (reportOf(b, 0, cfg.lag) case final rep?) b.key: EtaReading(b.eta(rep.$2, l.alight), clock(rep.$1)),
      };
    }

    var j = scorePlan(plan, from: a, to: z, net: lab.net, arrivals: arrivals, drops: drops, timetable: (r) => tables[r] ?? const [], now: t0);
    // Without a live first bus there are no times: the trip is then started from "leave at".
    if (j == null || j.arriveAt == null) {
      j = scorePlan(plan, from: a, to: z, net: lab.net, arrivals: arrivals, drops: drops, timetable: (r) => tables[r] ?? const [], now: t0, start: t0);
    }
    if (j == null) throw StateError('no journey for $name');
    final start = _withBike(tripStartOf(j, a, z)!, cfg.hail, before);
    var bus = 0;
    final truth = <Object>[
      for (final l in start.legs)
        switch (l) {
          TripBusLeg() => truths[bus++],
          TripMetroLeg(:final leg) => Rail.of(leg, lab.net, t0),
        },
    ];
    return World(cfg, start, t0, truth, truthNet: lab.net);
  }
}

const bikeM = 2500.0;

/// The same trip from or to a place [bikeM] from the first or last stop.
TripStart _withBike(TripStart s, String which, HailPart? before) {
  if (which == 'no') return s;
  Place away(P stop, Place was) {
    final d = math.max(1.0, distanceM(stop.lat, stop.lon, was.lat, was.lon)), k = bikeM / d;
    return Place(name: was.name, lat: stop.lat + (was.lat - stop.lat) * k, lon: stop.lon + (was.lon - stop.lon) * k);
  }

  if (which == 'end') {
    final (stop, arr) = switch (s.legs.last) {
      TripBusLeg(:final planned, :final arr) => ((lat: planned.alight.lat, lon: planned.alight.lon), arr),
      TripMetroLeg(:final leg) => ((lat: leg.to.lat, lon: leg.to.lon), leg.arr),
    };
    final h = HailPart.over(HailKind.bike, bikeM, arr ?? s.arriveAt ?? DateTime.now());
    return TripStart(from: s.from, to: away(stop, s.to), legs: s.legs, walkEnd: h.secs, hailEnd: h, arriveAt: s.arriveAt?.add(Duration(seconds: h.secs - s.walkEnd)));
  }
  final (stop, first) = switch (s.legs.first) {
    TripBusLeg(:final planned, :final options, :final dep, :final arr, :final vehicleKey) => (
        (lat: planned.board.lat, lon: planned.board.lon),
        TripBusLeg(options: options, dep: dep, arr: arr, vehicleKey: vehicleKey, walkBefore: before!.secs)
      ),
    TripMetroLeg(:final leg) => ((lat: leg.from.lat, lon: leg.from.lon), TripMetroLeg(leg, walkBefore: before!.secs)),
  };
  return TripStart(from: away(stop, s.from), to: s.to, legs: [first, ...s.legs.skip(1)], walkEnd: s.walkEnd, arriveAt: s.arriveAt, hailStart: before);
}

/// Real trips of each shape, chosen by a seed from what the planner offers around [clock].
Map<String, List<RealTrip>> realTrips(Lab lab, {required String day, required String clock, int pairs = 60, int perShape = 6, int seed = 11}) {
  final at = DateTime.parse('${day}T$clock:00+05:30').toLocal(), out = <String, List<RealTrip>>{};
  for (final (n, (from, to)) in lab.pairs(pairs, seed).indexed) {
    lab.begin(at);
    for (final (m, t) in lab.engine.plan(from, to, at).indexed) {
      if (t.remainingM != null || t.legs.length > 3) continue;
      var ok = t.arriveAt.difference(t.legs.first.dep).inMinutes <= 80;
      for (final (k, l) in t.legs.indexed) {
        final mins = l.arr.difference(l.dep).inMinutes;
        if (mins < 4 || mins > 40) ok = false;
        if (l is PlannerBus && l.stops < 3) ok = false;
        if (k > 0 && l.dep.difference(t.legs[k - 1].arr).inMinutes > 16) ok = false;
      }
      final first = t.legs.first;
      final w0 = switch (first) {
        PlannerBus b => distanceM(from.lat, from.lon, b.board.lat, b.board.lon),
        PlannerMetro s => distanceM(from.lat, from.lon, s.from.lat, s.from.lon),
      };
      if (!ok || w0 < 80 || w0 > 900) continue;
      final trip = RealTrip(lab, t, from, to, '$day $clock #$n.$m');
      final list = out[trip.shape] ??= [];
      // One trip of a shape per pair, for variety.
      if (list.length < perShape && !list.any((x) => x.name.startsWith('$day $clock #$n.'))) list.add(trip);
    }
  }
  return out;
}

// ---- A town small enough to read ----

const townLat = 12.9968, townLon = 77.6695;
P townAt(double east, double north) => move((lat: townLat, lon: townLon), east, north);

/// A road going east with a stop every [gap] metres. The rider lives [homeOff] metres north of stop [board] and works
/// [workOff] metres north of stop [alight]. The planned bus is at the stop [depIn] seconds after the start.
World townTrip(Cfg cfg, {int stops = 14, double gap = 420, int board = 4, int alight = 10, double homeOff = 260, double workOff = 150, int depIn = 600, bool planned = true, String? liveKey}) {
  final all = [for (var i = 0; i < stops; i++) Stop(id: 's$i', name: 'Stop $i', lat: townAt(i * gap, 0).lat, lon: townAt(i * gap, 0).lon)];
  final info = RouteInfo(id: '500', name: '500', from: 'Stop 0', to: 'Stop ${stops - 1}', tags: const [], shape: [for (final s in all) [s.lat, s.lon]], stops: all);
  final rideSecs = ((alight - board) * (gap / 9 + 12)).round();
  final home = townAt(board * gap, homeOff), work = townAt(alight * gap, workOff);
  final w0 = (homeOff * 1.3 / 80 * 60).round(), w1 = (workOff * 1.3 / 80 * 60).round();
  final ride = Ride(routeId: '500', routeNo: '500', routeIds: const ['500'], tags: const [], board: all[board], alight: all[alight], walkStart: w0, walkEnd: w1, rideSecs: rideSecs);
  final t0 = DateTime.parse('2026-12-22T10:00:00+05:30');
  DateTime at(num s) => t0.add(Duration(seconds: s.round()));
  final truth = BusLegTruth(info, board, alight, depIn.toDouble(), rideSecs);
  makeBuses(truth, cfg, math.Random(cfg.seed));
  final start = TripStart(
      from: Place(name: 'Home', lat: home.lat, lon: home.lon),
      to: Place(name: 'Work', lat: work.lat, lon: work.lon),
      legs: [TripBusLeg(options: [ride], dep: planned ? at(depIn) : null, arr: planned ? at(depIn + rideSecs) : null, vehicleKey: liveKey, walkBefore: w0)],
      walkEnd: w1,
      arriveAt: planned ? at(depIn + rideSecs + w1) : null);
  return World(cfg, start, t0, [truth]);
}

/// The same town with a second bus, the 600, going north from stop [alight]. Its planned bus is at that stop
/// [gapSecs] after the first one gets there, so a short gap is a change with no wait.
World townTwoBuses(Cfg cfg, {int board = 4, int alight = 10, double gap = 420, int depIn = 600, required int gapSecs}) {
  final a = [for (var i = 0; i < 14; i++) Stop(id: 's$i', name: 'Stop $i', lat: townAt(i * gap, 0).lat, lon: townAt(i * gap, 0).lon)];
  final b = [for (var i = 0; i < 10; i++) Stop(id: 'n$i', name: 'North $i', lat: townAt(alight * gap, i * gap).lat, lon: townAt(alight * gap, i * gap).lon)];
  RouteInfo info(String id, List<Stop> s) => RouteInfo(id: id, name: id, from: s.first.name, to: s.last.name, tags: const [], shape: [for (final x in s) [x.lat, x.lon]], stops: s);
  final ride1 = ((alight - board) * (gap / 9 + 12)).round(), ride2 = (6 * (gap / 9 + 12)).round();
  final home = townAt(board * gap, 260), work = townAt(alight * gap + 120, 6 * gap);
  final w0 = (260 * 1.3 / 80 * 60).round(), w1 = (120 * 1.3 / 80 * 60).round();
  final r1 = Ride(routeId: '500', routeNo: '500', routeIds: const ['500'], tags: const [], board: a[board], alight: a[alight], walkStart: w0, walkEnd: 0, rideSecs: ride1);
  final r2 = Ride(routeId: '600', routeNo: '600', routeIds: const ['600'], tags: const [], board: b[0], alight: b[6], walkStart: 0, walkEnd: w1, rideSecs: ride2);
  final t0 = DateTime.parse('2026-12-22T10:00:00+05:30');
  DateTime at(num s) => t0.add(Duration(seconds: s.round()));
  final first = BusLegTruth(info('500', a), board, alight, depIn.toDouble(), ride1);
  makeBuses(first, cfg, math.Random(cfg.seed));
  final dep2 = first.buses.first.arrive[alight] + gapSecs - 30;
  final second = BusLegTruth(info('600', b), 0, 6, dep2, ride2);
  // The 600 starts further back, so it is in the feed before it gets here.
  final cruise = 9.0;
  second.buses.add(TruthBus('600-A', second.route, second.line, second.stopAt, board: 0, atBoard: dep2 + 30, cruise: cruise));
  second.buses.add(TruthBus('600-N1', second.route, second.line, second.stopAt, board: 0, atBoard: dep2 + 30 + 600, cruise: cruise));
  final start = TripStart(
      from: Place(name: 'Home', lat: home.lat, lon: home.lon),
      to: Place(name: 'Work', lat: work.lat, lon: work.lon),
      legs: [
        TripBusLeg(options: [r1], dep: at(depIn), arr: at(depIn + ride1), walkBefore: w0),
        TripBusLeg(options: [r2], dep: at(dep2), arr: at(dep2 + ride2), walkBefore: 0),
      ],
      walkEnd: w1,
      arriveAt: at(dep2 + ride2 + w1));
  return World(cfg, start, t0, [first, second]);
}
