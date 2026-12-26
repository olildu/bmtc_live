import 'dart:math' as math;

import '../../core/geo.dart';
import '../../core/ist.dart';
import '../entities/entities.dart';
import '../entities/timetable.dart';
import 'live_logic.dart';

enum PlanSort { fastest, leastWalking, cheapest }

/// A ride with the bus you would catch. [leaveIn] and [arriveAt] are null when there is none; [bus] also when it comes
/// from the timetable.
class RideOption {
  final Ride ride;
  final Arrival? bus;

  /// Without a [bus] to catch: the last live one that gets to the stop before you can, and by how many seconds.
  final Arrival? missed;
  final int missedBy;

  /// When the timetable has it leave the boarding stop, if this is not a live bus.
  final DateTime? scheduledDep;

  /// Seconds from now.
  final int? leaveIn;
  final int rideSecs;

  /// [rideSecs] comes from that bus's own ETA at the drop-off stop, not from the planner.
  final bool liveRide;
  final DateTime? arriveAt;

  /// Seconds door to door from now; without a bus, the walk and the planned ride only.
  final int totalSecs;
  const RideOption({
    required this.ride,
    this.bus,
    this.missed,
    this.missedBy = 0,
    this.scheduledDep,
    this.leaveIn,
    required this.rideSecs,
    this.liveRide = false,
    this.arriveAt,
    required this.totalSecs,
  });

  bool get scheduled => scheduledDep != null;

  /// The live bus that can be followed, whether or not this trip is in time for it.
  Arrival? get seen => bus ?? missed;
  int get walkSecs => ride.walkStart + ride.walkEnd;
}

String rideKey(Ride r) => '${r.routeId}@${r.board.id}>${r.alight.id}';

/// The live bus closest to [ready] (seconds from now) among those that come too soon.
Arrival? lastMissed(List<Arrival> atBoard, int ready) => atBoard.where((a) => a.eta < ready).lastOrNull;

/// [wait] is how many seconds from now you set off.
RideOption scoreRide(Ride r, List<Arrival> atBoard, Map<String, EtaReading> atAlight, DateTime now, {int wait = 0}) {
  final bus = firstCatchable(atBoard, wait + r.walkStart);
  if (bus == null) {
    final missed = lastMissed(atBoard, wait + r.walkStart);
    return RideOption(
        ride: r, missed: missed, missedBy: missed == null ? 0 : wait + r.walkStart - missed.eta, rideSecs: r.rideSecs, totalSecs: wait + r.walkStart + r.rideSecs + r.walkEnd);
  }
  final drop = atAlight[bus.vehicleKey];
  final dropEta = drop != null && freshness(drop.ts, now) == Freshness.live ? drop.at(now) : -1;
  final live = dropEta > bus.eta;
  final ride = live ? dropEta - bus.eta : r.rideSecs;
  final total = bus.eta + ride + r.walkEnd;
  return RideOption(
    ride: r,
    bus: bus,
    leaveIn: bus.eta - r.walkStart,
    rideSecs: ride,
    liveRide: live,
    arriveAt: now.add(Duration(seconds: total)),
    totalSecs: total,
  );
}

/// Live buses say nothing about a trip later than this.
const liveHorizon = Duration(minutes: 30);
const _sameStopMetres = 400.0;

/// The first timetabled trip of this route number from (about) the same stop, for someone setting off at [start].
RideOption? scheduleRide(Ride r, List<BetweenService> services, DateTime start, DateTime now) {
  double off(BetweenService s) => distanceM(s.boardAt.lat, s.boardAt.lon, r.board.lat, r.board.lon);
  final ready = start.add(Duration(seconds: r.walkStart));
  (DateTime, int)? best;
  for (final s in services) {
    if (routeNo(s.name).toUpperCase() != r.routeNo.toUpperCase() || off(s) > _sameStopMetres) continue;
    for (final (minute, ride) in s.trips) {
      var dep = istMidnight(ready).add(Duration(minutes: minute % 1440));
      if (dep.isBefore(ready)) dep = dep.add(const Duration(days: 1));
      if (best == null || dep.isBefore(best.$1)) best = (dep, ride * 60);
    }
  }
  if (best == null) return null;
  final (dep, ride) = best;
  final arriveAt = dep.add(Duration(seconds: ride + r.walkEnd));
  return RideOption(
    ride: r,
    scheduledDep: dep,
    leaveIn: dep.difference(now).inSeconds - r.walkStart,
    rideSecs: ride,
    arriveAt: arriveAt,
    totalSecs: arriveAt.difference(now).inSeconds,
  );
}

/// Rides without a bus to catch always come last.
List<RideOption> sortOptions(List<RideOption> all, PlanSort sort) => [...all]..sort((a, b) {
    if ((a.arriveAt == null) != (b.arriveAt == null)) return a.arriveAt == null ? 1 : -1;
    final by = switch (sort) {
      PlanSort.fastest => 0,
      PlanSort.leastWalking => a.walkSecs.compareTo(b.walkSecs),
      PlanSort.cheapest => (a.ride.fare ?? double.infinity).compareTo(b.ride.fare ?? double.infinity),
    };
    if (by != 0) return by;
    final t = a.totalSecs.compareTo(b.totalSecs);
    return t != 0 ? t : rideKey(a.ride).compareTo(rideKey(b.ride));
  });

/// The part of [shape] (lat, lon points) ridden from [board] to [alight]. A route can use one road both ways, so both
/// ends are matched together, in order, with a small cost per metre ridden to avoid going round a loop.
List<List<double>> sliceShape(List<List<double>> shape, Stop board, Stop alight) {
  if (shape.length < 2) return const [];
  const perMetre = 0.02;
  ({double off, double along, List<double> at}) project(int i, double start, double len, Stop s) {
    final a = shape[i], b = shape[i + 1];
    final kx = math.cos(a[0] * math.pi / 180);
    final dx = (b[1] - a[1]) * kx, dy = b[0] - a[0], sq = dx * dx + dy * dy;
    final t = sq == 0 ? 0.0 : (((s.lon - a[1]) * kx * dx + (s.lat - a[0]) * dy) / sq).clamp(0.0, 1.0);
    final at = [a[0] + t * dy, a[1] + t * (b[1] - a[1])];
    return (off: distanceM(s.lat, s.lon, at[0], at[1]), along: start + t * len, at: at);
  }

  var start = 0.0, best = double.infinity, boardCost = double.infinity;
  (int, double, List<double>)? on;
  (int, List<double>, int, List<double>)? found;
  for (var i = 0; i < shape.length - 1; i++) {
    final len = distanceM(shape[i][0], shape[i][1], shape[i + 1][0], shape[i + 1][1]);
    final b = project(i, start, len, board), a = project(i, start, len, alight);
    void tryAlight() {
      final o = on;
      if (o == null || a.along < o.$2) return;
      final cost = boardCost + a.off + perMetre * a.along;
      if (cost < best) {
        best = cost;
        found = (o.$1, o.$3, i, a.at);
      }
    }

    // Before and after this segment becomes the boarding one, as it may hold both ends in the wrong order.
    tryAlight();
    if (b.off - perMetre * b.along < boardCost) {
      boardCost = b.off - perMetre * b.along;
      on = (i, b.along, b.at);
      tryAlight();
    }
    start += len;
  }
  final f = found;
  if (f == null) return const [];
  return [f.$2, ...shape.sublist(f.$1 + 1, f.$3 + 1), f.$4];
}
