import 'dart:math' as math;

import '../../core/ist.dart';
import '../../core/walking.dart';
import '../entities/entities.dart';
import '../entities/journey.dart';
import '../entities/metro.dart';
import '../entities/trip.dart';
import 'live_logic.dart';
import 'metro_logic.dart';
import 'plan_logic.dart';

/// What a later bus with no live position yet is given: this wait, then its planned ride.
const unseenBusWait = Duration(minutes: 10);

/// Nobody changes buses to wait longer than this for the next one in the timetable.
const maxBusWait = Duration(hours: 2);

/// The latest that a bus is worth waiting for at a change.
const maxChangeWait = Duration(minutes: 90);

/// From when a second bus can be counted on for somebody at its stop at [there], as the planner has it.
DateTime changeReady(DateTime there) => there.add(Duration(seconds: changeSecsAt(there.difference(istMidnight(there)).inSeconds)));

/// "Leave now" for a bus comes this many seconds before the last moment, for a slower walk or a bus that runs early.
const leaveSpare = 120;

extension JourneyLeave on Journey {
  /// When to say it is time to go, as the live trip does. [leaveIn] is the last moment; trains have their own spare.
  int? get goIn => leaveIn == null || segs.first is! BusSeg ? leaveIn : math.max(0, leaveIn! - leaveSpare);
}

/// The same, when leaving later and the planner's times don't fit.
const laterBusWait = Duration(minutes: 8);

/// After the last train the next one is tomorrow morning: that is no metro tonight.
const maxTrainWait = Duration(hours: 1);
const _busWaitGuess = 300, _sameStation = 400.0;
const _keepMetro = 12, _keepTransfer = 8, _keepPartial = 6;

enum TripKind { bus, busMetro, metro, transfer }

TripKind kindOf({required int buses, required bool metro}) => buses > 1
    ? TripKind.transfer
    : buses == 1
        ? (metro ? TripKind.busMetro : TripKind.bus)
        : TripKind.metro;

extension JourneyKind on Journey {
  TripKind get kind => kindOf(buses: segs.whereType<BusSeg>().length, metro: segs.any((s) => s is MetroSeg));

  /// The same for two journeys on the same rides, whatever plan they came from.
  String get signature => [
        if (hailStart != null) 'hail>',
        if (hailEnd != null) '>hail',
        for (final s in segs)
          switch (s) {
            BusSeg(:final option) => '${option.ride.routeNo}@${option.ride.board.id}>${option.ride.alight.id}',
            MetroSeg(:final leg) => 'm${leg.from.id}>${leg.to.id}',
          }
      ].join('|');

  /// The same for two journeys on the same buses and trains, whichever stops they use.
  String get _look => [
        for (final s in segs)
          switch (s) {
            BusSeg(:final option) => '${option.ride.routeNo}@${option.bus?.vehicleKey ?? ''}',
            MetroSeg(:final leg) => '${leg.lineName}@${leg.dep.millisecondsSinceEpoch ~/ 60000}',
          },
      ].join('|');
}

int _walk(PlanLeg a, PlanLeg b) => walkSecs(a.toLat, a.toLon, b.fromLat, b.fromLon);

/// Rough seconds door to door whatever the time, to choose which plans are worth live data.
int staticSecs(TripPlan p, Place from, Place to) {
  if (p.legs.isEmpty) return 0;
  var t = walkSecs(from.lat, from.lon, p.legs.first.fromLat, p.legs.first.fromLon);
  for (final (i, l) in p.legs.indexed) {
    if (i > 0) t += _walk(p.legs[i - 1], l);
    t += _busWaitGuess + l.rideSecs;
  }
  return p.remainingM != null ? t : t + walkSecs(p.legs.last.toLat, p.legs.last.toLon, to.lat, to.lon);
}

String _planSignature(TripPlan p) => [
      for (final l in p.legs)
        switch (l) {
          PlanBus(:final ride) => '${ride.routeNo}@${ride.board.id}>${ride.alight.id}',
          PlanMetro() => 'm${l.fromLat.toStringAsFixed(3)},${l.fromLon.toStringAsFixed(3)}>${l.toLat.toStringAsFixed(3)},${l.toLon.toStringAsFixed(3)}',
        }
    ].join('|');

/// The quickest plans of each kind, each set of rides once. Ones that only get you closer keep their own order.
List<TripPlan> pickPlans(List<TripPlan> all, Place from, Place to) {
  final seen = <String>{}, left = {TripKind.busMetro: _keepMetro, TripKind.metro: 4, TripKind.transfer: _keepTransfer, TripKind.bus: 0};
  final whole = [for (final p in all) if (p.remainingM == null && p.legs.isNotEmpty) (p, staticSecs(p, from, to))]
    ..sort((a, b) => a.$2.compareTo(b.$2));
  final closer = [for (final p in all) if (p.remainingM != null && p.legs.isNotEmpty) p]
    ..sort((a, b) => a.remainingM!.compareTo(b.remainingM!));
  return [
    for (final (p, _) in whole)
      if (kindOf(buses: p.rides.length, metro: p.legs.any((l) => l is PlanMetro)) case final k)
        if (left[k]! > 0 && seen.add(_planSignature(p)))
          () {
            left[k] = left[k]! - 1;
            return p;
          }(),
    ...closer.where((p) => seen.add(_planSignature(p))).take(_keepPartial),
  ];
}

/// Two metro rides in a row are one, with the change left to the metro timetable.
List<PlanLeg> joinMetro(List<PlanLeg> legs) {
  final out = <PlanLeg>[];
  for (final l in legs) {
    if (out.lastOrNull case final PlanMetro a when l is PlanMetro) {
      out.last = PlanMetro(fromLat: a.fromLat, fromLon: a.fromLon, toLat: l.toLat, toLon: l.toLon, rideSecs: a.rideSecs + l.rideSecs);
    } else {
      out.add(l);
    }
  }
  return out;
}

/// The next trains between two stations, or null if any of them is over an hour away.
MetroTrip? tripSoon(MetroNetwork net, String from, String to, DateTime ready) {
  final t = net.trip(from, to, ready);
  if (t == null) return null;
  var at = ready;
  for (final l in t.legs) {
    if (l.dep.difference(at) > maxTrainWait) return null;
    at = l.arr;
  }
  return t;
}

/// The first timetabled bus from [ready] on: when it leaves and how many seconds it takes. A live bus that comes too
/// soon ([missedAt]) is most likely the trip listed closest to it, so the next one is after that.
(DateTime, int)? nextTimetabled(List<(int, int)> times, DateTime ready, {DateTime? missedAt}) {
  final day = istMidnight(ready);
  final all = [
    for (final d in const [-1, 0, 1]) for (final (m, ride) in times) (day.add(Duration(minutes: d * 1440 + m)), ride * 60),
  ]..sort((a, b) => a.$1.compareTo(b.$1));
  if (all.isEmpty) return null;
  DateTime? gone;
  if (missedAt != null) {
    gone = all.map((t) => t.$1).reduce((a, b) => a.difference(missedAt).abs() <= b.difference(missedAt).abs() ? a : b);
  }
  return all.where((t) => !t.$1.isBefore(ready) && (gone == null || t.$1.isAfter(gone))).firstOrNull;
}

/// [plan] set off on at [start] (null is now): each bus is the first live one you can be at the stop for, each train the
/// next in the timetable. A later bus nobody has seen yet is estimated. Without a first bus there are no times at all.
/// Null if the metro part of it does not run.
Journey? scorePlan(
  TripPlan plan, {
  required Place from,
  required Place to,
  required MetroNetwork? net,
  required List<Arrival> Function(Ride) arrivals,
  required Map<String, EtaReading> Function(Ride) drops,
  List<(int, int)> Function(Ride)? timetable,
  required DateTime now,
  DateTime? start,
}) {
  final segs = <JourneySeg>[], set = start ?? now;
  final live = set.difference(now) <= liveHorizon;
  var at = set, lat = from.lat, lon = from.lon, walkStart = 0, noBus = false;
  int? leaveIn;
  num? fare = 0;
  for (final (i, l) in plan.legs.indexed) {
    switch (l) {
      case PlanBus(:final ride):
        fare = fare == null || ride.fare == null ? null : fare + ride.fare!;
        final walk = i == 0 && plan.hailStart != null ? plan.hailStart!.secs : walkSecs(lat, lon, l.fromLat, l.fromLon);
        if (i == 0) walkStart = walk;
        at = at.add(Duration(seconds: walk));
        final ready = at.difference(now).inSeconds, coming = live ? arrivals(ride) : const <Arrival>[];
        final bus = firstCatchable(coming, ready), missed = bus == null ? lastMissed(coming, ready) : null;
        DateTime dep, arr;
        var liveRide = false, estimated = false;
        DateTime? timetabled;
        if (bus != null) {
          final drop = drops(ride)[bus.vehicleKey];
          final dropEta = drop != null && freshness(drop.ts, now) == Freshness.live ? drop.at(now) : -1;
          liveRide = dropEta > bus.eta;
          dep = now.add(Duration(seconds: bus.eta));
          arr = now.add(Duration(seconds: liveRide ? dropEta : bus.eta + ride.rideSecs));
        } else if (start != null && l.dep != null && l.arr != null && !l.dep!.isBefore(at.subtract(const Duration(minutes: 1)))) {
          dep = timetabled = l.dep!;
          arr = l.arr!;
        } else if (i == 0 && start == null
            ? null
            : nextTimetabled(timetable?.call(ride) ?? const [], i == 0 ? at : changeReady(at), missedAt: missed == null ? null : now.add(Duration(seconds: missed.eta)))
            case (final d, final secs)?) {
          if (d.difference(at) > (i == 0 ? maxBusWait : maxChangeWait)) return null;
          dep = timetabled = d;
          arr = d.add(Duration(seconds: secs));
        } else {
          if (i == 0 && start == null) noBus = true;
          estimated = true;
          dep = at.add(start == null ? unseenBusWait : laterBusWait);
          arr = dep.add(Duration(seconds: ride.rideSecs));
        }
        if (i == 0) leaveIn = math.max(0, dep.difference(now).inSeconds - walk);
        segs.add(BusSeg(
          option: RideOption(
              ride: ride, bus: bus, missed: missed, missedBy: missed == null ? 0 : ready - missed.eta, scheduledDep: timetabled, rideSecs: arr.difference(dep).inSeconds, liveRide: liveRide,
              totalSecs: arr.difference(now).inSeconds),
          walkBefore: walk,
          dep: noBus ? null : dep,
          arr: noBus ? null : arr,
          estimated: estimated,
        ));
        at = arr;
        (lat, lon) = (l.toLat, l.toLon);
      case PlanMetro():
        final a = net?.near(l.fromLat, l.fromLon, within: _sameStation).firstOrNull?.station;
        final b = net?.near(l.toLat, l.toLon, within: _sameStation).firstOrNull?.station;
        if (net == null || a == null || b == null || a.id == b.id) return null;
        final walk = i == 0 && plan.hailStart != null ? plan.hailStart!.secs : walkSecs(lat, lon, a.lat, a.lon);
        if (i == 0) walkStart = walk;
        at = at.add(Duration(seconds: walk));
        final t = tripSoon(net, a.id, b.id, at);
        if (t == null) return null;
        if (i == 0) leaveIn = math.max(0, t.legs.first.dep.difference(now).inSeconds - stationEntry.inSeconds - walk);
        for (final (k, leg) in t.legs.indexed) {
          segs.add(MetroSeg(leg: leg, walkBefore: k == 0 ? walk : 0));
        }
        fare = fare == null || t.fare == null ? null : fare + t.fare!;
        at = t.legs.last.arr;
        (lat, lon) = (b.lat, b.lon);
    }
  }
  if (segs.isEmpty) return null;
  final hails = [?plan.hailStart, ?plan.hailEnd];
  final walkEnd = plan.remainingM != null ? 0 : plan.hailEnd?.secs ?? walkSecs(lat, lon, to.lat, to.lon);
  for (final h in hails) {
    fare = fare == null ? null : fare + h.fare;
  }
  return Journey(
    key: plan.key,
    segs: segs,
    walkStart: walkStart,
    walkEnd: walkEnd,
    leaveIn: noBus ? null : leaveIn,
    arriveAt: noBus ? null : at.add(Duration(seconds: walkEnd)),
    fare: plan.fare ?? fare,
    fareAbout: hails.isNotEmpty || plan.fare == null && plan.rides.any((r) => r.fareAbout),
    remainingM: plan.remainingM,
    hailStart: plan.hailStart,
    hailEnd: plan.hailEnd,
  );
}

/// Each set of rides once, as its best version, and at most [perKind] of each kind. [all] is best first.
List<Journey> dedupe(List<Journey> all, {int perKind = 10, String? keep}) {
  final seen = <String>{}, count = <TripKind, int>{};
  return [
    for (final j in all)
      if ((seen.add(j.segs.length == 1 ? j.signature : j._look) || j.key == keep) && ((count[j.kind] = (count[j.kind] ?? 0) + 1) <= perKind || j.key == keep)) j,
  ];
}

double kmToGo(Journey j) => (j.remainingM ?? 0) / 1000;
