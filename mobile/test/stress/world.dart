// A world with a truth the test controls: buses that really run, a rider who really walks, waits and rides, a phone
// that sees some of it, and a feed that tells some of it late. The trip engine is stepped on what the phone and the
// feed give it, and what it says is judged against the truth. Nothing here reads the engine's insides.
import 'dart:math' as math;

import 'package:bmtc_live/core/geo.dart';
import 'package:bmtc_live/core/ist.dart';
import 'package:bmtc_live/domain/entities/entities.dart';
import 'package:bmtc_live/domain/entities/hail.dart';
import 'package:bmtc_live/domain/entities/live_trip.dart';
import 'package:bmtc_live/domain/entities/metro.dart';
import 'package:bmtc_live/domain/logic/trip_engine.dart';

typedef P = ({double lat, double lon});
P move(P p, double east, double north) =>
    (lat: p.lat + north / 111320, lon: p.lon + east / (111320 * math.cos(p.lat * math.pi / 180)));
double dist(P a, P b) => distanceM(a.lat, a.lon, b.lat, b.lon);
P mix(P a, P b, double f) => (lat: a.lat + (b.lat - a.lat) * f, lon: a.lon + (b.lon - a.lon) * f);

class Poly {
  final List<P> pts;
  final cum = <double>[0];
  Poly(this.pts) {
    for (var i = 1; i < pts.length; i++) {
      cum.add(cum.last + dist(pts[i - 1], pts[i]));
    }
  }
  double get length => cum.last;
  P at(double d) {
    if (d <= 0) return pts.first;
    if (d >= length) return pts.last;
    var i = 1;
    while (cum[i] < d) {
      i++;
    }
    final span = cum[i] - cum[i - 1];
    return mix(pts[i - 1], pts[i], span > 0 ? (d - cum[i - 1]) / span : 0);
  }

  /// Metres along of the point of the line nearest to [p], searching from [from] on.
  double project(P p, {double from = 0}) {
    var best = double.infinity, at = from;
    final kx = math.cos(p.lat * math.pi / 180);
    for (var i = 1; i < pts.length; i++) {
      if (cum[i] < from) continue;
      final a = pts[i - 1], b = pts[i], dx = (b.lon - a.lon) * kx, dy = b.lat - a.lat, sq = dx * dx + dy * dy;
      final t = sq == 0 ? 0.0 : (((p.lon - a.lon) * kx * dx + (p.lat - a.lat) * dy) / sq).clamp(0.0, 1.0);
      final d = dist(p, mix(a, b, t)), along = cum[i - 1] + t * (cum[i] - cum[i - 1]);
      if (along >= from && d < best) (best, at) = (d, along);
    }
    return at;
  }
}

/// A bus as it really runs: [knots] are (seconds, metres along the route), stops are met at [arrive] and left at
/// [depart]. Before [from] it is not on the road.
class TruthBus {
  final String key;
  final RouteInfo route;
  final Poly line;
  final List<double> stopAt;
  final int from;
  final double cruise, dwell;
  final knots = <(double, double)>[];
  late final List<double> arrive, depart;

  /// What the feed does with it: no reports in [quietFrom, quietTo). [vanish] drops it from the feed then, else its
  /// last report stays and ages. From [gpsStuckFrom] on it reports, but always the same place.
  double quietFrom = double.infinity, quietTo = double.infinity, gpsStuckFrom = double.infinity;
  bool vanish = false, silent = false;
  double etaBias = 1;

  TruthBus(this.key, this.route, this.line, this.stopAt,
      {required int board, required double atBoard, required this.cruise, this.dwell = 12, int? from, List<(double, double)> stalls = const []})
      : from = from ?? 0 {
    final n = route.stops.length;
    arrive = List.filled(n, double.negativeInfinity);
    depart = List.filled(n, double.negativeInfinity);
    double stallIn(double a, double b) => stalls.where((s) => s.$1 > a && s.$1 <= b).fold(0.0, (x, s) => x + s.$2);
    arrive[board] = atBoard;
    depart[board] = atBoard + dwell;
    for (var i = board - 1; i >= this.from; i--) {
      depart[i] = arrive[i + 1] - (stopAt[i + 1] - stopAt[i]) / cruise - stallIn(stopAt[i], stopAt[i + 1]);
      arrive[i] = depart[i] - dwell;
    }
    for (var i = board + 1; i < n; i++) {
      arrive[i] = depart[i - 1] + (stopAt[i] - stopAt[i - 1]) / cruise + stallIn(stopAt[i - 1], stopAt[i]);
      depart[i] = arrive[i] + dwell;
    }
    for (var i = this.from; i < n; i++) {
      knots.add((arrive[i], stopAt[i]));
      knots.add((depart[i], stopAt[i]));
      if (i + 1 == n) break;
      var t = depart[i], d = stopAt[i];
      for (final s in stalls.where((s) => s.$1 > stopAt[i] && s.$1 <= stopAt[i + 1]).toList()..sort((a, b) => a.$1.compareTo(b.$1))) {
        t += (s.$1 - d) / cruise;
        d = s.$1;
        knots.add((t, d));
        t += s.$2;
        knots.add((t, d));
      }
    }
  }

  double get starts => arrive[from];
  double get ends => depart.last;
  bool onRoad(double t) => t >= starts && t <= ends + 30;

  double pos(double t) {
    if (t <= knots.first.$1) return knots.first.$2;
    if (t >= knots.last.$1) return knots.last.$2;
    var lo = 0, hi = knots.length - 1;
    while (hi - lo > 1) {
      final mid = (lo + hi) >> 1;
      knots[mid].$1 <= t ? lo = mid : hi = mid;
    }
    final a = knots[lo], b = knots[hi];
    return b.$1 > a.$1 ? a.$2 + (b.$2 - a.$2) * (t - a.$1) / (b.$1 - a.$1) : b.$2;
  }

  P where(double t) => line.at(pos(t));

  /// The next stop as the feed would name it: the one it stands at, or the first ahead.
  int nextStop(double t) {
    final d = pos(t);
    for (var i = from; i < stopAt.length; i++) {
      if (stopAt[i] >= d - 15 && depart[i] > t) return i;
    }
    return -1;
  }

  /// The feed's guess for stop [i], made at [t]: distance over its usual speed, a stop's wait for each on the way.
  /// It cannot see a jam ahead. -1 once past.
  int eta(double t, int i) {
    if (t >= depart[i] || pos(t) > stopAt[i] + 30) return -1;
    if (t >= arrive[i]) return 0;
    final d = pos(t);
    var between = 0;
    for (var k = from; k < i; k++) {
      if (stopAt[k] > d + 15) between++;
    }
    return math.max(0, ((stopAt[i] - d) / cruise + between * dwell) * etaBias).round();
  }
}

/// A stretch of a metro line as it is ridden: stations at [at] metres and [secs] after leaving.
class Rail {
  final MetroLeg leg;
  final Poly line;
  final List<double> at;
  final List<int> secs;
  final List<DateTime> deps;
  Rail(this.leg, this.line, this.at, this.secs, this.deps);
  int get total => secs.last;

  double along(double elapsed) {
    for (var k = 1; k < secs.length; k++) {
      if (elapsed <= secs[k]) return at[k - 1] + (at[k] - at[k - 1]) * (secs[k] > secs[k - 1] ? (elapsed - secs[k - 1]) / (secs[k] - secs[k - 1]) : 1);
    }
    return at.last;
  }

  /// Stations still to come, the last one counted, [elapsed] seconds into the ride.
  int left(double elapsed) => secs.where((s) => s > elapsed).length;

  static Rail of(MetroLeg leg, MetroNetwork net, DateTime around) {
    final l = net.lines.firstWhere((l) => l.name == leg.lineName);
    final a = l.stations.indexWhere((s) => s.id == leg.from.id), b = l.stations.indexWhere((s) => s.id == leg.to.id);
    final n = l.stations.length, dir = b > a ? 0 : 1, off = net.offsets[l.key]![dir];
    int o(int j) => off[dir == 0 ? j : n - 1 - j];
    final idx = [for (var j = a; j != b + (dir == 0 ? 1 : -1); j += dir == 0 ? 1 : -1) j];
    final line = Poly([for (final p in leg.shape) (lat: p[0], lon: p[1])]);
    final at = <double>[];
    for (final j in idx) {
      at.add(line.project((lat: l.stations[j].lat, lon: l.stations[j].lon), from: at.isEmpty ? 0 : at.last));
    }
    at.last = line.length;
    // Every train of three days that runs from the first station to the last, read straight from the runs.
    final x = dir == 0 ? a : n - 1 - a, y = dir == 0 ? b : n - 1 - b, deps = <DateTime>[];
    for (var shift = -1; shift <= 1; shift++) {
      final day = istMidnight(around, shift);
      for (final (first, last, start) in net.runs[net.serviceOn(day)]?[l.key]?[dir] ?? const <(int, int, int)>[]) {
        if (first <= x && last >= y) deps.add(day.add(Duration(seconds: start + off[x] - off[first])));
      }
    }
    deps.sort();
    return Rail(leg, line, at, [for (final j in idx) o(j) - o(a)], deps);
  }
}

enum Act { home, walkToStop, atStop, onBus, walkToStation, inStation, platform, onTrain, lastWalk, arrived, gaveUp }

/// Everything that can be varied about a run.
class Cfg {
  // The rider.
  double walkMps = 1.33, detour = 1.3;
  int pause = 0, react = 20;
  String answer = 'never';
  // The phone.
  /// 'filtered' is the phone as the app sets it up: after 5 m, or 10 s standing still; 'good' a fix every [fixEvery] seconds even standing still.
  String gps = 'filtered', speed = 'true';
  int fixEvery = 5;
  bool metroGps = true;
  // The feed.
  int lag = 10;
  String conn = 'ok';
  double etaBias = 1;
  // The bus of each bus leg, and the train.
  String bus = 'onTime';
  int headway = 480;
  String metro = 'onTime';
  bool net = true;
  int entry = 150, change = 150;

  /// A bike for the first or last part: 'no', 'start' or 'end', [hailM] metres of it, the rider coming in [hailWait] of the usual time
  /// and going at [hailPace] of the usual speed.
  String hail = 'no';
  double hailWait = 1, hailPace = 1;

  /// Metres from the middle of the station to where they stand on the platform.
  double platformOff = 0;
  int seed = 1;
  int stepEvery = 5;

  /// Save and load the engine at this second, as when the app is closed and opened.
  int? restartAt;

  Map<String, Object> toJson() => {
        'walkMps': walkMps, 'detour': detour, 'pause': pause, 'answer': answer, 'gps': gps, 'speed': speed, 'fixEvery': fixEvery, //
        'metroGps': metroGps, 'lag': lag, 'conn': conn, 'etaBias': etaBias, 'bus': bus, 'headway': headway, 'metro': metro, 'net': net, 'hail': hail, 'hailWait': hailWait, 'hailPace': hailPace, //
        'entry': entry, 'seed': seed, if (restartAt != null) 'restartAt': restartAt!,
      };
  @override
  String toString() => toJson().entries.map((e) => '${e.key}=${e.value}').join(' ');
}

/// A bus leg as it is on the ground. [buses] are made by [World] from the config.
class BusLegTruth {
  final RouteInfo route;
  final Poly line;
  final List<double> stopAt;
  final int board, alight;

  /// When the planned bus is at the boarding stop by the timetable, and its seconds to the stop to get off.
  final double planDep;
  final int planRide;
  final buses = <TruthBus>[];
  BusLegTruth(this.route, this.board, this.alight, this.planDep, this.planRide)
      : line = Poly([for (final s in route.shape) (lat: s[0], lon: s[1])]),
        stopAt = [] {
    for (final s in route.stops) {
      stopAt.add(line.project((lat: s.lat, lon: s.lon), from: stopAt.isEmpty ? 0 : stopAt.last));
    }
  }
  P get boardAt => (lat: route.stops[board].lat, lon: route.stops[board].lon);
  P get alightAt => (lat: route.stops[alight].lat, lon: route.stops[alight].lon);
}

class Step {
  final double t;
  final Act act;
  final int leg;
  final String? busKey;
  final P pos;
  final LiveTrip card;
  final List<TripAlert> alerts;
  final bool fixed;
  Step(this.t, this.act, this.leg, this.busKey, this.pos, this.card, this.alerts, this.fixed);
  String? get chosen => card.options.where((o) => o.chosen).firstOrNull?.vehicleKey;
  bool get riding =>
      const {TripPhase.onBus, TripPhase.getReady, TripPhase.getOffNext, TripPhase.onMetro}.contains(card.phase) && card.title != 'Get off now' ||
      (card.phase == TripPhase.offline && card.title.startsWith('Get off at'));
  bool get leaveNow => card.phase == TripPhase.leaveNow || card.title == 'Leave now';
}

class Finding {
  final String code, detail;
  final double t;
  Finding(this.code, this.t, this.detail);
  @override
  String toString() => '$code @${t.round()}s $detail';
}

/// The buses of a leg, as the config has them run. The planned one is first.
void makeBuses(BusLegTruth l, Cfg cfg, math.Random r) {
  final rideM = l.stopAt[l.alight] - l.stopAt[l.board], stops = l.alight - l.board;
  const dwell = 12.0;
  final cruise = (rideM / math.max(60, l.planRide - stops * dwell)).clamp(2.5, 16.0);
  final from = math.max(0, l.board - 14), no = l.route.id;
  TruthBus bus(String key, double atBoard, {double speed = 1, List<(double, double)> stalls = const []}) =>
      TruthBus(key, l.route, l.line, l.stopAt, board: l.board, atBoard: atBoard, cruise: cruise * speed, dwell: dwell, from: from, stalls: stalls)
        ..etaBias = cfg.etaBias;
  final before = l.stopAt[l.board] - math.min(700, (l.stopAt[l.board] - l.stopAt[from]) * .6);
  final during = l.stopAt[l.board] + rideM * .5;
  var first = l.planDep + 30;
  TruthBus a;
  switch (cfg.bus) {
    case 'early':
      a = bus('$no-A', first - 150);
    case 'late':
      a = bus('$no-A', first + 360, speed: .85);
    case 'stuckBefore':
      a = bus('$no-A', first + 300, stalls: [(before, 300)]);
    case 'stuckDuring':
      a = bus('$no-A', first, stalls: [(during, 300)]);
    case 'bunch':
      a = bus('$no-A', first);
      l.buses.add(bus('$no-A2', first + 40));
    case 'overtake':
      // A2 is behind A in the feed for a long time, then passes it and is at the stop a minute before.
      a = bus('$no-A', first + 60, speed: .7);
      l.buses.add(bus('$no-A2', first));
    case 'frozen':
      a = bus('$no-A', first)..quietFrom = first - 200;
    case 'gpsStuck':
      a = bus('$no-A', first)..gpsStuckFrom = first - 200;
    case 'vanishBefore':
      a = bus('$no-A', first)
        ..quietFrom = first - 200
        ..vanish = true;
    case 'vanishDuring':
      a = bus('$no-A', first)
        ..quietFrom = first + 90
        ..vanish = true;
    case 'quietThenBack':
      a = bus('$no-A', first)
        ..quietFrom = first - 240
        ..quietTo = first + 120;
    default:
      a = bus('$no-A', first);
  }
  l.buses.insert(0, a);
  // The ones before and after it, by the headway.
  for (var k = 1; k <= 6; k++) {
    l.buses.add(bus('$no-N$k', first + k * cfg.headway + (r.nextDouble() - .5) * 60));
  }
  l.buses.add(bus('$no-P', first - cfg.headway));
  if (cfg.bus == 'noLive') {
    for (final b in l.buses) {
      b.silent = true;
    }
  }
}

/// What the phone has of bus [b] at [t]: the time of its newest report that got through, and the moment it shows.
(double ts, double seenAt)? reportOf(TruthBus b, double t, int lag) {
  if (b.silent) return null;
  final phase = (b.key.hashCode % 10).toDouble();
  var ts = ((t - lag - phase) / 10).floorToDouble() * 10 + phase;
  if (ts >= b.quietFrom && ts < b.quietTo) {
    if (b.vanish) return null;
    ts = b.quietFrom - 1;
  }
  if (!b.onRoad(ts)) return null;
  return (ts, math.min(ts, b.gpsStuckFrom));
}

/// One trip, lived through once.
class World {
  final Cfg cfg;
  final TripStart start;
  final DateTime t0;
  final MetroNetwork? truthNet;

  /// Per leg of [start]: a [BusLegTruth] or a [Rail].
  final List<Object> legs;
  final math.Random _r;
  late TripEngine engine;
  World(this.cfg, this.start, this.t0, this.legs, {this.truthNet})
      : _r = math.Random(cfg.seed) {
    engine = TripEngine(start, net: cfg.net ? truthNet : null);
    _where = (lat: start.from.lat, lon: start.from.lon);
  }

  DateTime at(double t) => t0.add(Duration(milliseconds: (t * 1000).round()));
  double secsOf(DateTime d) => d.difference(t0).inMilliseconds / 1000;

  // ---- The feed ----

  final _etas = <({String stopId, String routeId}), Map<String, EtaReading>>{};
  final _buses = <String, Map<String, LiveBus>>{};
  DateTime? _feedAt;
  double _fed = -100;
  var _needs = const TripNeeds();

  bool _offline(double t) => switch (cfg.conn) {
        'lostAll' => t > 30,
        'lostWaiting' => _act == Act.atStop || _act == Act.walkToStop,
        'lostRiding' => _act == Act.onBus,
        'flaky' => (t ~/ 75).isOdd,
        _ => false,
      };

  void _feed(double t) {
    if (_offline(t) || t - _fed < 10 || _needs.routes.isEmpty) return;
    _fed = t;
    _feedAt = at(t);
    _etas
      ..clear()
      ..addEntries([for (final k in _needs.etas) MapEntry(k, {})]);
    _buses
      ..clear()
      ..addEntries([for (final r in _needs.routes) MapEntry(r, {})]);
    for (final l in legs.whereType<BusLegTruth>()) {
      if (!_needs.routes.contains(l.route.id)) continue;
      for (final b in l.buses) {
        final r = reportOf(b, t, cfg.lag);
        if (r == null) continue;
        final (ts, seen) = r;
        for (final k in _needs.etas.where((k) => k.routeId == l.route.id)) {
          final i = l.route.stops.indexWhere((s) => s.id == k.stopId);
          if (i >= 0) _etas[k]![b.key] = EtaReading(b.eta(seen, i), at(ts));
        }
        final next = b.nextStop(seen), p = b.where(seen);
        _buses[l.route.id]![b.key] = LiveBus(
            key: b.key, routeId: l.route.id, vNo: 'KA${b.key}', lat: p.lat, lon: p.lon, halted: false, nextStopId: next < 0 ? null : l.route.stops[next].id, ts: at(ts));
      }
    }
  }

  // ---- The rider ----

  Act _act = Act.home;
  int _leg = 0;
  late P _where;
  double _until = 0, _actSince = 0;
  Poly? _path;
  double _pathFrom = 0, _paused = 0;
  TruthBus? _on;
  double _trainDep = 0;
  bool _told = false;
  double? toldAt, leftAt, arrivedAt;
  bool leftByPlan = false;
  String? chosenWhenTold;
  String footWhenTold = '';
  final rides = <({int leg, TruthBus bus, double on, double off})>[];
  final trains = <({int leg, Rail rail, DateTime sched, double on, double off})>[];
  final atStops = <int, double>{}, atPlatforms = <int, double>{};
  final acts = <(double, Act, int)>[];

  void _set(Act a, double t) {
    _act = a;
    _actSince = t;
    acts.add((t, a, _leg));
  }

  double _mps = 1.33;
  double? bookAt;

  /// From when they booked, once told to: the wait for the bike, then the ride.
  void _bike(HailPart h, double booked, P to, double t, Act a) {
    final from = math.max(t, booked + h.waitSecs * cfg.hailWait);
    _walk(to, from, a, mps: dist(_where, to) * hailDetour / h.rideSecs * cfg.hailPace, detour: hailDetour);
  }

  void _walk(P to, double t, Act a, {double? mps, double? detour}) {
    _mps = mps ?? cfg.walkMps;
    final d = dist(_where, to), f = math.max(1.0, detour ?? cfg.detour), h = d / 2 * math.sqrt(f * f - 1);
    // A dog-leg as long as the streets make it.
    final mid = mix(_where, to, .5), bearing = math.atan2(to.lat - _where.lat, to.lon - _where.lon) + math.pi / 2;
    _path = Poly([_where, move(mid, h * math.cos(bearing), h * math.sin(bearing)), to]);
    _pathFrom = t;
    _paused = 0;
    _set(a, t);
  }

  /// Walks on; true once there.
  bool _walked(double t) {
    final p = _path!;
    var gone = math.max(0.0, t - _pathFrom) * _mps;
    // Stops half way for a while: a shop, a phone call, a red light.
    if (cfg.pause > 0 && gone > p.length / 2) {
      _paused = math.min(cfg.pause.toDouble(), (gone - p.length / 2) / _mps);
      gone -= _paused * _mps;
    }
    _where = p.at(gone);
    return gone >= p.length;
  }

  P _target(int k) => switch (legs[k]) {
        final BusLegTruth l => move(l.boardAt, 4, 3),
        final Rail r => (lat: r.leg.from.lat, lon: r.leg.from.lon),
        _ => throw StateError('leg'),
      };

  void _next(double t) {
    _leg++;
    if (_leg >= legs.length) {
      if (start.remainingM != null) {
        arrivedAt = t;
        return _set(Act.arrived, t);
      }
      final work = (lat: start.to.lat, lon: start.to.lon);
      if (start.hailEnd case final h?) return _bike(h, bookAt ?? t, work, t, Act.lastWalk);
      return _walk(work, t, Act.lastWalk);
    }
    if (legs[_leg] is Rail && legs[_leg - 1] is Rail) {
      _until = t + cfg.change;
      return _set(Act.inStation, t);
    }
    _walk(_target(_leg), t, legs[_leg] is Rail ? Act.walkToStation : Act.walkToStop);
  }

  /// Where the rider is and what they do, when a test tells the story itself instead of the rider deciding.
  (Act, P) Function(double t)? script;

  void _live(double t, LiveTrip? card) {
    if (script != null) {
      final (a, p) = script!(t);
      if (a != _act) _set(a, t);
      _where = p;
      return;
    }
    switch (_act) {
      case Act.home:
        final first = start.legs.first, dep = switch (first) { TripBusLeg(:final dep) => dep, TripMetroLeg(:final leg) => leg.dep.subtract(const Duration(minutes: 3)) };
        if (!_told && card != null && (card.phase == TripPhase.leaveNow || card.title == 'Leave now' || card.title == 'Book a bike now')) {
          _told = true;
          toldAt = t;
          chosenWhenTold = card.options.where((o) => o.chosen).firstOrNull?.vehicleKey;
          footWhenTold = card.foot;
          _until = t + cfg.react;
        }
        final byPlan = dep == null ? 60.0 : secsOf(dep) - first.walkBefore - 30;
        if (_told ? t >= _until : t >= byPlan) {
          leftByPlan = !_told;
          leftAt = t;
          final a = legs[0] is Rail ? Act.walkToStation : Act.walkToStop;
          if (start.hailStart case final h?) {
            _bike(h, t, _target(0), t, a);
          } else {
            _walk(_target(0), t, a);
          }
        }
      case Act.walkToStop:
        if (_walked(t)) {
          atStops[_leg] = t;
          _set(Act.atStop, t);
        }
      case Act.atStop:
        final l = legs[_leg] as BusLegTruth;
        final b = l.buses.where((b) => t >= b.arrive[l.board] && t <= b.depart[l.board] - 2).firstOrNull;
        if (b != null) {
          _on = b;
          _set(Act.onBus, t);
        } else if (t - _actSince > 50 * 60) {
          _set(Act.gaveUp, t);
        }
      case Act.onBus:
        final l = legs[_leg] as BusLegTruth, b = _on!;
        _where = b.where(t);
        if (t >= b.arrive[l.alight] + 4) {
          rides.add((leg: _leg, bus: b, on: _actSince, off: t));
          _where = move(l.alightAt, 4, 3);
          _on = null;
          _next(t);
        }
      case Act.walkToStation:
        if (_walked(t)) {
          _until = t + cfg.entry;
          _set(Act.inStation, t);
        }
      case Act.inStation:
        if (cfg.platformOff > 0 && legs[_leg] is Rail) _where = (legs[_leg] as Rail).line.at(cfg.platformOff);
        if (t >= _until) {
          atPlatforms[_leg] = t;
          _set(Act.platform, t);
        }
      case Act.platform:
        final r = legs[_leg] as Rail, late = _late;
        final sched = r.deps.where((d) => secsOf(d) + late >= _actSince).firstOrNull;
        if (sched == null) return _set(Act.gaveUp, t);
        if (t >= secsOf(sched) + late) {
          _trainDep = secsOf(sched) + late;
          _sched = sched;
          _set(Act.onTrain, t);
        }
      case Act.onTrain:
        final r = legs[_leg] as Rail;
        _where = r.line.at(r.along(t - _trainDep));
        if (t >= _trainDep + r.total + 15) {
          trains.add((leg: _leg, rail: r, sched: _sched!, on: _trainDep, off: t));
          _where = (lat: r.leg.to.lat, lon: r.leg.to.lon);
          _next(t);
        }
      case Act.lastWalk:
        if (_walked(t)) {
          arrivedAt = t;
          _set(Act.arrived, t);
        }
      case Act.arrived || Act.gaveUp:
        break;
    }
  }

  DateTime? _sched;
  int get _late => switch (cfg.metro) { 'late2' => 120, 'late6' => 360, 'early' => -60, _ => 0 };

  // ---- The phone ----

  TripFix? _fix;
  P? _sent;
  double? _relaxedSince;
  double _gapUntil = -1, _lastFix = -100;
  P _prevWhere = (lat: 0, lon: 0);
  double _trueSpeed = 0;

  double _sentAt = -100;

  bool _makeFix(double t) {
    if (cfg.gps == 'none' || t - _lastFix < (cfg.gps == 'filtered' ? 1 : cfg.fixEvery)) return false;
    if (!cfg.metroGps && (_act == Act.inStation || _act == Act.platform || _act == Act.onTrain)) return false;
    if (cfg.gps == 'gappy') {
      if (t < _gapUntil) return false;
      if (_r.nextDouble() < .06) {
        _gapUntil = t + 40 + _r.nextDouble() * 60;
        return false;
      }
    }
    _lastFix = t;
    var acc = 8.0, sd = 4.0;
    if (cfg.gps == 'noisy') (acc, sd) = (45, 25);
    if (cfg.gps == 'filtered') sd = 2;
    var p = move(_where, _g() * sd, _g() * sd);
    // As the app asks the phone: a new place after 5 m, or 50 m once the engine has said relaxed for 20 s,
    // and every 10 s when it stands still.
    if (cfg.gps == 'filtered') {
      final relaxed = _relaxedSince != null && t - _relaxedSince! >= 20, sent = _sent;
      if (sent != null && dist(_where, sent) < (relaxed ? 50 : 5) && t - _sentAt < 10) return false;
      _sent = _where;
      _sentAt = t;
    }
    // Says it is good and is somewhere else.
    if (cfg.gps == 'jumpy' && _r.nextDouble() < .06) {
      final a = _r.nextDouble() * 2 * math.pi, d = 200 + _r.nextDouble() * 400;
      p = move(_where, d * math.cos(a), d * math.sin(a));
      acc = 20;
    }
    final speed = switch (cfg.speed) { 'true' => _trueSpeed, 'zero' => 0.0, 'wrong' => _r.nextDouble() * 12, _ => null };
    _fix = TripFix(lat: p.lat, lon: p.lon, accuracy: acc, speed: speed, at: at(t));
    return true;
  }

  double _g() {
    final u = math.max(1e-12, _r.nextDouble()), v = _r.nextDouble();
    return math.sqrt(-2 * math.log(u)) * math.cos(2 * math.pi * v);
  }

  // ---- Running it ----

  final steps = <Step>[];
  Object? crash;
  StackTrace? crashAt;
  double _asked = -1;
  var _engine2 = 0;

  void run({double maxSecs = 3 * 3600}) {
    LiveTrip? card;
    double? end;
    for (var t = 0.0; t <= maxSecs; t += 1) {
      _prevWhere = _where;
      _live(t, card);
      _trueSpeed = dist(_prevWhere, _where);
      final fixed = _makeFix(t);
      if (t % cfg.stepEvery != 0) continue;
      _feed(t);
      if (cfg.restartAt != null && t >= cfg.restartAt! && _engine2 == 0) {
        _engine2 = 1;
        final saved = engine.save();
        engine = TripEngine(start, net: cfg.net ? truthNet : null)..load(saved);
      }
      TripStep s;
      try {
        s = engine.step(TripInputs(now: at(t), fix: _fix, etas: Map.of(_etas), buses: Map.of(_buses), feedAt: _feedAt, routes: {
          for (final l in legs.whereType<BusLegTruth>())
            if (_needs.routes.contains(l.route.id)) l.route.id: l.route,
        }));
      } catch (e, st) {
        crash = e;
        crashAt = st;
        return;
      }
      final firstAsk = _needs.routes.isEmpty && s.needs.routes.isNotEmpty && steps.isEmpty;
      _needs = s.needs;
      if (firstAsk) {
        _feed(t);
        try {
          s = engine.step(TripInputs(now: at(t), fix: _fix, etas: Map.of(_etas), buses: Map.of(_buses), feedAt: _feedAt, routes: {
            for (final l in legs.whereType<BusLegTruth>())
              if (_needs.routes.contains(l.route.id)) l.route.id: l.route,
          }));
        } catch (e, st) {
          crash = e;
          crashAt = st;
          return;
        }
        _needs = s.needs;
      }
      card = s.trip;
      if (s.alerts.any((a) => a.id == 'book-end')) bookAt ??= t + cfg.react;
      _relaxedSince = s.needs.accuracy == TripAccuracy.relaxed ? (_relaxedSince ?? t) : null;
      steps.add(Step(t, _act, _leg, _on?.key, _where, card, s.alerts, fixed));
      if (card.asks) {
        if (_asked < 0) _asked = t;
        if (cfg.answer == 'truth' && t - _asked >= 15) {
          engine.answerOnBus(_act == Act.onBus && card.legIndex == _leg);
          _asked = -1;
        }
      } else {
        _asked = -1;
      }
      if (_act == Act.arrived || _act == Act.gaveUp) end ??= t + 420;
      if (end != null && t >= end) break;
    }
  }

  // ---- Judging it ----

  final findings = <Finding>[];
  final metrics = <String, List<double>>{};
  void _bad(String code, double t, String detail) => findings.add(Finding(code, t, detail));
  void _m(String name, double v) => (metrics[name] ??= []).add(v);

  /// The longest run of steps in a row for which [test] holds, as (seconds, when it began).
  (double, double) _longest(bool Function(Step s) test) {
    var best = 0.0, bestAt = 0.0;
    double? since;
    for (final s in steps) {
      if (test(s)) {
        since ??= s.t;
        if (s.t - since > best) (best, bestAt) = (s.t - since, since);
      } else {
        since = null;
      }
    }
    return (best, bestAt);
  }

  bool get _feedGood => cfg.conn == 'ok' && cfg.lag <= 60;
  bool get _gpsGood => cfg.gps == 'good' || cfg.gps == 'filtered';

  void judge() {
    if (crash != null) {
      _bad('crash', steps.isEmpty ? 0 : steps.last.t, '$crash\n$crashAt');
      return;
    }
    for (final s in steps) {
      final x = s.card;
      for (final text in [x.title, x.subtitle, x.big, x.bigCaption, x.foot, x.also, x.arrival, x.compact]) {
        if (text.contains('null') || text.contains('NaN') || text.contains('Infinity')) _bad('badText', s.t, text);
      }
      if (x.position < 0 || x.position > x.parts.length || x.position.isNaN) _bad('badPosition', s.t, '${x.position}');
    }
    final truthArrive = arrivedAt;
    if (_act == Act.gaveUp) _bad('riderStranded', steps.last.t, 'no bus or train came for the rider at leg $_leg');

    // Leaving home.
    final busy0 = legs.first is BusLegTruth ? legs.first as BusLegTruth : null;
    if (leftAt != null && busy0 != null) {
      final target = busy0.buses.where((b) => b.key == chosenWhenTold).firstOrNull ?? (toldAt == null ? busy0.buses.first : null);
      final there = atStops[0];
      if (leftByPlan && busy0.buses.any((b) => !b.silent) && cfg.conn == 'ok') _bad('neverToldToLeave', leftAt!, 'rider left by the plan');
      if (target != null && there != null) {
        final margin = target.depart[busy0.board] - there;
        _m(leftByPlan ? 'leaveMarginByPlan_s' : 'leaveMargin_s', margin);
        if (!leftByPlan) {
          final std = toldAt! + cfg.react + dist((lat: start.from.lat, lon: start.from.lon), busy0.boardAt) * 1.3 / 1.333;
          if (margin < 0) {
            final warned = footWhenTold.contains('miss');
            _bad(warned ? 'leaveLate_wasWarned' : (std > target.depart[busy0.board] ? 'leaveLate_evenForStandardWalker' : 'leaveLate_slowWalker'), toldAt!,
                'told at ${toldAt!.round()}s, at stop ${there.round()}s, ${target.key} left ${target.depart[busy0.board].round()}s');
          } else if (target.arrive[busy0.board] - there > 480) {
            _bad('leaveTooEarly', toldAt!, 'waited ${(target.arrive[busy0.board] - there).round()}s at the stop for ${target.key}');
          }
        }
      }
    }

    if (start.hailEnd case final h?) {
      final off = rides.where((r) => r.leg == legs.length - 1).firstOrNull?.off ?? trains.where((r) => r.leg == legs.length - 1).firstOrNull?.off;
      final booked = bookAt == null ? null : bookAt! - cfg.react;
      if (off != null && booked == null) _bad('neverToldToBook', off, 'got off with no bike booked');
      if (off != null && booked != null) {
        _m('bookedBeforeGettingOff_s', off - booked);
        if (off - booked < -60) _bad('toldToBookLate', booked, '${(booked - off).round()}s after getting off');
        // The rider of the bike standing there: longer than the usual wait and four minutes.
        if (off - booked > h.waitSecs + 240) _bad('toldToBookEarly', booked, '${(off - booked).round()}s before getting off, the wait is ${h.waitSecs}s');
      }
    }
    for (final (k, l) in legs.indexed) {
      if (l is BusLegTruth) _judgeBus(k, l);
      if (l is Rail) _judgeTrain(k, l);
    }

    // Where the app thinks they are against where they are.
    final ahead = _longest((s) => s.card.legIndex > s.leg && s.act != Act.arrived && s.card.phase != TripPhase.arrived);
    if (ahead.$1 >= 60) _bad('legAhead', ahead.$2, 'app a leg ahead of the rider for ${ahead.$1.round()}s');
    final behind = _longest((s) =>
        s.card.legIndex < s.leg && s.leg < legs.length && const {Act.walkToStop, Act.atStop, Act.onBus, Act.walkToStation, Act.platform, Act.onTrain}.contains(s.act));
    if (behind.$1 >= 180) _bad('legBehind', behind.$2, 'app a leg behind the rider for ${behind.$1.round()}s');
    final ghost = _longest((s) => s.riding && const {Act.home, Act.walkToStop, Act.atStop, Act.lastWalk, Act.arrived}.contains(s.act));
    if (ghost.$1 >= 45) _bad('saysRidingWhenNot', ghost.$2, 'for ${ghost.$1.round()}s while ${steps.firstWhere((s) => s.t >= ghost.$2).act.name}');
    final platform = _longest((s) => s.riding && s.card.legIndex == s.leg && (s.act == Act.platform || s.act == Act.inStation));
    if (platform.$1 >= 45) _bad('saysOnTrainWhileOnPlatform', platform.$2, 'for ${platform.$1.round()}s');
    final early = steps.where((s) => s.card.phase == TripPhase.arrived && s.act != Act.arrived && start.remainingM == null && dist(s.pos, (lat: start.to.lat, lon: start.to.lon)) > 200).firstOrNull;
    if (early != null) _bad('arrivedTooSoon', early.t, 'rider ${early.act.name}, ${dist(early.pos, (lat: start.to.lat, lon: start.to.lon)).round()} m away');
    if (truthArrive != null) {
      final seen = steps.where((s) => s.card.phase == TripPhase.arrived).firstOrNull;
      if (seen == null) {
        _bad('neverArrived', steps.last.t, 'still ${steps.last.card.phase.name} "${steps.last.card.title}" ${(steps.last.t - truthArrive).round()}s after arriving');
      } else {
        _m('arrivedSeenAfter_s', seen.t - truthArrive);
      }
      // The arrival time shown on the way.
      for (final (name, t) in [('start', 0.0), ('leaving', leftAt ?? 0), ('firstRide', rides.firstOrNull?.on ?? trains.firstOrNull?.on ?? -1)]) {
        final s = t < 0 ? null : steps.where((s) => s.t >= t).firstOrNull, shown = s?.card.arriveAt;
        if (shown != null) _m('arrivalError_${name}_s', secsOf(shown) - truthArrive);
      }
      final worst = steps.where((s) => s.card.arriveAt != null && s.t > (leftAt ?? 0) && s.act != Act.arrived).map((s) => (secsOf(s.card.arriveAt!) - truthArrive).abs()).fold(0.0, math.max);
      _m('arrivalErrorWorstAfterLeaving_s', worst);
    }
    if (_gpsGood) {
      final lost = steps.where((s) => s.card.phase == TripPhase.offRoute).firstOrNull;
      if (lost != null) _bad('offRouteOnRoute', lost.t, 'rider ${lost.act.name}');
      final over = steps.where((s) => s.card.title == 'Get off now').firstOrNull;
      if (over != null) _bad('passedStopNotPassed', over.t, 'rider ${over.act.name}: ${over.card.subtitle}');
    }
    // Restlessness.
    var churn = 0;
    for (var i = 0; i < steps.length; i++) {
      var n = 0;
      for (var j = i + 1; j < steps.length && steps[j].t - steps[i].t <= 60; j++) {
        if (steps[j].card.phase != steps[j - 1].card.phase) n++;
      }
      churn = math.max(churn, n);
    }
    _m('mostPhaseChangesInAMinute', churn.toDouble());
    if (churn >= 6) _bad('phaseChurn', 0, '$churn phase changes within a minute');
    _m('asks', steps.where((s) => s.card.asks).length * cfg.stepEvery.toDouble());
  }

  void _judgeBus(int k, BusLegTruth l) {
    final ride = rides.where((r) => r.leg == k).firstOrNull, there = atStops[k];
    final mine = steps.where((s) => s.leg == k).toList();
    TruthBus? bus(String? key) => l.buses.where((b) => b.key == key).firstOrNull;

    // "Get on" against the bus.
    for (final s in mine.where((s) => s.card.phase == TripPhase.getOn && s.card.legIndex == k)) {
      final b = bus(s.chosen);
      if (b == null) continue;
      final away = b.arrive[l.board] - s.t, gone = s.t - b.depart[l.board];
      if (away > 150) {
        _bad('getOnBusFarAway', s.t, '${b.key} is ${away.round()}s from the stop');
        break;
      }
      if (gone > 90) {
        _bad('getOnBusLongGone', s.t, '${b.key} left ${gone.round()}s ago');
        break;
      }
    }
    if (ride != null && there != null && ride.on - there >= 45 && !ride.bus.silent) {
      final said = mine.any((s) => s.t >= ride.bus.arrive[l.board] - 120 && s.t <= ride.on + 5 && s.card.phase == TripPhase.getOn);
      if (!said) {
        final atOn = mine.where((s) => s.t <= ride.on).lastOrNull;
        _bad(ride.bus.starts > ride.bus.arrive[l.board] - 90 ? 'getOnNotSaid_busStartsHere' : (_feedGood ? 'getOnNotSaid' : 'getOnNotSaid_poorFeed'), ride.on, 'boarded ${ride.bus.key}; card was ${atOn?.card.phase.name} "${atOn?.card.title}" chosen ${atOn?.chosen}');
      }
    }

    // "Missed" against the bus.
    for (final s in steps) {
      for (final a in s.alerts.where((a) => a.id.startsWith('missed-$k-'))) {
        final key = a.id.substring('missed-$k-'.length), b = bus(key);
        if (b == null) continue;
        if (ride != null && ride.bus.key == key && a.title.startsWith('Missed')) {
          _bad(s.t >= ride.on ? 'missedSaidWhileRidingIt' : 'missedSaidThenCaughtIt', s.t, '$key "${a.title}"');
        } else if (s.t < b.arrive[l.board] - 20 && there != null && there <= b.depart[l.board] - 5 && (ride == null || ride.on > b.depart[l.board])) {
          // Said before it came, the rider was there for it, and was not on anything else.
          _bad('missedSaidBeforeItCame', s.t, '$key "${a.title}" ${(b.arrive[l.board] - s.t).round()}s before it came');
        }
      }
    }

    // Flip-flop between buses while waiting.
    final picks = <(double, String)>[];
    for (final s in mine.where((s) => s.act != Act.onBus)) {
      final c = s.chosen;
      if (c != null && (picks.isEmpty || picks.last.$2 != c)) picks.add((s.t, c));
    }
    for (var i = 2; i < picks.length; i++) {
      if (picks[i].$2 == picks[i - 2].$2 && picks[i].$1 - picks[i - 2].$1 < 300) {
        _bad('busFlipFlop', picks[i].$1, picks.sublist(i - 2, i + 1).map((p) => '${p.$2}@${p.$1.round()}').join(' > '));
        break;
      }
    }
    if (ride == null) return;
    final b = ride.bus, on = ride.on, arr = b.arrive[l.alight];
    final during = steps.where((s) => s.t > on && s.t < arr).toList();

    // Noticed that they got on?
    final seen = during.where((s) => s.card.legIndex == k && (s.riding || s.card.asks)).firstOrNull;
    final sure = during.where((s) => s.card.legIndex == k && s.riding).firstOrNull;
    if (sure == null) {
      _bad('rideNeverSeen', on, 'on ${b.key} for ${(arr - on).round()}s; last card ${during.lastOrNull?.card.phase.name} "${during.lastOrNull?.card.title}"');
    } else {
      _m('boardSeenAfter_s', sure.t - on);
      if (sure.t - on > 180) _bad('rideSeenLate', on, '${(sure.t - on).round()}s after boarding ${b.key} (asked after ${seen == null ? '-' : (seen.t - on).round()}s)');
    }
    final dropped = during.where((s) => sure != null && s.t > sure.t && s.card.legIndex == k && !s.riding && !s.card.asks && s.card.phase != TripPhase.missTrain).firstOrNull;
    if (dropped != null) _bad('rideDropped', dropped.t, 'still on ${b.key}, card ${dropped.card.phase.name} "${dropped.card.title}"');

    // The right bus?
    final last = during.where((s) => s.riding && s.card.legIndex == k).lastOrNull;
    if (last != null) {
      final key = last.card.options.firstOrNull?.vehicleKey;
      if (key == null) {
        _m('rideWithoutKnowingWhichBus', 1);
      } else if (key != b.key) {
        _bad('wrongBus', last.t, 'riding ${b.key}, app follows $key');
      }
    }

    // Stops to go.
    var off1 = 0.0, off2 = 0.0, none = 0.0, counted = 0.0, run2 = 0.0, worst2 = 0.0;
    for (final s in during.where((s) => s.riding && s.card.legIndex == k)) {
      final n = s.card.stopsLeft;
      counted += cfg.stepEvery;
      if (n == null) {
        none += cfg.stepEvery;
        run2 = 0;
        continue;
      }
      final a = l.alight - [for (var i = l.board + 1; i <= l.alight; i++) i].firstWhere((i) => b.arrive[i] > s.t, orElse: () => l.alight) + 1;
      final d = l.alight - [for (var i = l.board + 1; i <= l.alight; i++) i].firstWhere((i) => b.depart[i] > s.t, orElse: () => l.alight) + 1;
      final err = math.min((n - a).abs(), (n - d).abs());
      if (err >= 1) off1 += cfg.stepEvery;
      if (err >= 2) {
        off2 += cfg.stepEvery;
        run2 += cfg.stepEvery;
        worst2 = math.max(worst2, run2);
      } else {
        run2 = 0;
      }
    }
    if (counted > 0) {
      _m('stopsNotCounted_share', none / counted);
      _m('stopsOffBy1_share', off1 / counted);
      _m('stopsOffBy2_share', off2 / counted);
    }
    if (worst2 >= 30) _bad('stopCountOffBy2', on, 'for ${worst2.round()}s on ${b.key}');

    // "Get off next stop".
    if (l.alight - l.board >= 2) {
      final off = steps.where((s) => s.t > on && s.t <= arr + 60 && s.card.legIndex == k && s.card.phase == TripPhase.getOffNext).firstOrNull;
      final prevDep = b.depart[l.alight - 1];
      if (off == null || off.t > arr - 15) {
        _bad('getOffSaidLateOrNever', arr, off == null ? 'never' : '${(off.t - arr).round()}s after the stop');
      } else {
        _m('getOffLead_s', arr - off.t);
        final togo = l.alight - [for (var i = l.board + 1; i <= l.alight; i++) i].firstWhere((i) => b.depart[i] > off.t, orElse: () => l.alight) + 1;
        if (togo >= 3 && arr - off.t > 240) _bad('getOffSaidEarly', off.t, '$togo stops and ${(arr - off.t).round()}s before the stop (${(prevDep - off.t).round()}s before the stop before)');
      }
    }
    // Let go of the bus afterwards?
    final after = steps.where((s) => s.t > ride.off && s.card.legIndex == k && s.riding).lastOrNull;
    if (after != null) {
      _m('offSeenAfter_s', after.t - ride.off);
      if (after.t - ride.off > 150) _bad('stillOnBusAfterGettingOff', ride.off, 'for ${(after.t - ride.off).round()}s');
    }
  }

  void _judgeTrain(int k, Rail r) {
    final ride = trains.where((t) => t.leg == k).firstOrNull;
    if (ride == null) return;
    final arr = ride.on + r.total, during = steps.where((s) => s.t > ride.on && s.t < arr).toList();
    // The train the card named when they stepped on.
    final before = steps.where((s) => s.t <= ride.on && s.card.legIndex == k && s.card.due != null && const {TripPhase.waitTrain, TripPhase.change, TripPhase.missTrain}.contains(s.card.phase)).lastOrNull;
    if (before != null && cfg.net) {
      final diff = secsOf(before.card.due!) - secsOf(ride.sched);
      _m('trainShownMinusTaken_s', diff);
      if (diff.abs() > 90 && _late.abs() < 100) _bad('wrongTrainShown', before.t, 'card ${istClock(before.card.due!)}, took the ${istClock(ride.sched)} (${diff.round()}s)');
    }
    final planned = (start.legs[k] as TripMetroLeg).leg.dep;
    for (final s in steps) {
      if (s.alerts.any((a) => a.id == 'missTrain-$k') && !ride.sched.isAfter(planned)) {
        _bad('missTrainSaidButCaught', s.t, 'took the planned ${istClock(planned)}');
      }
    }
    final seen = during.where((s) => s.card.legIndex == k && s.riding).firstOrNull;
    if (seen == null) {
      if (r.total > 120) _bad('trainRideNeverSeen', ride.on, 'last card ${during.lastOrNull?.card.phase.name} leg ${during.lastOrNull?.card.legIndex}');
    } else {
      _m('trainSeenAfter_s', seen.t - ride.on);
      if (seen.t - ride.on > 150) _bad('trainRideSeenLate', ride.on, '${(seen.t - ride.on).round()}s');
    }
    if (r.secs.length > 2) {
      final off = steps.where((s) => s.t > ride.on - 30 && s.t <= arr + 60 && s.card.legIndex == k && s.card.phase == TripPhase.getOffNext).firstOrNull;
      if (off == null || off.t > arr - 15) {
        _bad(cfg.metroGps && _gpsGood ? 'trainGetOffLateOrNever' : 'trainGetOffLateOrNever_noPlace', arr, off == null ? 'never' : '${(off.t - arr).round()}s after arriving');
      } else {
        _m('trainGetOffLead_s', arr - off.t);
        final togo = r.left(off.t - ride.on);
        if (togo >= 3) _bad(cfg.metroGps && _gpsGood ? 'trainGetOffEarly' : 'trainGetOffEarly_noPlace', off.t, '$togo stations and ${(arr - off.t).round()}s before');
      }
    }
    final n = during.where((s) => s.riding && s.card.legIndex == k && s.card.stopsLeft != null).toList();
    var wrong = 0;
    for (final s in n) {
      if ((s.card.stopsLeft! - r.left(s.t - ride.on)).abs() >= 2) wrong++;
    }
    if (wrong * cfg.stepEvery >= 60) _bad(cfg.metroGps && _gpsGood ? 'stationCountOffBy2' : 'stationCountOffBy2_noPlace', ride.on, 'for ${wrong * cfg.stepEvery}s');
  }

  /// The run as lines, one per change of what the card says (walking metres aside).
  String trace({bool all = false}) {
    final out = StringBuffer();
    String? last;
    for (final s in steps) {
      final x = s.card;
      final key = '${s.act.name}/${s.leg}${s.busKey == null ? '' : '(${s.busKey})'} | ${x.phase.name}/${x.legIndex} | ${x.title} | ${s.chosen ?? x.options.firstOrNull?.vehicleKey ?? ''} | ${x.stopsLeft} | ${x.foot.replaceAll(RegExp(r'\d+'), '')}';
      if (!all && key == last && s.alerts.isEmpty) continue;
      last = key;
      out.writeln('${s.t.round().toString().padLeft(5)} ${s.act.name}/${s.leg}${s.busKey == null ? '' : '(${s.busKey})'} | ${x.phase.name}/${x.legIndex} | ${x.title} | ${x.subtitle} | ${s.chosen ?? x.options.firstOrNull?.vehicleKey ?? ''} | ${x.big} ${x.bigCaption} | ${x.foot} | left ${x.stopsLeft} | ${x.arrival} ${[for (final a in s.alerts) a.id]}');
    }
    return '$out';
  }
}
