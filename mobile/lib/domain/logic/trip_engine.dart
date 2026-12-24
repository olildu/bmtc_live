import 'dart:math' as math;

import '../../core/geo.dart';
import '../../core/ist.dart';
import '../../core/theme.dart' show serviceTag;
import '../entities/entities.dart';
import '../entities/hail.dart';
import '../entities/live_trip.dart';
import '../entities/metro.dart';
import 'live_logic.dart';
import '../../core/walking.dart';
import 'metro_logic.dart' show metroChange, stationEntry;
import 'plan_logic.dart' show sliceShape;
import 'trip_geo.dart';
import 'trip_logic.dart' show leaveSpare, unseenBusWait;

const _badFix = 150.0, _goodFix = 100.0;
const _atStop = 60.0, _atEnd = 50.0;
const _near = 150.0, _overshot = 400.0, _offPath = 500.0;

/// Metres a second: slower is walking or standing, faster is riding.
const _slowMps = 2.3, _fastMps = 3.0;

/// A city bus covers at most about this much between two reports.
const _busMps = 12.0;
const _showFor = Duration(seconds: 40), _askAfter = 30, _assumeAfter = 150, _giveUpAfter = 300;
const _feedOld = Duration(minutes: 2);

const _feedGrace = 20;

/// Seconds from the door of a station to the platform: a train sooner than this is not worth trying.
/// Without a place for the phone the walk is a guess, and the longer time would only put off train after train.
const _tightTrain = 120, _tightTrainBlind = 60;

/// Somebody who has not set off yet is not sent running for a bus this many seconds out of reach when another one comes.
const _outOfReach = 30;

enum _Stage { toBus, bus, toMetro, metro, lastWalk, arrived }

/// A bus of one of the leg's options. [option] is its index.
class _Cand {
  final String key;
  final int option;
  final Ride ride;
  final EtaReading? reading;
  final LiveBus? bus;
  final int? away;
  final int eta;
  final bool live, left;
  const _Cand(this.key, this.option, this.ride, this.reading, this.bus, this.away, this.eta, this.live, this.left);
}

/// The bus ride as it is now. [left] is null when nothing can count the stops.
class _RideNow {
  final int? left;
  final String? next;
  final int secs;
  final double done;
  final bool live, byPhone, guess, passed;
  final LiveBus? bus;
  const _RideNow(
      {this.left, this.next, required this.secs, required this.done, this.live = false, this.byPhone = false, this.guess = false, this.passed = false, this.bus});
}

/// A metro leg's stations: [at] is seconds after leaving, [path] where they are along the track.
class _Rail {
  final RidePath path;
  final List<int> at;
  const _Rail(this.path, this.at);
  int get total => at.last;

  double elapsed(double along) {
    for (var k = 1; k < at.length; k++) {
      final a = path.at[k - 1], b = path.at[k];
      if (along <= b || k == at.length - 1) {
        return at[k - 1] + (at[k] - at[k - 1]) * (b > a ? ((along - a) / (b - a)).clamp(0.0, 1.0) : 1.0);
      }
    }
    return 0;
  }

  /// Index of the next station.
  int next(double secs) {
    for (var k = 1; k < at.length; k++) {
      if (at[k] > secs + 5) return k;
    }
    return at.length - 1;
  }
}

typedef _Walk = ({int left, bool at, bool known, double? metres});
typedef _Card = LiveTrip Function(TripPhase phase,
    {required String title,
    String subtitle,
    String badge,
    String badgeTag,
    TripPartKind kind,
    String big,
    String caption,
    TripTone tone,
    String? compact,
    DateTime? due,
    required double position,
    bool vehicleLive,
    String foot,
    TripTone? footTone,
    String also,
    List<TripOption> options,
    int? stopsLeft,
    int? walkLeft});
typedef _Lost = LiveTrip Function(String to, double position, {int? walkLeft});

/// Decides where someone is on their trip and what the card says. No clock, network or phone in it: everything comes in
/// through [step], so any trip can be replayed in a test.
class TripEngine {
  final TripStart start;
  final MetroNetwork? net;
  TripEngine(this.start, {this.net}) {
    _stage = _before(0);
    for (final l in start.legs) {
      final m = l is TripMetroLeg ? l.leg : null;
      _deps.add(m?.dep);
      _arrs.add(m?.arr);
      _baseDeps.add(m?.dep);
    }
  }

  // Everything from here to [_sent] is saved.
  int _leg = 0;
  late _Stage _stage;
  DateTime? _began, _since, _departed, _atSince, _arrivedAt;
  double _pace = walkPace;
  TripFix? _last;
  LatLon? _from, _prevEnd;

  /// Of the current walk: which place, and the seconds it took at first.
  String? _placeId;
  bool _at = false;
  int _walkTotal = 0;
  double _walkDone = 0;

  String? _chosen, _vehicle;
  bool _pinned = false, _assumed = false;
  int _option = 0;
  final _gone = <String>{};
  final _seen = <String, DateTime>{}, _leftAt = <String, DateTime>{};
  String? _askKey;
  DateTime? _askAt, _missedUntil;
  String _missedNo = '';
  DateTime? _boardedAt, _rideDue;
  int? _rideLeft;
  bool _nearEnd = false, _over = false;

  final _deps = <DateTime?>[], _arrs = <DateTime?>[], _baseDeps = <DateTime?>[];
  int _delay = 0;
  bool _moved = false;
  DateTime? _trainUntil;
  int _trainExtra = 0;
  bool _trainGone = false;
  double _lastAlong = 0;
  final _sent = <String>{};

  // Short-lived evidence, gathered again after a restart.
  late DateTime _now;

  /// When this engine took over, new or loaded.
  DateTime? _woke;
  TripFix? _pending;
  DateTime? _lastSeen, _passedSince, _apartSince, _nearSince, _offSince, _destSince, _awayAt;
  bool _newFix = false;
  final _trail = <TripFix>[];
  int _away = 0, _walked = 0, _pathHits = 0;
  final _hits = <String, (int, double)>{};
  bool? _answer;
  String? _leaveShown, _getOnShown;
  var _alerts = <TripAlert>[];
  final _paths = <String, RidePath?>{};
  final _rails = <int, _Rail>{};

  /// Called on every new reading and at least every 5 seconds.
  TripStep step(TripInputs i) {
    _now = i.now;
    _began ??= _now;
    _woke ??= _now;
    _since ??= _now;
    _alerts = [];
    _takeFix(i.fix);
    for (var n = 0; n < 12 && _advance(i); n++) {
      // One fix is one piece of evidence, however many steps are taken on it.
      _newFix = false;
    }
    _answer = null;
    final end = _estimate(i);
    _checkRoute(i);
    final trip = _view(i, end.at, end.guess);
    return TripStep(
      trip: trip,
      needs: _needs(trip),
      alerts: _alerts,
      done: _arrivedAt != null && _now.difference(_arrivedAt!) >= const Duration(minutes: 5),
    );
  }

  /// The answer to "Are you on the 500-D?". Takes effect on the next [step].
  void answerOnBus(bool yes) => _answer = yes;

  /// Follow this bus from [LiveTrip.options] rather than the one chosen for you.
  void choose(String vehicleKey) {
    if (_stage != _Stage.toBus) return;
    _chosen = vehicleKey;
    _pinned = true;
    _askKey = null;
    _askAt = _missedUntil = null;
    _gone.remove(vehicleKey);
    _leftAt.remove(vehicleKey);
  }

  // ---- The phone ----

  void _takeFix(TripFix? f) {
    _newFix = false;
    if (f == null || f.at == _lastSeen) return;
    _lastSeen = f.at;
    if (f.accuracy > _badFix || f.accuracy < 0 || _now.difference(f.at) > const Duration(minutes: 5)) return;
    final last = _last;
    if (last != null && f.at.isBefore(last.at)) return;
    bool fits(TripFix a) =>
        distanceM(a.lat, a.lon, f.lat, f.lon) <= 35 * f.at.difference(a.at).inMilliseconds.abs() / 1000 + a.accuracy + f.accuracy;
    if (last != null && !fits(last)) {
      final p = _pending;
      _pending = f;
      if (p == null || !fits(p)) return;
      _trail
        ..clear()
        ..add(p);
    }
    _pending = null;
    _last = f;
    _newFix = true;
    _trail
      ..add(f)
      ..removeWhere((t) => f.at.difference(t.at).inSeconds > 90);
    final v = _measured(40, 60);
    if (v != null && v.$1 * 60 >= 40 && v.$1 < _slowMps && _stage != _Stage.bus && _stage != _Stage.metro) {
      _pace = (_pace * .8 + v.$1 * 60 * .2).clamp(walkPace * .75, walkPace * 1.4);
    }
  }

  /// Metres a second and metres, start to end, over about the last [ideal] seconds of fixes and at least [min].
  (double, double)? _measured(int min, int ideal) {
    if (_trail.length < 2) return null;
    final b = _trail.last;
    (double, TripFix)? best;
    for (final a in _trail) {
      final s = b.at.difference(a.at).inMilliseconds / 1000;
      if (s >= min && (best == null || (s - ideal).abs() < (best.$1 - ideal).abs())) best = (s, a);
    }
    if (best == null) return null;
    final d = distanceM(best.$2.lat, best.$2.lon, b.lat, b.lon);
    return (d / best.$1, d);
  }

  TripFix? _pos(int maxAge, [double accuracy = _goodFix]) {
    final p = _last;
    return p == null || p.accuracy > accuracy || _now.difference(p.at).inSeconds > maxAge ? null : p;
  }

  bool get _fast {
    final f = _last;
    if (f == null || _now.difference(f.at).inSeconds > 40) return false;
    if ((f.speed ?? -1) >= _fastMps) return true;
    // A phone can report a speed of 0 while its place moves on, so a low one is checked against that.
    final v = _measured(8, 15);
    return v != null && v.$1 >= _fastMps && v.$2 > f.accuracy + 15;
  }

  bool get _slow {
    final f = _last;
    if (f == null || _now.difference(f.at).inSeconds > 60) return false;
    if (_fast) return false;
    if (f.speed != null && f.speed! >= 0) return f.speed! < _slowMps;
    final v = _measured(10, 20);
    return v != null && (v.$1 < _slowMps || v.$2 < f.accuracy);
  }

  static double _dist(TripFix p, double lat, double lon) => distanceM(p.lat, p.lon, lat, lon);

  /// The walk to a place from where the phone is, or by the clock ([plan] seconds) when it can't tell.
  _Walk _walkTo(String id, double lat, double lon, int plan, {double within = _atStop}) {
    final p = _pos(300), from = _departed, hail = _hail;
    if (_placeId != id) {
      _placeId = id;
      _at = false;
      _atSince = null;
      _away = _walked = 0;
      _walkTotal = 0;
      _from = p == null ? null : (lat: p.lat, lon: p.lon);
    }
    var left = plan;
    double? d;
    if (p != null) {
      _from ??= (lat: p.lat, lon: p.lon);
      d = _dist(p, lat, lon);
      if (!_at && d <= within) {
        _arriveAt(p.at.isBefore(_since!) ? _now : p.at);
      } else if (_at && _awayAt != p.at) {
        _awayAt = p.at;
        // Fast is riding away, which the bus and train steps judge.
        _away = d > 120 + p.accuracy && !_fast ? _away + 1 : 0;
        if (_away >= 3) {
          _at = false;
          _atSince = null;
        }
      }
      final age = _now.difference(p.at).inSeconds;
      left = (d * walkDetour / _pace * 60).round() - (from != null && age > 30 ? age - 30 : 0);
      if (hail != null && d > _hailNear) {
        // Still waiting for the rider, until the phone is clearly somewhere else.
        if (!_onHail && distanceM(_from!.lat, _from!.lon, p.lat, p.lon) > math.max(250, 2 * p.accuracy)) _onHail = true;
        final waited = _bookedAt == null ? 0 : _now.difference(_bookedAt!).inSeconds;
        final wait = _onHail ? 0 : math.max(60, hail.waitSecs - waited);
        left = (d * hailDetour / (hail.km * 1000) * hail.rideSecs).round() + hailDropSecs + wait;
      }
      if (!_at && left <= 0) _arriveAt(_now);
    } else if (hail != null && _bookedAt != null) {
      // No place to go by: it comes after the usual wait and takes the usual time.
      left = plan - _now.difference(_bookedAt!).inSeconds;
      if (from == null) left = math.max(left, plan - hail.waitSecs + 60);
      if (!_at && left <= 0) _arriveAt(_now);
    } else if (from != null) {
      left = plan - _now.difference(from).inSeconds;
      if (!_at && left <= 0) _arriveAt(from.add(Duration(seconds: plan)));
    }
    left = _at ? 0 : math.max(0, left);
    _walkTotal = math.max(_walkTotal, left);
    final f = _from, whole = f == null ? 0.0 : distanceM(f.lat, f.lon, lat, lon);
    final done = d != null && whole > 0 ? 1 - d / whole : (_walkTotal > 0 ? 1 - left / _walkTotal : 0.0);
    _walkDone = _at ? 1 : done.clamp(0.0, .97);
    return (left: left, at: _at, known: p != null, metres: d);
  }

  /// Closer than this it is quicker to walk.
  static const _hailNear = 300.0;

  /// The bike or auto for the part they are on, if that is not a walk.
  HailPart? get _hail => switch (_stage) {
        _Stage.toBus || _Stage.toMetro => _leg == 0 ? start.hailStart : null,
        _Stage.lastWalk => start.hailEnd,
        _ => null,
      };

  /// When they were told to book it, and whether they are riding it.
  DateTime? _bookedAt;
  bool _onHail = false;

  /// The same words for a ride as for a walk.
  String _say(String s) {
    final h = _hail, what = h?.kind == HailKind.auto ? 'auto' : 'bike';
    if (h == null || s.isEmpty) return s;
    return switch (s) {
      'Leave now' => '${_vowel(what)} now',
      'Leave soon' => '${_vowel(what)} soon',
      'to leave' => 'to book',
      'walk' => 'by $what',
      'Walk faster' => 'It will be tight',
      _ => s
          .replaceFirst(RegExp(r'^Walk to '), _onHail || _stage != _Stage.lastWalk ? '${what == 'auto' ? 'Auto' : 'Bike'} to ' : '${_vowel(what)} to ')
          .replaceFirst(' min walk', ' min by $what')
          .replaceFirst('walk faster', 'it will be tight'),
    };
  }

  static String _vowel(String what) => what == 'auto' ? 'Book an auto' : 'Book a bike';

  /// What to book now, once they were told to and until they ride.
  HailOffer? _offer() {
    final last = _leg >= start.legs.length - 1, out = last && start.remainingM == null ? start.hailEnd : null;
    if (_hail != null && _stage != _Stage.lastWalk) {
      final p = _pos(300), h = _hail!;
      if (_bookedAt == null || _onHail || _at) return null;
      final (name, lat, lon) = switch (start.legs.first) {
        TripBusLeg(:final options) => (options[_option].board.name, options[_option].board.lat, options[_option].board.lon),
        TripMetroLeg(:final leg) => (leg.from.name, leg.from.lat, leg.from.lon),
      };
      return HailOffer(
          part: h, fromName: start.from.name, toName: name, from: p == null ? (lat: start.from.lat, lon: start.from.lon) : (lat: p.lat, lon: p.lon), to: (lat: lat, lon: lon));
    }
    if (out == null || _bookedAt == null || _onHail || _stage == _Stage.arrived || _stage == _Stage.toBus || _stage == _Stage.toMetro) return null;
    final LatLon from = switch (start.legs.last) {
      TripBusLeg(:final planned) => (lat: planned.alight.lat, lon: planned.alight.lon),
      TripMetroLeg(:final leg) => (lat: leg.to.lat, lon: leg.to.lon),
    };
    return HailOffer(part: out, fromName: _lastStop, toName: start.to.name, from: from, to: (lat: start.to.lat, lon: start.to.lon));
  }

  /// On the last ride: say it in time for the rider to be there when they get off.
  bool _bookAhead(int secs) {
    final h = start.hailEnd;
    if (h == null || start.remainingM != null || _leg != start.legs.length - 1) return false;
    if (_bookedAt == null && secs > h.waitSecs) return false;
    _bookedAt ??= _now;
    final auto = h.kind == HailKind.auto;
    _alert('book-end', auto ? 'Book your auto now' : 'Book your bike now', 'From $_lastStop to ${start.to.name}, about ₹${h.fare}. You get off in ${_mins(math.max(60, secs))}.');
    return true;
  }

  void _arriveAt(DateTime t) {
    _at = true;
    _away = 0;
    _atSince = t.isAfter(_now) ? _now : t;
    _departed ??= _atSince;
  }

  /// Leaving home: the phone came clearly closer, or without it, the moment to leave passed.
  void _checkDeparted(double lat, double lon, DateTime? leaveBy) {
    if (_departed != null) return;
    final p = _pos(300), from = _from;
    if (p == null && _hail != null && _bookedAt != null) {
      if (_now.difference(_bookedAt!).inSeconds >= _hail!.waitSecs - 60) _departed = _now;
    } else if (p == null) {
      if (leaveBy != null && !_now.isBefore(leaveBy.add(const Duration(seconds: 60)))) _departed = leaveBy;
    } else if (from != null && _newFix) {
      final closer = distanceM(from.lat, from.lon, lat, lon) - _dist(p, lat, lon);
      _walked = closer > math.max(40, p.accuracy) ? _walked + 1 : 0;
      if (_walked >= 2) _departed = _now;
    }
  }

  // ---- Moving through the trip ----

  _Stage _before(int leg) {
    if (leg >= start.legs.length) return start.remainingM != null ? _Stage.arrived : _Stage.lastWalk;
    return start.legs[leg] is TripBusLeg ? _Stage.toBus : _Stage.toMetro;
  }

  TripBusLeg get _busLeg => start.legs[_leg] as TripBusLeg;
  MetroLeg get _metroLeg => (start.legs[_leg] as TripMetroLeg).leg;

  bool _advance(TripInputs i) =>
      _checkHere() ||
      switch (_stage) {
        _Stage.toBus => _toBus(i),
        _Stage.bus => _onBus(i),
        _Stage.toMetro => _toMetro(),
        _Stage.metro => _onMetro(),
        _Stage.lastWalk => _lastWalk(),
        _Stage.arrived => _arrive(_since!),
      };

  bool _arrive(DateTime at) {
    if (_arrivedAt != null) return false;
    _stage = _Stage.arrived;
    _arrivedAt = at;
    _over = false;
    return true;
  }

  /// Standing at the destination counts as arrived, however they got there.
  bool _checkHere() {
    final p = _pos(60), to = start.to, walking = _stage == _Stage.lastWalk;
    final far = distanceM(start.from.lat, start.from.lon, to.lat, to.lon) > 400;
    if (_stage == _Stage.arrived || start.remainingM != null || !far || p == null || !_slow || _dist(p, to.lat, to.lon) > (walking ? _near : _atEnd)) {
      _destSince = null;
      return false;
    }
    _destSince ??= _now;
    return _now.difference(_destSince!).inSeconds >= (walking ? 180 : 60) && _arrive(_now);
  }

  bool _finishLeg(DateTime end, double lat, double lon) {
    // Taken off by the clock alone, moving on is a late ride and not a missed stop.
    final p = _pos(60);
    _prevEnd = p != null && _dist(p, lat, lon) <= _overshot ? (lat: lat, lon: lon) : null;
    _leg++;
    _stage = _before(_leg);
    _resetLeg(end);
    return true;
  }

  void _resetLeg(DateTime at) {
    _onHail = false;
    _since = _departed = at;
    _placeId = _chosen = _vehicle = _askKey = null;
    _askAt = _missedUntil = _boardedAt = _rideDue = _passedSince = _apartSince = _nearSince = _offSince = _atSince = null;
    _rideLeft = null;
    _at = _pinned = _assumed = _nearEnd = _over = _moved = false;
    _option = _delay = _pathHits = 0;
    _lastAlong = 0;
    _gone.clear();
    _seen.clear();
    _leftAt.clear();
    _hits.clear();
  }

  // ---- Getting to a bus ----

  static int _index(RouteInfo r, Stop s) {
    final i = r.stops.indexWhere((x) => x.id == s.id);
    if (i >= 0) return i;
    var best = -1, d = 150.0;
    for (final (k, x) in r.stops.indexed) {
      final m = distanceM(x.lat, x.lon, s.lat, s.lon);
      if (m < d) (best, d) = (k, m);
    }
    return best;
  }

  static Set<String> _ids(Ride r) => {r.routeId, ...r.routeIds};

  Map<String, _Cand> _cands(TripBusLeg leg, TripInputs i) {
    final out = <String, _Cand>{};
    for (final (n, r) in leg.options.indexed) {
      final etas = newestEtas({for (final id in _ids(r)) id: i.etas[(stopId: r.board.id, routeId: id)] ?? const {}});
      final buses = newestBuses([for (final id in _ids(r)) i.buses[id] ?? const {}]);
      for (final key in {...etas.keys, ...buses.keys}) {
        final e = etas[key]?.eta, b = buses[key], old = out[key];
        if (old != null && (e == null || (old.reading != null && !e.ts.isAfter(old.reading!.ts)))) continue;
        final info = i.routes[b?.routeId ?? etas[key]?.routeId];
        int? away;
        if (info != null && b?.nextStopId != null && freshness(b!.ts, _now) != Freshness.gone) {
          final at = _index(info, r.board), next = info.stops.indexWhere((s) => s.id == b.nextStopId);
          if (at >= 0 && next >= 0) away = at - next;
        }
        final known = e != null && freshness(e.ts, _now) != Freshness.gone;
        final live = known && freshness(e.ts, _now) == Freshness.live && (b == null || freshness(b.ts, _now) == Freshness.live);
        final left = (known && e.seconds < 0) || (away != null && away < 0);
        out[key] = _Cand(key, n, r, e, b, away, known ? e.at(_now) : -1, live, left);
      }
    }
    return out;
  }

  /// Remembers when each bus was due, and when it left.
  void _notice(Map<String, _Cand> cands) {
    for (final c in cands.values) {
      if (!c.live || c.left) continue;
      _seen[c.key] = _now.add(Duration(seconds: c.eta));
      _leftAt.remove(c.key);
    }
    _seen.removeWhere((k, due) => _now.difference(due).inMinutes > 60);
    _seen.forEach((k, due) {
      if (_leftAt.containsKey(k)) return;
      final late = _now.difference(due).inSeconds, c = cands[k];
      if (c != null && c.left) {
        _leftAt[k] = late > 60 ? due : _now;
      } else if ((c == null || !c.live) && late > 60) {
        _leftAt[k] = due;
      }
    });
  }

  double _apart(TripFix p, LiveBus b) =>
      math.max(0, _dist(p, b.lat, b.lon) - _busMps * math.min(120, p.at.difference(b.ts).inSeconds.abs()));

  /// The bus the phone is moving along with, once two or more fixes agree.
  _Cand? _ridingWith(Map<String, _Cand> cands) {
    final p = _pos(40);
    if (p == null) return null;
    if (_newFix && _fast) {
      for (final c in cands.values) {
        final b = c.bus, board = c.ride.board;
        if (b == null || freshness(b.ts, _now) != Freshness.live) continue;
        final past = c.left || _leftAt.containsKey(c.key);
        if (past && _dist(p, board.lat, board.lon) > 120 && _apart(p, b) <= 100 + p.accuracy / 2) {
          final (n, sum) = _hits[c.key] ?? (0, 0.0);
          _hits[c.key] = (n + 1, sum + _dist(p, b.lat, b.lon));
        } else {
          _hits.remove(c.key);
        }
      }
    }
    final all = [
      for (final e in _hits.entries)
        if (e.value.$1 >= 2 && cands[e.key] != null) (cands[e.key]!, e.value.$1, e.value.$2 / e.value.$1),
    ]..sort((a, b) => a.$3.compareTo(b.$3));
    if (all.isEmpty) return null;
    if (all.length > 1 && all[1].$3 - all[0].$3 < 40 && all[0].$2 < 4) return null;
    return all.first.$1;
  }

  RidePath? _path(Ride r, TripInputs i, [String? routeId]) {
    final info = i.routes[routeId] ?? [for (final id in _ids(r)) i.routes[id]].nonNulls.firstOrNull;
    if (info == null) return null;
    return _paths.putIfAbsent('${info.id}@${r.board.id}>${r.alight.id}', () {
      final a = _index(info, r.board), b = _index(info, r.alight);
      if (a < 0 || b <= a) return null;
      return RidePath(sliceShape(info.shape, info.stops[a], info.stops[b]),
          [for (final s in info.stops.sublist(a, b + 1)) (id: s.id, name: s.name, lat: s.lat, lon: s.lon)]);
    });
  }

  /// Moving down the road the bus takes, with no bus reporting there.
  bool _ridingAlong(Ride r, TripInputs i) {
    final p = _pos(40), path = _path(r, i);
    if (p == null || path == null || !_newFix) return false;
    final at = path.track.project(p.lat, p.lon);
    if (_fast && at.off <= 120 && at.at > 350 && at.at > _lastAlong) {
      _pathHits++;
    } else if (_fast || at.at < 120) {
      _pathHits = 0;
    }
    _lastAlong = at.at;
    return _pathHits >= 3;
  }

  bool _board(String? key, int option, DateTime at, {bool assumed = false}) {
    _bookedAt = null;
    _stage = _Stage.bus;
    _vehicle = key;
    _option = option;
    _boardedAt = at;
    _assumed = assumed;
    _rideDue = key == null ? _busLeg.arr : null;
    _rideLeft = null;
    _askKey = null;
    _askAt = _missedUntil = _apartSince = _passedSince = _offSince = null;
    _lastAlong = 0;
    _hits.clear();
    return true;
  }

  void _miss(String key, String no, {required bool say, bool early = false}) {
    _gone.add(key);
    _chosen = _askKey = null;
    _askAt = null;
    _pinned = false;
    if (!say) return;
    _missedNo = '${early ? 'Too late for' : 'Missed'} the $no';
    _missedUntil = _now.add(_showFor);
  }

  EtaReading? _dropReading(Ride r, String? key, TripInputs i) => key == null
      ? null
      : newestEtas({for (final id in _ids(r)) id: i.etas[(stopId: r.alight.id, routeId: id)] ?? const {}})[key]?.eta;

  /// Seconds until this bus is at the stop to get off, and whether the feed says so.
  (int, bool) _dropSecs(_Cand c, TripInputs i) {
    final e = _dropReading(c.ride, c.key, i);
    if (e != null && e.seconds >= 0 && freshness(e.ts, _now) == Freshness.live && e.at(_now) > c.eta) return (e.at(_now), true);
    return (c.eta + c.ride.rideSecs, false);
  }

  int _walkSecsTo(_Cand c) {
    final b = c.ride.board;
    if (_placeId == b.id && _at) return 0;
    final p = _pos(300), from = _departed;
    if (_hail != null) return _busWalk().left;
    if (p != null) return (_dist(p, b.lat, b.lon) * walkDetour / _pace * 60).round();
    return from == null ? _busLeg.walkBefore : math.max(0, _busLeg.walkBefore - _now.difference(from).inSeconds);
  }

  /// The buses still to come, soonest first.
  List<_Cand> _coming(Map<String, _Cand> cands) => [
        for (final c in cands.values)
          if (c.live && !c.left && !_gone.contains(c.key)) c,
      ]..sort((a, b) => a.eta.compareTo(b.eta));

  /// Tight, but not lost yet.
  bool _worthRunning(_Cand c) {
    final walk = _walkSecsTo(c);
    return walk == 0 || (c.eta >= walk - 60 && c.eta >= walk * .7 - 15);
  }

  void _pick(Map<String, _Cand> cands, TripInputs i) {
    final coming = _coming(cands), known = _pos(300) != null;
    var cur = _chosen == null ? null : cands[_chosen];
    final able = coming.where((c) => c.eta >= _walkSecsTo(c)).toList();
    // Too far away to make it: on to the next one, or keep hoping if there is none and they are already walking.
    bool late(_Cand c) => !_worthRunning(c) || (_leg == 0 && _departed == null && able.isNotEmpty && c.eta < _walkSecsTo(c) - _outOfReach);
    if (cur != null && cur.live && !cur.left && !_pinned && known && late(cur) && (_departed == null || able.isNotEmpty)) {
      final told = _leaveShown == cur.key;
      _miss(cur.key, cur.ride.routeNo, say: told || _departed != null, early: true);
      able.remove(cur);
      cur = null;
    }
    // Gone quiet, but it may only be late with its report.
    if (cur != null && !cur.live && !_pinned && able.isNotEmpty) cur = null;
    cur ??= able.where((c) => c.key == _busLeg.vehicleKey).firstOrNull ?? able.firstOrNull ?? coming.where((c) => !_gone.contains(c.key) && _worthRunning(c)).lastOrNull;
    if (cur != null && cur.live && !_pinned && !(_at && cur.eta < 45)) {
      final at = _dropSecs(cur, i).$1;
      final better = [
        for (final c in able)
          if (c.key != cur.key) (c, _dropSecs(c, i).$1),
      ]..sort((a, b) => a.$2.compareTo(b.$2));
      if (better.isNotEmpty && better.first.$2 + 180 <= at) cur = better.first.$1;
    }
    _chosen = cur?.key;
    if (cur != null) _option = cur.option;
  }

  bool _toBus(TripInputs i) {
    final leg = _busLeg, cands = _cands(leg, i);
    _notice(cands);
    final could = _couldBoard(leg.options[_option].board.lat, leg.options[_option].board.lon), on = _ridingWith(cands);
    if (could && on != null) return _board(on.key, on.option, _now);
    if (_skipAhead(i)) return true;
    if (could && _ridingAlong(leg.options[_option], i)) {
      final recent = _leftAt.entries.where((e) => _now.difference(e.value).inMinutes < 6).toList()
        ..sort((a, b) => b.value.compareTo(a.value));
      final key = _leftAt.containsKey(_chosen) ? _chosen : recent.firstOrNull?.key;
      return _board(key, cands[key]?.option ?? _option, _now);
    }
    if (_answer != null && _askKey != null) {
      final key = _askKey!, yes = _answer!;
      _answer = null;
      if (yes) return _board(key.isEmpty ? null : key, cands[key]?.option ?? _option, _askAt!);
      _miss(key, leg.options[_option].routeNo, say: true);
      // The planned time was about the same bus, and it has been answered.
      _planUsed = true;
    }

    final left = _chosen == null ? null : _leftAt[_chosen];
    if (left == null && (_askKey == null || _askKey == '')) _pick(cands, i);
    final ride = leg.options[_option], w = _walkTo(ride.board.id, ride.board.lat, ride.board.lon, leg.walkBefore);
    final cur = _chosen == null ? null : cands[_chosen];
    final due = cur != null && cur.eta >= 0 && !cur.left ? _now.add(Duration(seconds: cur.eta)) : leg.dep;
    _checkDeparted(ride.board.lat, ride.board.lon, due?.subtract(Duration(seconds: w.left)));

    if (left != null) return _busLeft(_chosen!, left, w, cands[_chosen]);
    // Nothing to follow and no phone: only the planned time is left to go by.
    final dep = leg.dep;
    if (_chosen == null && !_planUsed && w.at && !w.known && dep != null && _now.difference(dep).inSeconds > 120) {
      return _ask('', dep.add(const Duration(seconds: 120)), dep);
    }
    if (_askKey == '' && (w.known || _chosen != null)) _askKey = null;
    return false;
  }

  bool _planUsed = false;

  /// A bike on the bus's road or along the metro moves just like them. So nobody is on board before they have been to the stop, or
  /// the bike is long due there.
  bool _couldBoard(double lat, double lon) {
    final h = start.hailStart, p = _pos(100);
    if (_leg > 0 || h == null || _met || p == null) return true;
    if (_dist(p, lat, lon) <= 200) return _met = true;
    return _bookedAt != null && _now.difference(_bookedAt!).inSeconds > h.secs * 1.5 + 300;
  }

  bool _met = false;

  LatLon get _lastStopAt => switch (start.legs.last) {
        final TripBusLeg l => (lat: l.options[_option].alight.lat, lon: l.options[_option].alight.lon),
        TripMetroLeg(:final leg) => (lat: leg.to.lat, lon: leg.to.lon),
      };

  /// Already where the bus was to take them, or on a later train: the app was closed, or they went another way.
  bool _skipAhead(TripInputs i) {
    final p = _pos(40), r = _busLeg.options[_option];
    if (p == null || !_newFix || _departed == null || distanceM(r.board.lat, r.board.lon, r.alight.lat, r.alight.lon) < 600) return false;
    final off = _path(r, i)?.track.project(p.lat, p.lon).off;
    int? to;
    if (_dist(p, r.alight.lat, r.alight.lon) <= 250) to = _leg + 1;
    if (to == null && _fast && off != null && off > 400) {
      for (var k = _leg + 1; k < start.legs.length; k++) {
        if (start.legs[k] is! TripMetroLeg) continue;
        final at = _rail(k).path.track.project(p.lat, p.lon);
        if (at.off <= 150 && at.at > 300) to = k;
      }
    }
    _skips = to == null ? 0 : _skips + 1;
    if (_skips < 3) return false;
    _skips = 0;
    _leg = to! - 1;
    return _finishLeg(_now, r.alight.lat, r.alight.lon);
  }

  int _skips = 0;

  /// Not told after a while: carry on as if they got on, and say it is a guess. Only for a phone that never says where it
  /// is: one that does would have been seen riding, so then the next bus is the safer way on.
  bool _ask(String key, DateTime at, DateTime left) {
    if (_askKey == null) {
      _askKey = key;
      _askAt = at;
    }
    final asked = _now.difference(_askAt!).inSeconds;
    if (_last != null) {
      if (asked < _giveUpAfter) return false;
      _planUsed = true;
      _miss(key, _busLeg.options[_option].routeNo, say: true);
      return true;
    }
    if (asked < _assumeAfter) return false;
    return _board(key.isEmpty ? null : key, _option, left, assumed: true);
  }

  /// The bus being followed has left the stop. Were they on it?
  bool _busLeft(String key, DateTime left, _Walk w, _Cand? c) {
    final no = _busLeg.options[_option].routeNo, since = _now.difference(left).inSeconds, p = _pos(60);
    if (_departed == null) {
      _miss(key, no, say: false);
      return true;
    }
    if (p != null && !_fast) {
      final d = w.metres ?? double.infinity, seen = p.at.difference(left).inSeconds;
      final b = c?.bus, away = b != null && freshness(b.ts, _now) == Freshness.live && _apart(p, b) > 150 + p.accuracy;
      final still = d <= 80 && ((seen >= 5 && away) || (seen >= 25 && _slow));
      if (still || (!w.at && d > 80 && _slow)) {
        _miss(key, no, say: c != null && c.left);
        return true;
      }
    }
    return since >= _askAfter && _ask(key, left.add(const Duration(seconds: _askAfter)), left);
  }

  // ---- On a bus ----

  _RideNow _ride(TripInputs i) {
    final r = _busLeg.options[_option];
    final bus = _vehicle == null ? null : newestBuses([for (final id in _ids(r)) i.buses[id] ?? const {}])[_vehicle];
    final busLive = bus != null && freshness(bus.ts, _now) == Freshness.live;
    final path = _path(r, i, bus?.routeId), info = i.routes[bus?.routeId];
    var passed = false;
    int? byBus, byPhone;
    if (busLive && info != null && path != null && bus.nextStopId != null) {
      final a = _index(info, r.board), b = _index(info, r.alight);
      final n = info.stops.indexWhere((s) => s.id == bus.nextStopId, math.max(0, a));
      if (n > b && b >= 0) {
        passed = true;
        byBus = path.last;
      } else if (n >= 0) {
        byBus = math.max(1, n - a);
      }
    }
    final p = _pos(45);
    double? along;
    if (p != null && path != null) {
      final at = path.track.project(p.lat, p.lon, near: _lastAlong);
      if (at.off <= 100 + p.accuracy / 2) {
        along = _lastAlong = at.at;
        byPhone = path.nextAt(at.at);
      }
    }
    // The feed runs behind, so a phone one stop further on is right: "get off next stop" can't wait for the bus to say so.
    final ahead = byPhone == null || byBus == null ? 0 : byPhone - byBus;
    final phoneWins = byPhone != null && (byBus == null || ahead >= 1 || ahead <= -2) && !passed, apart = ahead.abs() >= 2;
    final next = phoneWins ? byPhone : byBus;

    final e = _dropReading(r, _vehicle, i);
    final eLive = e != null && freshness(e.ts, _now) == Freshness.live;
    if (eLive && e.seconds < 0 && !e.ts.isBefore(_boardedAt!) && (_rideDue == null || _rideDue!.difference(_now).inSeconds < 300)) {
      passed = true;
    }
    int secs;
    var guess = false;
    if (eLive && e.seconds >= 0 && !(phoneWins && apart)) {
      secs = e.at(_now);
      _rideDue = _now.add(Duration(seconds: secs));
    } else if (passed) {
      secs = 0;
    } else if (along != null && path!.track.length > 0) {
      secs = (r.rideSecs * (1 - along / path.track.length)).round();
      _rideDue = _now.add(Duration(seconds: secs));
    } else {
      guess = true;
      _rideDue ??= _boardedAt!.add(Duration(seconds: r.rideSecs));
      secs = math.max(0, _rideDue!.difference(_now).inSeconds);
    }
    int? left;
    if (next != null) {
      left = path!.last - next + 1;
      // One stop back is noise; more is a correction.
      if (_rideLeft != null && left == _rideLeft! + 1) left = _rideLeft;
      _rideLeft = left;
    }
    final gone = _now.difference(_boardedAt!).inSeconds;
    return _RideNow(
      left: left,
      next: left == null ? null : path!.names[path.last - left + 1],
      secs: secs,
      done: along != null && path!.track.length > 0
          ? along / path.track.length
          : (left != null ? 1 - left / path!.last : (gone + secs > 0 ? gone / (gone + secs) : 0)),
      live: next != null || eLive,
      byPhone: phoneWins,
      guess: guess,
      passed: passed,
      bus: busLive ? bus : null,
    );
  }

  bool _onBus(TripInputs i) {
    final leg = _busLeg, cands = _cands(leg, i);
    _notice(cands);
    final on = _ridingWith(cands), now = _ride(i), r = leg.options[_option], p = _pos(45);
    final apart = p == null || now.bus == null ? null : _apart(p, now.bus!);
    if (on != null &&
        on.key != _vehicle &&
        _hits[on.key]!.$1 >= 3 &&
        (_vehicle == null || !_hits.containsKey(_vehicle)) &&
        (apart == null || apart > 200)) {
      return _board(on.key, on.option, _boardedAt!);
    }
    if (on != null && on.key == _vehicle) _assumed = false;
    if (_answer == false) {
      _answer = null;
      return _backToStop(say: true);
    }
    if (now.passed) {
      _passedSince ??= _now;
    } else {
      _passedSince = null;
    }
    final passedFor = _passedSince == null ? -1 : _now.difference(_passedSince!).inSeconds;
    bool off([DateTime? at]) => _finishLeg(at ?? _now, r.alight.lat, r.alight.lon);

    if (p == null) {
      if (passedFor >= 30) return off();
      return !now.live && _now.difference(_rideDue!).inSeconds > 60 && off(_rideDue);
    }
    final toEnd = _dist(p, r.alight.lat, r.alight.lon), toBoard = _dist(p, r.board.lat, r.board.lon);
    if (toEnd <= 100) _nearEnd = true;
    final alone = apart == null || apart > 150;
    final onNext = _fast && toEnd > 120 && (_nearEnd || now.passed) && _withNextBus(i, p, apart);
    if (!onNext) {
      _changeHits = 0;
    } else if (_newFix && ++_changeHits >= 2) {
      return off();
    }
    final shape = i.routes[now.bus?.routeId ?? r.routeId]?.shape ?? const [];
    if (_ridingOff(p, toEnd, passed: _nearEnd || now.passed, away: apart != null ? apart > 200 : _offRoad(p, shape) > 150, together: !alone)) {
      off();
      return _onHail = true;
    }
    _over = _surelyOver(!onNext && toEnd > _overshot && (_nearEnd || now.passed) && (_fast || (_over && !alone)));

    // Left behind at the stop, or got off somewhere.
    if (apart != null && apart > 350 && !_fast) {
      _apartSince ??= _now;
    } else if (apart != null || _fast) {
      _apartSince = null;
    }
    final apartFor = _apartSince == null ? -1 : _now.difference(_apartSince!).inSeconds;
    final guessWrong = _assumed && _slow && _now.difference(_boardedAt!).inSeconds > 60 && p.at.isAfter(_boardedAt!) && alone;
    if (toBoard <= 120 && toEnd > 200 && (apartFor >= 20 || guessWrong)) return _backToStop(say: true);
    if (apartFor >= 45 && _slow) return toEnd <= 1200 || now.passed ? off() : _backToStop(say: false);

    if (toEnd <= 130 && _slow) {
      _nearSince ??= _now;
      final nearFor = _now.difference(_nearSince!).inSeconds;
      if (now.passed && (alone || passedFor >= 15)) return off();
      if (alone && nearFor >= 25) return off();
      // Off the road and on foot.
      final side = _path(r, i)?.track.project(p.lat, p.lon).off ?? 0;
      if (_nearEnd && nearFor >= 10 && side > 30 + p.accuracy) return off();
    } else {
      _nearSince = null;
    }
    if (_nearEnd && _slow && toEnd > 130 && alone) return off();
    // Closed for a while, and the ride must be over.
    final gone = _path(r, i)?.track.project(p.lat, p.lon).off ?? double.infinity;
    if (now.bus == null && gone > 400 && _now.difference(_rideDue!).inSeconds > 120) return off();
    return passedFor >= 30 && _slow && alone && off();
  }

  int _changeHits = 0, _offHits = 0;

  /// Got off and already on the bike they booked, rather than carried past the stop: [away] from the bus or its road, or
  /// not seen [together] with the bus and on the way to the end.
  bool _ridingOff(TripFix p, double toEnd, {required bool passed, required bool away, bool together = false}) {
    if (_leg != start.legs.length - 1 || start.hailEnd == null || !_newFix) return false;
    final to = start.to, at = _lastStopAt;
    final nearer = _nearEnd && !together && _dist(p, to.lat, to.lon) < distanceM(at.lat, at.lon, to.lat, to.lon) - 100;
    _offHits = _fast && passed && (away || nearer) && toEnd > 150 ? _offHits + 1 : 0;
    return _offHits >= 2;
  }

  /// The booked bike may ride next to the bus for a while before it is clear which one they are on.
  bool _surelyOver(bool over) {
    if (!over) _overSince = null;
    if (!over || start.hailEnd == null || _leg != start.legs.length - 1) return over;
    return _now.difference(_overSince ??= _now).inSeconds >= 45;
  }

  DateTime? _overSince;

  /// Metres off a road or track. Without one, 0: nothing says they left it.
  static double _offRoad(TripFix p, List<List<double>> shape) {
    var best = double.infinity;
    for (var k = 1; k < shape.length; k++) {
      final a = shape[k - 1], b = shape[k];
      best = math.min(best, offLineM(p.lat, p.lon, (lat: a[0], lon: a[1]), (lat: b[0], lon: b[1])));
    }
    return best.isFinite ? best : 0;
  }

  /// Straight off this bus and onto the next: moving with one of the next leg's buses, closer than [own] metres.
  bool _withNextBus(TripInputs i, TripFix p, double? own) {
    final next = _leg + 1 < start.legs.length ? start.legs[_leg + 1] : null;
    if (next is! TripBusLeg) return false;
    return _cands(next, i).values.any((c) {
      final b = c.bus;
      if (b == null || c.key == _vehicle || freshness(b.ts, _now) != Freshness.live) return false;
      final d = _apart(p, b);
      return d <= 100 + p.accuracy / 2 && (own == null || d + 40 < own);
    });
  }

  bool _backToStop({required bool say}) {
    final key = _vehicle ?? '', no = _busLeg.options[_option].routeNo;
    _stage = _Stage.toBus;
    _vehicle = null;
    _boardedAt = _rideDue = _apartSince = null;
    _assumed = _nearEnd = _over = false;
    _rideLeft = null;
    _placeId = null;
    _hits.clear();
    _miss(key, no, say: say);
    if (key.isEmpty) _planUsed = true;
    return true;
  }

  // ---- Metro ----

  _Rail _rail(int k) => _rails.putIfAbsent(k, () {
        final leg = (start.legs[k] as TripMetroLeg).leg, line = net?.lines.where((l) => l.name == leg.lineName).firstOrNull;
        ({String id, String name, double lat, double lon}) stop(MetroStation s) => (id: s.id, name: s.name, lat: s.lat, lon: s.lon);
        if (line != null) {
          final a = line.stations.indexWhere((s) => s.id == leg.from.id), b = line.stations.indexWhere((s) => s.id == leg.to.id);
          if (a >= 0 && b >= 0 && a != b) {
            final n = line.stations.length, dir = b > a ? 0 : 1, off = net!.offsets[line.key]![dir];
            int at(int j) => off[dir == 0 ? j : n - 1 - j];
            final idx = [for (var j = a; j != b + (dir == 0 ? 1 : -1); j += dir == 0 ? 1 : -1) j];
            return _Rail(RidePath(leg.shape, [for (final j in idx) stop(line.stations[j])]), [for (final j in idx) at(j) - at(a)]);
          }
        }
        return _Rail(RidePath(leg.shape, [stop(leg.from), stop(leg.to)]), [0, leg.arr.difference(leg.dep).inSeconds]);
      });

  bool _afterMetro(int k) => k > 0 && start.legs[k - 1] is TripMetroLeg;

  void _setTrain(int k, DateTime dep, {required bool say}) {
    final late = dep.difference(_baseDeps[k]!), gone = !_now.isBefore(_baseDeps[k]!), id = 'missTrain-$k';
    _deps[k] = dep;
    _arrs[k] = dep.add(Duration(seconds: _rail(k).total));
    if (late.inSeconds <= 30) return;
    _baseDeps[k] = dep;
    final mins = (late.inSeconds / 60).round();
    if (!say || mins < 1) return;
    if (_sent.contains(id)) {
      if (_showMissTrain) _trainExtra += mins;
      return;
    }
    _trainExtra = mins;
    _trainGone = gone;
    _trainUntil = _now.add(_showFor);
    _alert(id, "${gone ? 'Missed' : "You'll miss"} the ${(start.legs[k] as TripMetroLeg).leg.lineName} Line train", 'Next one is at ${istClock(dep)}, $mins min later.');
  }

  /// The first train that can be boarded from [ready] on, or a guess when there is no timetable for it.
  DateTime _trainFrom(int k, DateTime ready) {
    final leg = (start.legs[k] as TripMetroLeg).leg, t = net?.trip(leg.from.id, leg.to.id, ready.subtract(stationEntry));
    if (t != null && t.legs.length == 1) return t.legs.first.dep;
    var dep = _deps[k]!;
    while (dep.isBefore(ready)) {
      dep = dep.add(const Duration(minutes: 10));
    }
    return dep;
  }

  int get _tight => _pos(300) == null ? _tightTrainBlind : _tightTrain;

  /// Moves to a later train when this one can't be made, or an earlier one when it can.
  void _fitTrain(int k, DateTime reach, {required bool say, bool there = false}) {
    // Seen at the station, the minutes to get in are mostly behind them.
    final inside = there && !_afterMetro(k), tight = inside ? _tight - 30 : _tight, dep = _deps[k]!;
    final entry = inside ? Duration(seconds: _tight) : (_afterMetro(k) ? metroChange : stationEntry);
    final next = _trainFrom(k, reach.add(entry));
    if (reach.add(Duration(seconds: tight)).isAfter(dep)) {
      _setTrain(k, next, say: say);
    } else if (next.isBefore(dep) && !next.isBefore(reach.add(entry + Duration(minutes: inside ? 0 : 1)))) {
      _setTrain(k, next, say: false);
    }
  }

  bool _toMetro() {
    final leg = _metroLeg, from = leg.from, change = _afterMetro(_leg), p = _pos(40);
    if (_checkBackOnTrain()) return true;
    final could = _couldBoard(from.lat, from.lon);
    if (p != null && _newFix) {
      final path = _rail(_leg).path, at = path.track.project(p.lat, p.lon);
      final on = could && _fast && at.off <= 150 && at.at > 300 && at.at > _lastAlong && _dist(p, from.lat, from.lon) > 300;
      _pathHits = on ? _pathHits + 1 : 0;
      _lastAlong = at.at;
      if (_pathHits >= 3) {
        _pathHits = 0;
        _boardTrain();
        return _moved = true;
      }
      // Already at the other end.
      final done = !_fast && _dist(p, leg.to.lat, leg.to.lon) <= 300 && _dist(p, from.lat, from.lon) > 600;
      _skips = done ? _skips + 1 : 0;
      if (_skips >= 3) {
        _skips = 0;
        return _finishLeg(_now, leg.to.lat, leg.to.lon);
      }
    }
    final w = _walkTo(from.id, from.lat, from.lon, change ? 0 : start.legs[_leg].walkBefore, within: 100);
    // Maybe on the train already: a moment to see that, rather than say they missed it.
    final track = p == null ? null : _rail(_leg).path.track.project(p.lat, p.lon);
    final riding = could && track != null && track.off <= 150 && track.at > 300 && (_fast || _now.difference(_woke!).inSeconds < _feedGrace);
    if (!riding) _fitTrain(_leg, _atSince ?? _now.add(Duration(seconds: w.left)), say: _departed != null && _leg > 0, there: w.at && w.known);
    _checkDeparted(from.lat, from.lon, _deps[_leg]!.subtract(stationEntry + Duration(seconds: w.left)));
    final dep = _deps[_leg]!;
    if (!w.at || _now.isBefore(dep)) return false;
    if (p != null && _dist(p, from.lat, from.lon) <= _near) {
      return _now.difference(dep).inSeconds >= 90 && _nextTrain();
    }
    return _boardTrain();
  }

  bool _boardTrain() {
    _bookedAt = null;
    _stage = _Stage.metro;
    _boardedAt = _now;
    _delay = 0;
    _moved = false;
    _nearSince = _offSince = null;
    return true;
  }

  /// Still on the platform after the train left.
  bool _nextTrain() {
    _setTrain(_leg, _trainFrom(_leg, _now.add(const Duration(seconds: 20))), say: true);
    _stage = _Stage.toMetro;
    _placeId = _metroLeg.from.id;
    // They are past the gates, so the very next train is theirs.
    _atSince = _now.subtract(_afterMetro(_leg) ? metroChange : stationEntry);
    _at = true;
    return false;
  }

  /// Seconds into the ride: from the phone when it has a place on the track, else the timetable plus the last known delay.
  ({double at, bool live}) _onTrack() {
    final p = _pos(40), rail = _rail(_leg), dep = _deps[_leg]!;
    if (p != null) {
      final at = rail.path.track.project(p.lat, p.lon, near: _moved ? _lastAlong : null);
      if (at.off <= 150 + p.accuracy / 2) {
        _lastAlong = at.at;
        if (at.at > 300) _moved = true;
        final el = rail.elapsed(at.at);
        _delay = (p.at.difference(dep).inSeconds - el).round();
        return (at: math.min(rail.total.toDouble(), el + _now.difference(p.at).inSeconds), live: true);
      }
    }
    return (at: (_now.difference(dep).inSeconds - _delay).clamp(0, rail.total + 3600).toDouble(), live: false);
  }

  bool _onMetro() {
    final leg = _metroLeg, p = _pos(40), t = _onTrack(), total = _rail(_leg).total, dep = _deps[_leg]!;
    if (p != null) {
      if (!_moved && _dist(p, leg.from.lat, leg.from.lon) <= _near && _now.difference(dep).inSeconds >= 90) return _nextTrain();
      final d = _dist(p, leg.to.lat, leg.to.lon);
      if (d <= _near) {
        _nearEnd = true;
        _nearSince ??= _now;
        if (_slow && _now.difference(_nearSince!).inSeconds >= 40) return _finishLeg(_now, leg.to.lat, leg.to.lon);
      } else {
        _nearSince = null;
        if (_nearEnd && _slow) return _finishLeg(_now, leg.to.lat, leg.to.lon);
      }
      final line = net?.lines.where((l) => l.name == leg.lineName).firstOrNull?.shape ?? const [];
      if (_ridingOff(p, d, passed: _nearEnd, away: _offRoad(p, line) > 150)) {
        _finishLeg(_now, leg.to.lat, leg.to.lon);
        return _onHail = true;
      }
      _over = _surelyOver(_nearEnd && d > _overshot && _fast);
    }
    if (!t.live && !_over && t.at >= total + 20) {
      return _finishLeg(dep.add(Duration(seconds: _delay + total)), leg.to.lat, leg.to.lon);
    }
    return false;
  }

  // ---- The end ----

  bool _lastWalk() {
    // By road along the line looks just like the train.
    if (start.hailEnd == null && _checkBackOnTrain()) return true;
    if (start.hailEnd != null) _bookedAt ??= _since;
    final to = start.to, w = _walkTo('end', to.lat, to.lon, start.walkEnd, within: _atEnd);
    return w.at && _arrive(_atSince ?? _now);
  }

  /// Taken off the train by the timetable while it was late: the phone shows it still on the way.
  bool _checkBackOnTrain() {
    final k = _leg - 1, p = _pos(40);
    if (k < 0 || start.legs[k] is! TripMetroLeg || p == null || !_newFix || !_fast) return false;
    final track = _rail(k).path.track, at = track.project(p.lat, p.lon);
    if (at.off > 150 || at.at > track.length - 400 || at.at < 300) return false;
    _leg = k;
    _resetLeg(_deps[k]!);
    _boardTrain();
    return _moved = true;
  }

  // ---- What it all adds up to ----

  _Walk _busWalk() {
    final b = _busLeg.options[_option].board;
    return _walkTo(b.id, b.lat, b.lon, _busLeg.walkBefore);
  }

  /// When the destination is reached, and whether any of it is a guess. Moves later trains to fit.
  ({DateTime at, bool guess}) _estimate(TripInputs i) {
    var at = _now, guess = false, from = _leg + 1;
    switch (_stage) {
      case _Stage.arrived:
        return (at: _arrivedAt!, guess: false);
      case _Stage.lastWalk:
        final w = _walkTo('end', start.to.lat, start.to.lon, start.walkEnd, within: _atEnd);
        return (at: _now.add(Duration(seconds: w.left)), guess: !w.known);
      case _Stage.toMetro:
        at = _arrs[_leg]!;
      case _Stage.metro:
        at = _now.add(Duration(seconds: math.max(0, _rail(_leg).total - _onTrack().at).round()));
      case _Stage.bus:
        final r = _ride(i);
        at = _now.add(Duration(seconds: r.secs));
        guess = r.guess || _assumed;
      case _Stage.toBus:
        at = _now.add(Duration(seconds: _busWalk().left));
        from = _leg;
    }
    for (var k = from; k < start.legs.length; k++) {
      final reach = k == _leg ? at : at.add(Duration(seconds: start.legs[k].walkBefore));
      switch (start.legs[k]) {
        case final TripBusLeg leg:
          final cands = _cands(leg, i), mine = k == _leg ? cands[_chosen] : null;
          if (_askKey != null) guess = true;
          final c = mine != null && (mine.left || mine.eta >= 0)
              ? mine
              : _coming(cands).where((c) => !_now.add(Duration(seconds: c.eta)).isBefore(reach)).firstOrNull;
          if (c != null) {
            final (secs, live) = _dropSecs(c, i);
            at = _now.add(Duration(seconds: secs));
            if (!live || !c.live) guess = true;
          } else {
            guess = true;
            final dep = leg.dep, ride = Duration(seconds: leg.planned.rideSecs);
            at = dep != null && !dep.isBefore(reach.subtract(const Duration(minutes: 1))) ? leg.arr ?? dep.add(ride) : reach.add(unseenBusWait + ride);
          }
        case TripMetroLeg():
          _fitTrain(k, reach, say: !guess && (_stage == _Stage.bus || _stage == _Stage.metro));
          at = _arrs[k]!;
      }
    }
    if (start.remainingM == null) at = at.add(Duration(seconds: start.walkEnd));
    return (at: at, guess: guess);
  }

  /// More than [_offPath] from where this step should have them for 3 minutes, or carried on past the last stop.
  void _checkRoute(TripInputs i) {
    final p = _pos(45);
    if (p == null) {
      _over = false;
      return;
    }
    double? off;
    switch (_stage) {
      case _Stage.toBus || _Stage.toMetro || _Stage.lastWalk:
        final LatLon to = switch (_stage) {
          _Stage.toBus => (lat: _busLeg.options[_option].board.lat, lon: _busLeg.options[_option].board.lon),
          _Stage.toMetro => (lat: _metroLeg.from.lat, lon: _metroLeg.from.lon),
          _ => (lat: start.to.lat, lon: start.to.lon),
        };
        // A rider takes the roads they like.
        if (_hail != null) {
          _over = false;
          break;
        }
        final f = _from, e = _prevEnd;
        if (f != null && _departed != null) off = offLineM(p.lat, p.lon, f, to);
        // Streets go round: someone still getting closer is on their way.
        final left = _dist(p, to.lat, to.lon);
        if (_closestTo != to || left < _closest) {
          _closestTo = to;
          _closest = left;
          _closestAt = _now;
        }
        if (_now.difference(_closestAt!).inSeconds < 120) off = null;
        _over = e != null &&
            _fast &&
            _dist(p, e.lat, e.lon) > _overshot &&
            _now.difference(_since!).inMinutes < 5 &&
            _dist(p, to.lat, to.lon) > distanceM(e.lat, e.lon, to.lat, to.lon) + 300;
      case _Stage.bus:
        off = _path(_busLeg.options[_option], i)?.track.project(p.lat, p.lon).off;
      case _Stage.metro:
        off = _rail(_leg).path.track.project(p.lat, p.lon).off;
      case _Stage.arrived:
        break;
    }
    if (off == null || off <= _offPath) {
      _offSince = null;
    } else {
      _offSince ??= _now;
    }
  }

  LatLon? _closestTo;
  double _closest = 0;
  DateTime? _closestAt;

  bool get _lost => _offSince != null && _now.difference(_offSince!).inSeconds >= 180;

  TripNeeds _needs(LiveTrip t) {
    final etas = <({String stopId, String routeId})>{}, routes = <String>{};
    final here = _stage == _Stage.toBus || _stage == _Stage.bus;
    if (_stage != _Stage.arrived) {
      for (final l in start.legs.skip(_leg).whereType<TripBusLeg>().take(here ? 2 : 1)) {
        for (final r in l.options) {
          for (final id in _ids(r)) {
            routes.add(id);
            etas
              ..add((stopId: r.board.id, routeId: id))
              ..add((stopId: r.alight.id, routeId: id));
          }
        }
      }
    }
    final riding = _stage == _Stage.bus || _stage == _Stage.metro, left = t.stopsLeft;
    final far = left != null ? left > 2 : (t.due != null && t.due!.difference(_now).inMinutes >= 5);
    return TripNeeds(
        etas: etas,
        routes: routes,
        accuracy: riding && far && !_over && !_assumed && !_lost ? TripAccuracy.relaxed : TripAccuracy.precise);
  }

  void _alert(String id, String title, String body) {
    if (_hail != null && id.startsWith('leave-')) _bookedAt ??= _now;
    if (_sent.add(id)) _alerts.add(TripAlert(id, _say(title), _say(body)));
  }

  // ---- The words ----

  static String _mins(int secs, {bool guess = false}) => secs < 45 ? 'Now' : '${guess ? '~' : ''}${math.max(1, (secs / 60).round())} min';
  static String _compact(String big) => big.replaceAll(' min', 'm');
  static String _stops(int n) => n == 1 ? '1 stop' : '$n stops';
  static String _metres(double m) => m >= 950 ? '${(m / 1000).toStringAsFixed(1)} km' : '${math.max(10, (m / 10).round() * 10)} m';
  static String _walkText(int secs) => '${math.max(1, (secs / 60).round())} min walk';

  /// "400 m, 5 min walk".
  static String _wayText(_Walk w) => w.metres == null ? _walkText(w.left) : '${_metres(w.metres! * 1.3)}, ${_walkText(w.left)}';

  /// A name that fits beside a time: up to the first comma, then whole words.
  static String _brief(String name, [int max = 14]) {
    final words = name.split(',').first.trim().split(RegExp(r'\s+'));
    var out = words.first;
    for (final w in words.skip(1)) {
      if (out.length + 1 + w.length > max) break;
      out = '$out $w';
    }
    return out.length > max + 4 ? '${out.substring(0, max)}…' : out;
  }

  static String _tag(Ride r) => serviceTag(r.routeNo, r.tags);

  static String _endOf(TripLeg l) => switch (l) {
        TripBusLeg(:final planned) => planned.alight.name,
        TripMetroLeg(:final leg) => leg.to.name,
      };
  String get _lastStop => start.legs.isEmpty ? start.to.name : _endOf(start.legs.last);
  String get _prevStop => _leg == 0 ? _lastStop : _endOf(start.legs[_leg - 1]);

  LiveTrip _view(TripInputs i, DateTime arriveAt, bool guess) {
    // The line across the card, and where each leg's walk and ride are on it.
    final raw = <(TripPartKind, String, int)>[], walkAt = <int>[], rideAt = <int>[];
    for (final (k, l) in start.legs.indexed) {
      walkAt.add(raw.length);
      if (l.walkBefore >= 60) raw.add(k == 0 && start.hailStart != null ? (TripPartKind.hail, start.hailStart!.kind.name, l.walkBefore) : (TripPartKind.walk, '', l.walkBefore));
      rideAt.add(raw.length);
      switch (l) {
        case TripBusLeg():
          final r = l.options[k == _leg ? _option : 0];
          raw.add((TripPartKind.bus, _tag(r), r.rideSecs));
        case TripMetroLeg(:final leg):
          raw.add((TripPartKind.metro, leg.lineName, leg.arr.difference(leg.dep).inSeconds));
      }
    }
    walkAt.add(raw.length);
    if (start.remainingM == null && start.walkEnd >= 60) raw.add(start.hailEnd != null ? (TripPartKind.hail, start.hailEnd!.kind.name, start.walkEnd) : (TripPartKind.walk, '', start.walkEnd));
    rideAt.add(raw.length);
    final sum = raw.fold(0.0, (s, p) => s + math.max(60, p.$3));
    final parts = [for (final p in raw) TripPart(p.$1, tag: p.$2, weight: math.max(60, p.$3) / sum)];

    final arrival = '${_brief(start.remainingM == null ? start.to.name : _lastStop)} ${guess ? '~' : ''}${istClock(arriveAt)}';
    LiveTrip card(TripPhase phase,
        {required String title,
        String subtitle = '',
        String badge = '',
        String badgeTag = '',
        TripPartKind kind = TripPartKind.walk,
        String big = '',
        String caption = '',
        TripTone tone = TripTone.scheduled,
        String? compact,
        DateTime? due,
        required double position,
        bool vehicleLive = false,
        String foot = '',
        TripTone? footTone,
        String also = '',
        List<TripOption> options = const [],
        int? stopsLeft,
        int? walkLeft}) {
      final at = position.clamp(0.0, parts.length.toDouble());
      return LiveTrip(
        phase: phase,
        badge: badge,
        badgeTag: badgeTag,
        badgeKind: kind,
        title: _say(title),
        subtitle: _say(subtitle),
        big: big,
        bigCaption: _say(caption),
        tone: tone,
        compact: compact ?? _compact(big),
        due: due,
        parts: parts,
        position: at,
        vehicle: parts.isEmpty ? TripPartKind.walk : parts[math.min(at.floor(), parts.length - 1)].kind,
        vehicleLive: vehicleLive,
        foot: _say(foot),
        footTone: footTone,
        arrival: arrival,
        also: also,
        asks: phase == TripPhase.askOnBus,
        updatedAt: _now,
        legIndex: math.min(_leg, math.max(0, start.legs.length - 1)),
        options: options,
        stopsLeft: stopsLeft,
        walkLeftSecs: walkLeft,
        arriveAt: arriveAt,
        offer: _offer(),
      );
    }

    double walking() => walkAt[_leg] + (walkAt[_leg] == rideAt[_leg] ? 0 : _walkDone);

    LiveTrip over(String stop, double position) {
      _alert('over-$_leg', 'Get off now', 'You passed $stop.');
      return card(TripPhase.getOffNext,
          title: 'Get off now', subtitle: 'You passed $stop', big: 'Now', caption: 'get off', tone: TripTone.act, position: position, //
          vehicleLive: true, foot: 'Then walk back', footTone: TripTone.act);
    }

    LiveTrip lost(String to, double position, {int? walkLeft}) {
      _alert('off-$_leg', 'Off your route', 'Head for $to.');
      return card(TripPhase.offRoute,
          title: 'Off your route', subtitle: 'Head for $to', big: walkLeft == null ? '' : _mins(math.max(60, walkLeft)), //
          caption: walkLeft == null ? '' : 'walk', tone: TripTone.act, compact: 'Off route', position: position, vehicleLive: true, //
          foot: 'Live from your phone', footTone: TripTone.live, walkLeft: walkLeft);
    }

    switch (_stage) {
      case _Stage.arrived:
        final left = start.remainingM, name = _brief(start.to.name, 18), to = left == null ? '' : '${_metres(left.toDouble())} left to';
        _alert('arrived', left == null ? 'You have arrived' : 'End of this trip', left == null ? start.to.name : '$to ${start.to.name}.');
        return card(TripPhase.arrived,
            title: left == null ? "You're at $name" : 'End of this trip', subtitle: left == null ? 'Trip done' : '$to $name', //
            big: istClock(_arrivedAt!), caption: 'arrived', tone: TripTone.live, compact: 'Here', position: parts.length.toDouble());

      case _Stage.lastWalk:
        final w = _walkTo('end', start.to.lat, start.to.lon, start.walkEnd, within: _atEnd), at = walking();
        if (_over) return over(_lastStop, at);
        if (_lost) return lost(_brief(start.to.name, 18), at, walkLeft: w.left);
        final tone = w.known ? TripTone.live : TripTone.scheduled;
        return card(TripPhase.lastWalk,
            title: 'Walk to ${_brief(start.to.name, 22)}', subtitle: _hail != null && !_onHail && (w.metres ?? 1e9) > _hailNear ? '${_hail!.kmText}, about ₹${_hail!.fare}' : w.metres == null ? '' : '${_metres(w.metres! * 1.3)} to go', //
            big: _mins(w.left, guess: !w.known), caption: 'walk', tone: tone, due: _now.add(Duration(seconds: w.left)), position: at, //
            vehicleLive: w.known, foot: w.known ? 'Live from your phone' : 'No location, by the clock', footTone: tone, walkLeft: w.left);

      case _Stage.toMetro:
        return _viewToMetro(card, walking, over, lost);
      case _Stage.metro:
        return _viewMetro(card, rideAt[_leg], over, lost);
      case _Stage.bus:
        return _viewBus(i, card, rideAt[_leg], over, lost);
      case _Stage.toBus:
        return _viewToBus(i, card, walking, over, lost);
    }
  }

  bool _offline(TripInputs i) => _now.difference(i.feedAt ?? _woke!) > _feedOld;

  /// Too early to say that there is no live bus: the feed for this leg may not have answered yet.
  bool _checking(TripInputs i) =>
      i.feedAt == null || _now.difference(_since!.isAfter(_woke!) ? _since! : _woke!).inSeconds < _feedGrace;

  bool get _showMissTrain => _trainUntil?.isAfter(_now) ?? false;

  LiveTrip _viewMissTrain(_Card card, double position) {
    final (k, l) = start.legs.indexed.firstWhere((l) => l.$1 >= _leg && _sent.contains('missTrain-${l.$1}'), orElse: () => (_leg, start.legs[_leg]));
    final line = l is TripMetroLeg ? l.leg.lineName : '', dep = _deps[k];
    return card(TripPhase.missTrain,
        title: _trainGone ? 'Missed the train' : "You'll miss the train", subtitle: dep == null ? '' : 'Now taking the ${istClock(dep)}', badge: line, badgeTag: line, //
        kind: TripPartKind.metro, big: '+$_trainExtra', caption: 'extra min', tone: TripTone.act, due: dep, position: position, //
        foot: 'Trip updated', footTone: TripTone.act);
  }

  LiveTrip _viewMetro(_Card card, int part, LiveTrip Function(String, double) over, _Lost lost) {
    final leg = _metroLeg, rail = _rail(_leg), t = _onTrack(), secs = math.max(0, rail.total - t.at).round(), to = leg.to.name;
    final at = part + (rail.total > 0 ? (t.at / rail.total).clamp(0.0, .98) : 0.0);
    if (_over) return over(to, at);
    if (_lost) return lost(to, at);
    final (foot, tone) = _bookAhead(secs) ? (_bookText, TripTone.act) : t.live ? ('Live from your phone', TripTone.live) : ('On the timetable', TripTone.scheduled);
    // Only the timetable knows the stations in between.
    final n = net == null ? null : rail.at.length - rail.next(t.at);
    LiveTrip riding(TripPhase phase, String title, String subtitle, {bool act = false}) => card(phase,
        title: title, subtitle: subtitle, badge: leg.lineName, badgeTag: leg.lineName, kind: TripPartKind.metro, big: _mins(secs), //
        caption: secs < 45 ? 'almost there' : 'to your stop', tone: act ? TripTone.act : (t.live ? TripTone.live : TripTone.scheduled), compact: n == null || n <= 1 ? _compact(_mins(secs)) : _stops(n), //
        due: _now.add(Duration(seconds: secs)), position: at, vehicleLive: t.live, foot: foot, footTone: tone, stopsLeft: n);
    if (n == null ? secs <= 90 : n <= 1) {
      _alert('getOff-$_leg', 'Get off next stop', '$to is next.');
      return riding(TripPhase.getOffNext, 'Get off next stop', to, act: true);
    }
    if (n == null ? secs <= 210 : n == 2) {
      _alert('getReady-$_leg', 'Get ready to get off', n == null ? '$to is close.' : '$to is 2 stops away.');
      return riding(TripPhase.getReady, 'Get ready', n == null ? 'Get off at $to' : 'Get off at $to in 2 stops', act: true);
    }
    if (_showMissTrain) return _viewMissTrain(card, at);
    return riding(TripPhase.onMetro, n == null ? 'Get off at $to' : '${_stops(n)} to go', n == null ? 'Towards ${leg.towards}' : 'Get off at $to');
  }

  LiveTrip _viewBus(TripInputs i, _Card card, int part, LiveTrip Function(String, double) over, _Lost lost) {
    final r = _busLeg.options[_option], now = _ride(i), left = now.left, stop = r.alight.name, guess = now.guess || _assumed;
    final at = part + now.done.clamp(0.0, .98), offline = _offline(i) && !now.live;
    if (_over) return over(stop, at);
    final book = _bookAhead(now.secs);
    final foot = book
        ? _bookText
        : _assumed
        ? 'Guessing you got on'
        : now.next != null
            ? 'Next: ${now.next}${now.byPhone ? ', by phone' : ''}'
            : (now.live ? 'Live bus time' : 'Bus not reporting');
    final live = now.live && !_assumed, tone = live ? TripTone.live : TripTone.scheduled, big = _mins(now.secs, guess: guess);
    // The bus they are on, for the trip page.
    final options = [
      if (_vehicle case final key?)
        TripOption(
            routeNo: r.routeNo, serviceTag: _tag(r), vehicleKey: key, vehicleReg: now.bus == null || now.bus!.vNo.isEmpty ? null : now.bus!.vNo, //
            eta: _boardedAt!, catchable: true, chosen: true),
    ];
    LiveTrip riding(TripPhase phase, String title, String subtitle, {bool act = false}) => card(phase,
        title: title, subtitle: subtitle, badge: r.routeNo, badgeTag: _tag(r), kind: TripPartKind.bus, big: big, caption: now.secs < 45 ? 'almost there' : 'to your stop', //
        tone: act ? TripTone.act : tone, compact: left == null || left <= 1 ? _compact(big) : _stops(left), //
        due: _now.add(Duration(seconds: now.secs)), position: at, vehicleLive: live, foot: foot, footTone: book ? TripTone.act : tone, options: options, stopsLeft: left);
    if (!offline && (left != null ? left <= 1 : now.secs <= 60)) {
      _alert('getOff-$_leg', 'Get off next stop', '$stop is next.');
      return riding(TripPhase.getOffNext, 'Get off next stop', stop, act: true);
    }
    if (!offline && (left != null ? left == 2 : now.secs <= 180)) {
      _alert('getReady-$_leg', 'Get ready to get off', left != null ? '$stop is 2 stops away.' : '$stop is close.');
      return riding(TripPhase.getReady, 'Get ready', left != null ? 'Get off at $stop in 2 stops' : 'Get off at $stop', act: true);
    }
    if (_showMissTrain) return _viewMissTrain(card, at);
    if (_lost) return lost(stop, at);
    if (offline) {
      return card(TripPhase.offline,
          title: 'Get off at $stop', subtitle: now.secs < 45 ? 'You should be close' : 'In about ${_mins(now.secs)}', badge: r.routeNo, badgeTag: _tag(r), //
          kind: TripPartKind.bus, big: 'Not live', caption: 'no connection', due: _rideDue, position: at, //
          foot: 'Will catch up by itself', footTone: TripTone.scheduled, options: options);
    }
    return riding(TripPhase.onBus, left == null ? 'Get off at $stop' : '${_stops(left)} to go', left == null ? 'Can\'t count stops now' : 'Get off at $stop');
  }

  String get _bookText => 'Book your ${start.hailEnd!.kind == HailKind.auto ? 'auto' : 'bike'} now';

  LiveTrip _viewToMetro(_Card card, double Function() walking, LiveTrip Function(String, double) over, _Lost lost) {
    final leg = _metroLeg, change = _afterMetro(_leg), dep = _deps[_leg]!, secs = math.max(0, dep.difference(_now).inSeconds);
    final w = _walkTo(leg.from.id, leg.from.lat, leg.from.lon, change ? 0 : start.legs[_leg].walkBefore, within: 100);
    final at = walking(), line = '${leg.lineName} Line', station = leg.from.name, spare = secs - w.left - stationEntry.inSeconds;
    if (_over) return over(_prevStop, at);
    if (_lost) return lost(station, at, walkLeft: w.left);
    if (_showMissTrain) return _viewMissTrain(card, at);
    LiveTrip show(TripPhase phase, String title, String subtitle, {bool act = false, String? big, String caption = 'until train', String? foot, DateTime? due}) {
      final badge = phase == TripPhase.walkToStop ? '' : leg.lineName;
      return card(phase,
          title: title, subtitle: subtitle, badge: badge, badgeTag: badge, kind: badge.isEmpty ? TripPartKind.walk : TripPartKind.metro, //
          big: big ?? _mins(secs), caption: caption, tone: act ? TripTone.act : TripTone.scheduled, due: due ?? dep, position: at, //
          vehicleLive: w.known, foot: foot ?? '${istClock(dep)}, on the timetable', footTone: act ? TripTone.act : TripTone.scheduled, walkLeft: w.left);
    }

    if (change && _now.difference(_since!).inSeconds < 150 && secs > 60) return show(TripPhase.change, 'Change to the $line', 'Towards ${leg.towards}');
    // The stop can be right by the station: say where to go before what to take.
    if (w.at && _leg > 0 && !change && start.legs[_leg].walkBefore >= 60 && _now.difference(_since!).inSeconds < 45 && secs > 60) {
      return show(TripPhase.change, 'Walk to $station', 'Then the $line');
    }
    if (w.at) return show(TripPhase.waitTrain, 'Take the $line', 'Towards ${leg.towards}');
    final tight = w.left + _tight > secs ? 'You may miss it' : (spare < 0 ? 'Walk faster' : null);
    if (_leg > 0) return show(TripPhase.change, 'Walk to $station', '${_walkText(w.left)}, then $line', foot: tight, act: tight != null);
    if (_departed != null) {
      return show(TripPhase.walkToStop, 'Walk to $station', _wayText(w), foot: tight ?? (spare < 60 ? 'On time for the ${istClock(dep)}' : '${spare ~/ 60} min to spare for the ${istClock(dep)}'), act: tight != null);
    }
    if (spare <= 60 || (_leaveShown == 'train' && spare <= 120)) {
      _leaveShown = 'train';
      _alert('leave-$_leg', 'Leave now', '${_walkText(w.left)} to $station for the ${istClock(dep)} train.');
      return show(TripPhase.leaveNow, 'Leave now', '${_walkText(w.left)} to $station', act: true);
    }
    return show(TripPhase.leaveSoon, 'Leave soon', '${_walkText(w.left)} to $station',
        big: _mins(spare), caption: 'to leave', due: _now.add(Duration(seconds: spare)));
  }

  /// Each bus they were told to leave for has its own.
  String get _leaveId => _gone.isEmpty ? 'leave-$_leg' : 'leave-$_leg-${_gone.length}';

  LiveTrip _viewToBus(TripInputs i, _Card card, double Function() walking, LiveTrip Function(String, double) over, _Lost lost) {
    final leg = _busLeg, cands = _cands(leg, i), r = leg.options[_option], stop = r.board.name, no = r.routeNo;
    final w = _busWalk(), at = walking(), coming = _coming(cands);
    final c = _chosen == null ? null : cands[_chosen], live = c != null && c.live && !c.left;
    final eta = c != null && !c.left && c.eta >= 0 ? c.eta : null;
    final options = [
      for (final o in coming.take(6))
        TripOption(
            routeNo: o.ride.routeNo, serviceTag: _tag(o.ride), vehicleKey: o.key, vehicleReg: o.bus == null || o.bus!.vNo.isEmpty ? null : o.bus!.vNo, //
            eta: _now.add(Duration(seconds: o.eta)), stopsAway: o.away, catchable: o.eta >= _walkSecsTo(o), chosen: o.key == _chosen),
    ];
    final others = <String, int>{};
    for (final o in coming) {
      if (o.key != _chosen && o.eta >= _walkSecsTo(o)) others.putIfAbsent(o.ride.routeNo, () => o.eta);
    }
    final also = others.isEmpty ? '' : 'Also: ${others.entries.take(2).map((e) => '${e.key} ${_mins(e.value)}').join(', ')}';

    LiveTrip show(TripPhase phase, String title, String subtitle,
        {String? big, String? caption, bool act = false, bool isLive = true, String foot = '', TripTone? footTone, DateTime? due, bool walk = false, bool showAlso = true}) {
      return card(phase,
          title: title, subtitle: subtitle, badge: walk ? '' : no, badgeTag: walk ? '' : _tag(r), kind: walk ? TripPartKind.walk : TripPartKind.bus, //
          big: big ?? (eta == null ? '' : _mins(eta)), caption: caption ?? 'until bus', tone: act ? TripTone.act : (isLive ? TripTone.live : TripTone.scheduled), //
          due: due ?? (eta == null ? null : _now.add(Duration(seconds: eta))), position: at, vehicleLive: w.known, foot: foot, footTone: footTone, //
          also: showAlso ? also : '', options: options, walkLeft: w.left);
    }

    if (_askKey != null) {
      final left = _leftAt[_askKey];
      return show(TripPhase.askOnBus, 'Are you on the $no?', left == null ? 'It should have left by now' : 'It left at ${istClock(left)}',
          big: '', caption: '', act: true, showAlso: false);
    }
    if (_over) return over(_prevStop, at);
    if (_missedUntil?.isAfter(_now) ?? false) {
      _alert('missed-$_leg-${_gone.last}', _missedNo, live ? (eta! < 45 ? 'Next: $no, arriving now.' : 'Next: $no in ${_mins(eta)}.') : 'Looking for the next one.');
      return show(TripPhase.missedBus, _missedNo, live ? 'Next is the $no' : 'Looking for the next one',
          act: true, big: live ? null : '', caption: live ? null : '');
    }
    if (_lost) return lost(stop, at, walkLeft: w.left);
    if (_offline(i)) {
      return show(TripPhase.offline, w.at ? 'Wait for the $no' : 'Walk to $stop', w.at ? 'at $stop' : _walkText(w.left),
          big: 'Not live', caption: 'no connection', isLive: false, foot: 'Get off at ${r.alight.name}', footTone: TripTone.scheduled, showAlso: false);
    }

    final leaving = _leg == 0 && _departed == null;
    // It has just gone, and whether they are on it is not clear yet.
    if (c != null && c.left && _leftAt.containsKey(c.key)) {
      return show(w.at ? TripPhase.getOn : TripPhase.walkToStop, 'Get on the $no', 'It is leaving $stop',
          big: 'Now', caption: 'leaving', act: true, foot: 'Get off at ${r.alight.name}', footTone: TripTone.live, showAlso: false);
    }
    if (!live) {
      final due = eta != null ? _now.add(Duration(seconds: eta)) : leg.dep, secs = due?.difference(_now).inSeconds;
      final known = secs != null && secs > -60;
      if (coming.isEmpty && _checking(i)) {
        final spare = known ? secs - w.left : null, now = spare != null && spare <= (_leaveShown == 'plan' ? leaveSpare + 60 : leaveSpare);
        if (leaving && now) _leaveShown = 'plan';
        final phase = w.at ? TripPhase.waitBus : (leaving ? (now ? TripPhase.leaveNow : TripPhase.leaveSoon) : (_leg > 0 ? TripPhase.change : TripPhase.walkToStop));
        final count = phase == TripPhase.leaveSoon && spare != null ? spare - leaveSpare : secs;
        return show(phase, w.at ? 'Wait for the $no' : (leaving && known ? (phase == TripPhase.leaveNow ? 'Leave now' : 'Leave soon') : 'Walk to $stop'), w.at ? 'at $stop' : (leaving ? '${_walkText(w.left)} to $stop' : _wayText(w)),
            big: known ? _mins(count!, guess: true) : '', caption: !known ? '' : (count == secs ? 'timetable' : 'to leave'), isLive: false, foot: 'Checking live buses', footTone: TripTone.scheduled, //
            due: known ? _now.add(Duration(seconds: count!)) : null, walk: phase == TripPhase.walkToStop);
      }
      final leave = leaving && known && secs - w.left <= leaveSpare;
      if (leave) _alert(_leaveId, 'Leave now', '${_walkText(w.left)} to $stop. No live bus, planned time only.');
      return show(TripPhase.noLiveBus, w.at ? 'Wait for the $no' : (leave ? 'Leave now' : 'Walk to $stop'), coming.isEmpty ? 'No live bus right now' : 'The live one comes too soon',
          big: known ? (secs < 45 ? '~Now' : _mins(secs, guess: true)) : '?', caption: known ? 'timetable' : 'no time', isLive: false, act: leave, //
          foot: w.at ? 'Planned time, not live' : (leaving ? _walkText(w.left) : 'No live $no, ${_walkText(w.left)}'), footTone: TripTone.scheduled, due: known ? due : null, walk: !w.at && !leaving);
    }

    final away = c.away, near = away == null ? 'Live' : (away <= 0 ? 'Next stop is yours, live' : '${_stops(away)} away, live');
    if (w.at) {
      if (eta! < 45 || (_getOnShown == c.key && eta < 90)) {
        _getOnShown = c.key;
        _alert('getOn-$_leg-${c.key}', 'Get on the $no', 'It is arriving at $stop. Get off at ${r.alight.name}.');
        return show(TripPhase.getOn, 'Get on the $no', c.bus == null || c.bus!.vNo.isEmpty ? 'at $stop' : c.bus!.vNo,
            big: 'Now', caption: eta > 15 ? 'arriving' : 'at stop', act: true, foot: 'Get off at ${r.alight.name}', footTone: TripTone.live, showAlso: false);
      }
      return show(TripPhase.waitBus, 'Wait for the $no', 'at $stop', foot: near, footTone: TripTone.live);
    }
    final spare = eta! - w.left, mins = math.max(1, (spare / 60).round());
    final (foot, tone) = spare < 0
        ? ('$no live, you may miss it', TripTone.act)
        : spare < 30
            ? ('$no live, walk faster', TripTone.act)
            : (away == null ? '$no live' : (away <= 0 ? '$no live, stop is next' : '$no live, ${_stops(away)} away'), TripTone.live);
    if (leaving) {
      if (spare <= leaveSpare || (_leaveShown == c.key && spare <= leaveSpare + 60)) {
        _leaveShown = c.key;
        _alert(_leaveId, 'Leave now', '${_walkText(w.left)} to $stop for the $no.');
        return show(TripPhase.leaveNow, 'Leave now', '${_walkText(w.left)} to $stop',
            act: true, foot: spare < 0 ? 'You may miss it' : near, footTone: spare < 0 ? TripTone.act : TripTone.live);
      }
      return show(TripPhase.leaveSoon, 'Leave soon', '${_walkText(w.left)} to $stop',
          big: _mins(math.max(60, spare - leaveSpare)), caption: 'to leave', due: _now.add(Duration(seconds: spare - leaveSpare)), foot: near, footTone: TripTone.live);
    }
    return show(_leg > 0 ? TripPhase.change : TripPhase.walkToStop, 'Walk to $stop', spare < 30 ? _wayText(w) : '${_walkText(w.left)}, $mins min to spare',
        act: spare < 30, foot: w.known ? foot : '$no live, no location', footTone: w.known ? tone : TripTone.scheduled, walk: _leg == 0);
  }

  // ---- Closed and opened again ----

  static int? _ms(DateTime? t) => t?.millisecondsSinceEpoch;
  static DateTime? _time(Object? v) => v is int ? DateTime.fromMillisecondsSinceEpoch(v) : null;
  static LatLon? _latLon(Object? v) => v is List && v.length == 2 ? (lat: (v[0] as num).toDouble(), lon: (v[1] as num).toDouble()) : null;

  /// Progress so far as plain JSON, and back, for when the app is closed and opened mid-trip, or when the same trip gets
  /// more buses added at the end of a leg's options.
  Map<String, dynamic> save() => {
        'leg': _leg,
        'stage': _stage.name,
        'times': {
          for (final (k, t) in [
            ('began', _began),
            ('since', _since),
            ('departed', _departed),
            ('atSince', _atSince),
            ('arrived', _arrivedAt),
            ('ask', _askAt),
            ('missed', _missedUntil),
            ('boarded', _boardedAt),
            ('rideDue', _rideDue),
            ('train', _trainUntil),
            ('booked', _bookedAt),
          ])
            if (t != null) k: _ms(t),
        },
        'pace': _pace,
        'onHail': _onHail,
        if (_last case final f?) 'fix': [f.lat, f.lon, f.accuracy, f.speed, _ms(f.at)],
        if (_from case final f?) 'from': [f.lat, f.lon],
        if (_prevEnd case final f?) 'prevEnd': [f.lat, f.lon],
        'placeId': _placeId,
        'at': _at,
        if (_met) 'met': true,
        'walkTotal': _walkTotal,
        'chosen': _chosen,
        'vehicle': _vehicle,
        'pinned': _pinned,
        'assumed': _assumed,
        'planUsed': _planUsed,
        'option': _option,
        'gone': [..._gone],
        'seen': {for (final e in _seen.entries) e.key: _ms(e.value)},
        'leftAt': {for (final e in _leftAt.entries) e.key: _ms(e.value)},
        'askKey': _askKey,
        'missedNo': _missedNo,
        'rideLeft': _rideLeft,
        'nearEnd': _nearEnd,
        'over': _over,
        'along': _lastAlong,
        'deps': [for (final t in _deps) _ms(t)],
        'baseDeps': [for (final t in _baseDeps) _ms(t)],
        'delay': _delay,
        'moved': _moved,
        'trainExtra': _trainExtra,
        'trainGone': _trainGone,
        'sent': [..._sent],
      };

  void load(Map<String, dynamic> json) {
    final stage = _Stage.values.where((s) => s.name == json['stage']).firstOrNull, leg = json['leg'];
    // Not of this trip: start over.
    if (stage == null || leg is! int || leg < 0 || leg > start.legs.length) return;
    final l = leg < start.legs.length ? start.legs[leg] : null;
    final fits = switch (stage) {
      _Stage.toBus || _Stage.bus => l is TripBusLeg,
      _Stage.toMetro || _Stage.metro => l is TripMetroLeg,
      _ => true,
    };
    if (!fits) return;
    final t = json['times'] as Map? ?? const {};
    Map<String, DateTime> times(Object? m) => {for (final e in (m as Map? ?? const {}).entries) '${e.key}': _time(e.value)!};
    _leg = leg;
    _stage = stage;
    _began = _time(t['began']);
    _since = _time(t['since']);
    _departed = _time(t['departed']);
    _atSince = _time(t['atSince']);
    _arrivedAt = _time(t['arrived']);
    _askAt = _time(t['ask']);
    _missedUntil = _time(t['missed']);
    _boardedAt = _time(t['boarded']) ?? _since;
    _rideDue = _time(t['rideDue']);
    _trainUntil = _time(t['train']);
    _bookedAt = _time(t['booked']);
    _onHail = json['onHail'] == true;
    _pace = (json['pace'] as num?)?.toDouble() ?? walkPace;
    if (json['fix'] case final List f) {
      final fix = TripFix(
          lat: (f[0] as num).toDouble(), lon: (f[1] as num).toDouble(), accuracy: (f[2] as num).toDouble(), speed: (f[3] as num?)?.toDouble(), at: _time(f[4])!);
      _last = fix;
      _lastSeen = fix.at;
      _trail.add(fix);
    }
    _from = _latLon(json['from']);
    _prevEnd = _latLon(json['prevEnd']);
    _placeId = json['placeId'] as String?;
    _at = json['at'] == true;
    _met = json['met'] == true;
    _walkTotal = json['walkTotal'] as int? ?? 0;
    _chosen = json['chosen'] as String?;
    _vehicle = json['vehicle'] as String?;
    _pinned = json['pinned'] == true;
    _assumed = json['assumed'] == true;
    _planUsed = json['planUsed'] == true;
    _option = json['option'] as int? ?? 0;
    if (l is TripBusLeg && _option >= l.options.length) _option = 0;
    _gone.addAll([for (final k in json['gone'] as List? ?? const []) '$k']);
    _seen.addAll(times(json['seen']));
    _leftAt.addAll(times(json['leftAt']));
    _askKey = _askAt == null ? null : json['askKey'] as String?;
    _missedNo = json['missedNo'] as String? ?? '';
    _rideLeft = json['rideLeft'] as int?;
    _nearEnd = json['nearEnd'] == true;
    _over = json['over'] == true;
    _lastAlong = (json['along'] as num?)?.toDouble() ?? 0;
    for (final (name, list) in [('deps', _deps), ('baseDeps', _baseDeps)]) {
      for (final (k, v) in (json[name] as List? ?? const []).indexed) {
        if (k < list.length && v != null && start.legs[k] is TripMetroLeg) list[k] = _time(v);
      }
    }
    for (final (k, d) in _deps.indexed) {
      if (d != null) _arrs[k] = d.add(Duration(seconds: _rail(k).total));
    }
    _delay = json['delay'] as int? ?? 0;
    _moved = json['moved'] == true;
    _trainExtra = json['trainExtra'] as int? ?? 0;
    _trainGone = json['trainGone'] == true;
    _sent.addAll([for (final id in json['sent'] as List? ?? const []) '$id']);
  }
}
