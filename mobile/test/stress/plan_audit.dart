// Takes minutes, so its name keeps it out of a plain `flutter test`.
// Planning audit over the real timetable: every plan for many real pairs and times is checked for being possible, then
// its changes are stressed (slower walk, slower bus) and the change buffers are traded against the time they cost.
//
//   flutter test test/stress/plan_audit.dart --dart-define=DAY=2026-12-22 --dart-define=PAIRS=100
// ignore_for_file: avoid_print
import 'dart:math' as math;

import 'package:bmtc_live/core/geo.dart';
import 'package:bmtc_live/core/ist.dart';
import 'package:bmtc_live/data/planner/raptor.dart' show changeSecs, metroEntrySecs;
import 'package:bmtc_live/data/planner/timetable_data.dart' show walkSecs, maxFootM;
import 'package:bmtc_live/data/repositories/live_ids.dart';
import 'package:bmtc_live/data/repositories/own_journey_repository.dart';
import 'package:bmtc_live/domain/entities/entities.dart';
import 'package:bmtc_live/domain/entities/journey.dart';
import 'package:bmtc_live/domain/entities/trip.dart';
import 'package:bmtc_live/domain/logic/live_logic.dart' show Arrival;
import 'package:bmtc_live/domain/logic/metro_logic.dart' show stationEntry;
import 'package:bmtc_live/domain/logic/own_planner.dart';
import 'package:bmtc_live/domain/logic/trip_logic.dart';
import 'package:bmtc_live/domain/repositories/journey_repository.dart';
import 'package:flutter_test/flutter_test.dart';

import 'lab.dart';

const day = String.fromEnvironment('DAY', defaultValue: '2026-12-22');
const nPairs = int.fromEnvironment('PAIRS', defaultValue: 100);
const seed = int.fromEnvironment('SEED', defaultValue: 7);
const clocks = ['05:30', '08:30', '13:00', '18:30', '21:30', '23:15', '00:30', '03:30'];

class _Planner implements OwnPlanner {
  final Lab lab;
  _Planner(this.lab);
  List<PlannerTrip>? fixed;
  @override
  Future<List<PlannerTrip>> plan(PlannerPoint from, PlannerPoint to, DateTime at, {int max = 25, int maxRides = 3}) async =>
      fixed ?? lab.engine.plan(from, to, at, max: max, maxRides: maxRides);
  @override
  Future<List<PlannerBus>> direct(PlannerPoint from, PlannerPoint to, DateTime at) async => lab.engine.direct(from, to, at);
  @override
  Future<void> warmUp() async {}
}

class _NoIds implements LiveIds {
  @override
  Future<LiveMatch?> find(TimetableRide r) async => null;
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _NoChalo implements JourneyRepository {
  @override
  Future<FoundTrips> trips(Place from, Place to, {DateTime? at}) async => const FoundTrips();
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

/// One leg re-read from the plan, times in seconds of the day.
class L {
  final bool bus;
  final int dep, arr;
  final double fromLat, fromLon, toLat, toLon;
  final String route, fromId, toId;
  final int board, alight;
  final List<String> alts;
  List<(int, int, int)>? lanes;
  L.bus(PlannerBus b, Lab lab)
      : bus = true,
        dep = lab.secs(b.dep),
        arr = lab.secs(b.arr),
        fromLat = b.board.lat,
        fromLon = b.board.lon,
        toLat = b.alight.lat,
        toLon = b.alight.lon,
        route = b.route,
        fromId = '',
        toId = '',
        board = b.board.index,
        alight = b.alight.index,
        alts = b.alternatives;
  L.metro(PlannerMetro m, Lab lab)
      : bus = false,
        dep = lab.secs(m.dep),
        arr = lab.secs(m.arr),
        fromLat = m.from.lat,
        fromLon = m.from.lon,
        toLat = m.to.lat,
        toLon = m.to.lon,
        route = 'metro',
        fromId = m.from.id,
        toId = m.to.id,
        board = -1,
        alight = -1,
        alts = const [];
}

class Plan {
  final List<L> legs;
  final int start, endWalk, arrive;
  final String clock;
  Plan(this.legs, this.start, this.endWalk, this.arrive, this.clock);
  int walkTo(int k) => walkSecs(k == 0 ? 0 : distanceM(legs[k - 1].toLat, legs[k - 1].toLon, legs[k].fromLat, legs[k].fromLon));
}

const never = 1 << 29;

void main() {
  final lab = Lab.load();
  final violations = <String, List<String>>{};
  void bad(String code, String detail) => (violations[code] ??= []).add(detail);

  /// The next departure of leg [l] for someone ready at its stop (bus) or through the gates (metro) at [ready].
  (int, int)? next(L l, int ready) {
    if (l.bus) {
      l.lanes ??= lab.lanesBetween({routeNo(l.route), for (final a in l.alts) routeNo(a)}, l.board, l.alight);
      return lab.nextBus(l.lanes!, ready);
    }
    final t = lab.net.trip(l.fromId, l.toId, lab.time(ready).subtract(stationEntry));
    return t == null ? null : (lab.secs(t.legs.first.dep), lab.secs(t.legs.last.arr));
  }

  /// What really happens on [sched] (dep, arr per leg): returns the arrival at the door and how many planned
  /// connections were missed. [late] and [rideF] are per leg, [entry] the real seconds from the street to the platform.
  (int, int) follow(Plan p, List<(int, int)> sched, {double walkF = 1, List<double>? rideF, List<int>? late, int entry = 180}) {
    var at = 0, missed = 0;
    for (final (k, l) in p.legs.indexed) {
      final f = l.bus ? (rideF?[k] ?? 1.0) : 1.0, lt = l.bus ? (late?[k] ?? 0) : 0;
      var dep = sched[k].$1 + lt, ride = ((sched[k].$2 - sched[k].$1) * f).round();
      if (k > 0) {
        final reach = at + (p.walkTo(k) * walkF).round() + (l.bus ? 0 : entry);
        if (reach > dep) {
          missed++;
          final n = next(l, l.bus ? reach - lt : reach);
          if (n == null || n.$1 - reach > 4 * 3600) return (never, missed);
          dep = math.max(reach, n.$1 + lt);
          ride = ((n.$2 - n.$1) * f).round();
        }
      }
      at = dep + ride;
    }
    return (at + (p.endWalk * walkF).round(), missed);
  }

  /// The plan again with [bus] seconds to spare before each later bus and [entry] to get into a station.
  List<(int, int)>? reschedule(Plan p, int bus, int entry) {
    final out = [(p.legs.first.dep, p.legs.first.arr)];
    for (var k = 1; k < p.legs.length; k++) {
      final l = p.legs[k], ready = out.last.$2 + p.walkTo(k) + (l.bus ? bus : entry);
      final n = next(l, ready);
      if (n == null || n.$1 - ready > 4 * 3600) return null;
      out.add(n);
    }
    return out;
  }

  test('plans for $nPairs pairs on $day', () async {
    final pairs = lab.pairs(nPairs, seed), plans = <Plan>[];
    final repo = _Planner(lab);
    var asked = 0, empty = 0, trips = 0, closer = 0, single = 0, withMetro = 0;
    final firstWait = <int>[], slack = <String, List<int>>{}, perClock = <String, List<int>>{};
    final journey = <String, int>{}, nowSlack = <int>[], laterSlack = <int>[];
    final sw = Stopwatch()..start();

    for (final clock in clocks) {
      final at = DateTime.parse('${day}T$clock:00+05:30').toLocal();
      for (final (n, (from, to)) in pairs.indexed) {
        final start = lab.begin(at), found = lab.engine.plan(from, to, at);
        asked++;
        (perClock[clock] ??= [0, 0, 0])[0]++;
        if (found.isEmpty) {
          empty++;
          perClock[clock]![1]++;
          continue;
        }
        final straight = distanceM(from.lat, from.lon, to.lat, to.lon), keys = <String>{};
        final id = '$clock #$n';
        for (final t in found) {
          trips++;
          if (t.remainingM != null) closer++;
          final legs = [for (final l in t.legs) l is PlannerBus ? L.bus(l, lab) : L.metro(l as PlannerMetro, lab)];
          if (legs.isEmpty) {
            bad('noLegs', id);
            continue;
          }
          if (legs.length == 1) single++;
          if (legs.any((l) => !l.bus)) withMetro++;
          final show = '$id ${[for (final l in legs) '${l.route} ${istClock(lab.time(l.dep))}-${istClock(lab.time(l.arr))}'].join(' | ')}';
          final sig = [for (final l in legs) '${l.route}@${l.board}${l.fromId}>${l.alight}${l.toId}@${l.dep}'].join('|');
          if (!keys.add(sig)) bad('duplicate', show);

          // Order of times and the walks between.
          final w0 = walkSecs(distanceM(from.lat, from.lon, legs.first.fromLat, legs.first.fromLon));
          final ready0 = start + w0 + (legs.first.bus ? 0 : metroEntrySecs);
          if (legs.first.dep < ready0) bad('firstLegTooSoon', '$show needs ${ready0 - legs.first.dep}s more');
          firstWait.add(legs.first.dep - ready0);
          if (legs.first.dep - ready0 > 3600) perClock[clock]![2]++;
          for (final (k, l) in legs.indexed) {
            if (l.arr <= l.dep) bad('rideNotForward', show);
            final m = distanceM(l.fromLat, l.fromLon, l.toLat, l.toLon), kmh = m / (l.arr - l.dep) * 3.6;
            if (kmh > 60) bad('tooFast', '$show ${kmh.round()} km/h');
            if (l.bus && kmh < 3 && m > 300) bad('slowerThanWalking', '$show leg $k ${kmh.toStringAsFixed(1)} km/h over ${m.round()} m');
            if (l.bus) {
              if (!lab.busExists(l.route, l.board, l.alight, l.dep, l.arr)) bad('busNotInTimetable', show);
            } else {
              final mt = lab.net.trip(l.fromId, l.toId, lab.time(l.dep).subtract(stationEntry));
              if (mt == null) {
                bad('metroNotRunning', show);
              } else if (lab.secs(mt.legs.last.arr) > l.arr + 60 || lab.secs(mt.legs.first.dep) > l.dep + 60) {
                bad('metroTimesDiffer', '$show app metro says ${istClock(mt.legs.first.dep)}-${istClock(mt.legs.last.arr)}');
              }
            }
            if (k == 0) continue;
            final a = legs[k - 1], walkM = distanceM(a.toLat, a.toLon, l.fromLat, l.fromLon), spare = l.dep - a.arr - walkSecs(walkM);
            final kind = '${a.bus ? 'bus' : 'metro'}>${l.bus ? 'bus' : 'metro'}';
            (slack[kind] ??= []).add(spare);
            if (walkM > maxFootM + 1) bad('changeWalkTooLong', '$show ${walkM.round()} m');
            if (spare < (l.bus ? changeSecs : metroEntrySecs)) bad('changeTooTight', '$show leg $k spare ${spare}s');
            if (spare > 2 * 3600) bad('changeWaitOver2h', '$show leg $k waits ${spare ~/ 60} min');
            if (a.bus && l.bus && routeNo(a.route) == routeNo(l.route)) bad('changeToSameNumber', show);
          }
          final endM = t.remainingM != null ? 0.0 : distanceM(legs.last.toLat, legs.last.toLon, to.lat, to.lon);
          final arrive = lab.secs(t.arriveAt);
          if (t.remainingM == null && (arrive - legs.last.arr - walkSecs(endM)).abs() > 1) bad('arrivalNotLastLegPlusWalk', '$show ${arrive - legs.last.arr - walkSecs(endM)}');
          if (arrive - start > 8 * 3600 + 1800) bad('over8h', show);
          if (t.remainingM == null && arrive - start > walkSecs(straight) && walkSecs(straight) <= 1800) bad('walkingUnder30minIsFaster', '$show walk ${walkSecs(straight) ~/ 60} min, plan ${(arrive - start) ~/ 60} min');
          if (t.remainingM == null && legs.length > 1) plans.add(Plan(legs, start, walkSecs(endM), arrive, clock));
        }

        // The same trips as the app turns them into journeys: leaving at a set time, and leaving now.
        if (n % 2 == 0) {
          final a = Place(name: 'A', lat: from.lat, lon: from.lon), b = Place(name: 'B', lat: to.lat, lon: to.lon);
          repo.fixed = found;
          final got = await OwnJourneyRepository(repo, _NoIds(), chalo: _NoChalo(), now: () => at).trips(a, b, at: at);
          repo.fixed = null;
          List<(int, int)> table(Ride r) {
            final on = lab.data.near(r.board.lat, r.board.lon, 3).keys.firstOrNull, off = lab.data.near(r.alight.lat, r.alight.lon, 3).keys.firstOrNull;
            if (on == null || off == null) return const [];
            final out = <(int, int)>[];
            for (final (lane, i, j) in lab.lanesBetween({r.routeNo}, on, off, within: 1)) {
              for (var trip = lab.data.laneTripsAt[lane]; trip < lab.data.laneTripsAt[lane + 1]; trip++) {
                final d = lab.raptor.timeAt(trip, 0, i), x = lab.raptor.timeAt(trip, 0, j);
                out.add((d ~/ 60, (x - d) ~/ 60));
              }
            }
            return out;
          }

          for (final p in got.plans.where((p) => p.remainingM == null)) {
            for (final later in [true, false]) {
              final first = p.legs.first;
              final j = scorePlan(p,
                  from: a,
                  to: b,
                  net: lab.net,
                  // Leaving now needs a live first bus: the planned one, on time.
                  arrivals: (r) => !later && first is PlanBus && identical(r, first.ride) && first.dep != null
                      ? [Arrival(eta: first.dep!.difference(at).inSeconds, vehicleKey: 'v', routeId: r.routeId)]
                      : const [],
                  drops: (_) => const {},
                  timetable: table,
                  now: at,
                  start: later ? at : null);
              final mode = later ? 'later' : 'now';
              journey['$mode asked'] = (journey['$mode asked'] ?? 0) + 1;
              void count(String what) => journey['$mode $what'] = (journey['$mode $what'] ?? 0) + 1;
              if (j == null) {
                count('dropped (null)');
                continue;
              }
              if (j.arriveAt == null) {
                count('no times at all');
                continue;
              }
              if (j.estimated) count('with a guessed bus');
              DateTime? prev;
              for (final (k, s) in j.segs.indexed) {
                if (s.dep == null || s.arr == null) continue;
                if (k > 0 && prev != null) {
                  final entry = s is MetroSeg ? stationEntry.inSeconds : 0;
                  final spare = s.dep!.difference(prev).inSeconds - s.walkBefore - entry;
                  if (s is BusSeg && !s.estimated) (later ? laterSlack : nowSlack).add(spare);
                  if (spare < 0) count('change impossible by its own walk');
                  if (spare < 60) count('change with under 1 min to spare');
                  if (spare > 2 * 3600) count('change waits over 2 h');
                }
                prev = s.arr;
              }
            }
          }
        }
      }
      print('$clock done at ${sw.elapsed.inSeconds}s');
    }

    // ---- How the changes hold up ----
    final withChange = plans, r = math.Random(seed);
    final rows = <String, Object>{};
    void stress(String name, (int, int) Function(Plan p, List<(int, int)> s) f) {
      var broke = 0, strand = 0;
      final extra = <int>[];
      for (final p in withChange) {
        final s = [for (final l in p.legs) (l.dep, l.arr)], base = follow(p, s).$1, got = f(p, s);
        if (got.$2 > 0) broke++;
        if (got.$1 == never) {
          strand++;
        } else if (got.$2 > 0) {
          extra.add(got.$1 - base);
        }
      }
      extra.sort();
      rows[name] = {
        'plans': withChange.length,
        'broken': pct(broke, withChange.length),
        'stranded': strand,
        'medianExtraMinWhenBroken': (q(extra, .5) / 60).toStringAsFixed(1),
        'p90ExtraMin': (q(extra, .9) / 60).toStringAsFixed(1),
      };
    }

    for (final f in [1.1, 1.25, 1.5]) {
      stress('walk ${((f - 1) * 100).round()}% slower', (p, s) => follow(p, s, walkF: f));
      stress('bus ${((f - 1) * 100).round()}% slower', (p, s) => follow(p, s, rideF: List.filled(p.legs.length, f)));
    }
    stress('walk 25% and bus 25% slower', (p, s) => follow(p, s, walkF: 1.25, rideF: List.filled(p.legs.length, 1.25)));
    stress('station takes 4 min, not 3', (p, s) => follow(p, s, entry: 240));
    stress('every later bus 4 min early', (p, s) => follow(p, s, late: [0, ...List.filled(p.legs.length - 1, -240)]));
    stress('every later bus 2 min early', (p, s) => follow(p, s, late: [0, ...List.filled(p.legs.length - 1, -120)]));
    stress('first bus 3 min late', (p, s) => follow(p, s, late: [180, ...List.filled(p.legs.length - 1, 0)]));
    stress('first bus 6 min late', (p, s) => follow(p, s, late: [360, ...List.filled(p.legs.length - 1, 0)]));

    // ---- What a minute of buffer buys ----
    final models = {
      'mild': (med: 1.03, sd: .08, late: 30, lateSd: 60),
      'base': (med: 1.12, sd: .18, late: 120, lateSd: 180),
      'harsh': (med: 1.25, sd: .28, late: 300, lateSd: 360),
    };
    const draws = 40;
    final sample = [...withChange]..shuffle(math.Random(seed));
    final some = sample.take(1200).toList();
    final busPlans = some.where((p) => p.legs.skip(1).any((l) => l.bus)).toList();
    final nightPlans = busPlans.where((p) => p.clock == '21:30' || p.clock == '23:15').toList();
    final metroPlans = some.where((p) => p.legs.skip(1).any((l) => !l.bus)).toList();
    final curves = <String, Object>{};
    for (final MapEntry(key: model, value: m) in models.entries) {
      for (final walkF in model == 'base' ? [0.8, 1.0, 1.3, 1.6] : [1.0]) {
        for (final (what, set, values) in [
          ('bus buffer', busPlans, [0, 60, 120, 180, 240, 300, 420, 600]),
          ('station entry', metroPlans, [60, 120, 180, 240, 300, 420]),
          if (model == 'base' && walkF == 1.0) ('bus buffer at night (21:30, 23:15)', nightPlans, [0, 60, 120, 180, 240, 300, 420, 600]),
        ]) {
          final table = <Map<String, Object>>[];
          // The same luck for every buffer.
          final luck = [
            for (final p in set)
              [
                for (var d = 0; d < draws; d++)
                  (
                    rideF: [for (final _ in p.legs) math.exp(math.log(m.med) + m.sd * gauss(r))],
                    late: [for (final _ in p.legs) (m.late + m.lateSd * gauss(r)).round().clamp(-90, 1500)],
                    entry: (150 + 45 * gauss(r)).round().clamp(60, 400),
                  ),
              ],
          ];
          for (final v in values) {
            var n = 0, miss = 0, lost = 0;
            num planned = 0;
            final actual = <int>[];
            for (final (pi, p) in set.indexed) {
              final s = what.startsWith('bus buffer') ? reschedule(p, v, 180) : reschedule(p, 180, v), zero = reschedule(p, 0, 60);
              if (s == null || zero == null) continue;
              final nominal0 = zero.last.$2 + p.endWalk;
              planned += s.last.$2 + p.endWalk - nominal0;
              for (final l in luck[pi]) {
                final got = follow(p, s, walkF: walkF, rideF: l.rideF, late: l.late, entry: l.entry);
                n++;
                if (got.$2 > 0) miss++;
                if (got.$1 == never) {
                  lost++;
                } else {
                  actual.add(got.$1 - nominal0);
                }
              }
            }
            actual.sort();
            table.add({
              'value_s': v,
              'missAChange': pct(miss, n),
              'stranded': pct(lost, n),
              'plannedArrivalVsTightest_min': (planned / math.max(1, set.length) / 60).toStringAsFixed(1),
              'realArrival_mean_min': (actual.fold<num>(0, (a, b) => a + b) / math.max(1, actual.length) / 60).toStringAsFixed(1),
              'realArrival_p90_min': (q(actual, .9) / 60).toStringAsFixed(1),
            });
          }
          curves['$what | buses $model | walk x$walkF | ${set.length} plans'] = table;
        }
      }
    }

    Map<String, Object> dist(List<int> v) {
      final s = [...v]..sort();
      return {
        'n': s.length,
        'min': s.isEmpty ? 0 : s.first,
        'p10': q(s, .1),
        'median': q(s, .5),
        'p90': q(s, .9),
        'under60s': pct(s.where((x) => x < 60).length, s.length),
        'under180s': pct(s.where((x) => x < 180).length, s.length),
        'under300s': pct(s.where((x) => x < 300).length, s.length),
      };
    }

    final out = {
      'day': day,
      'asked': asked,
      'nothingFound': empty,
      'trips': trips,
      'singleRide': single,
      'withMetro': withMetro,
      'onlyCloser': closer,
      'withChange': plans.length,
      'perClock [asked, nothing, firstRideOverAnHourAway]': perClock,
      'firstWait_s': dist(firstWait),
      'spareAtChange_s (after the walk, planner)': {for (final e in slack.entries) e.key: dist(e.value)},
      'journeys (scorePlan)': journey,
      'journey spare at a change to a timetabled bus, leaving now': dist(nowSlack),
      'journey spare at a change to a timetabled bus, leaving later': dist(laterSlack),
      'violations': {for (final e in violations.entries) e.key: {'count': e.value.length, 'examples': e.value.take(4).toList()}},
      'stress': rows,
      'buffers': curves,
    };
    writeOut('plan_audit_$day.json', out);
    print('asked $asked, nothing $empty, trips $trips, with a change ${plans.length}, ${sw.elapsed.inSeconds}s');
    print('violations: ${{for (final e in violations.entries) e.key: e.value.length}}');
  }, timeout: const Timeout(Duration(minutes: 6)));
}
