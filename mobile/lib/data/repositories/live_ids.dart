import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../../core/failure.dart';
import '../../core/geo.dart';
import '../../domain/entities/entities.dart';
import '../../domain/logic/live_logic.dart';
import '../../domain/repositories/live_repository.dart';
import '../../domain/repositories/route_repository.dart';

const _maxOffM = 150.0, _perStopM = 2.0;
const _maxParallel = 4, _maxDetails = 6, _maxKept = 400;
const _keepFor = Duration(days: 14), _keepUnsureFor = Duration(days: 1), _retryAfter = Duration(seconds: 30);
const _store = 'live_ids_v1';
const _mark = 'tt~';

/// A ride of the timetable, which knows names and places but no Chalo IDs. [routeId] and the stop IDs stand in for
/// those until the ride is matched: they hold all that is needed to match it later.
class TimetableRide {
  final String route; final LatLon board; final LatLon alight;

  /// Only hints: they make matching quicker or stricter.
  final String headsign; final int? stops;
  const TimetableRide({required this.route, required this.board, required this.alight, this.headsign = '', this.stops});

  static String _at(LatLon p) => '${p.lat.toStringAsFixed(5)},${p.lon.toStringAsFixed(5)}';
  static String stopIdAt(LatLon p) => '$_mark${_at(p)}';

  String get routeId => '$_mark$route~${_at(board)}~${_at(alight)}';
  String get boardId => stopIdAt(board);
  String get alightId => stopIdAt(alight);

  static bool isStandIn(String id) => id.startsWith(_mark);

  static TimetableRide? parse(String routeId) {
    final p = routeId.split('~');
    if (p.length != 4 || !isStandIn(routeId)) return null;
    LatLon? at(String s) {
      final n = [for (final x in s.split(',')) double.tryParse(x)];
      return n.length == 2 && n[0] != null && n[1] != null ? (lat: n[0]!, lon: n[1]!) : null;
    }

    final a = at(p[2]), b = at(p[3]);
    return a == null || b == null ? null : TimetableRide(route: p[1], board: a, alight: b);
  }
}

/// [routeIds] has the ID whose stops were compared first, then the others of that number between the same stops.
class LiveMatch {
  final Stop board; final Stop alight; final List<String> routeIds; final List<String> tags;
  const LiveMatch({required this.board, required this.alight, required this.routeIds, this.tags = const []});
}

/// `V-500D KRP-CSB` and `V500-D` are the same number.
String _number(String name) => routeNo(name).replaceAll('-', '').toUpperCase();
String _plain(String s) => s.toUpperCase().replaceAll(RegExp('[^A-Z0-9]'), '');

/// Where a route passes [from] and later [to], both close by. On a route that comes by twice the shorter ride wins.
(Stop, Stop)? passes(List<Stop> route, LatLon from, LatLon to, {int? stops}) {
  double off(Stop s, LatLon p) => distanceM(p.lat, p.lon, s.lat, s.lon);
  final ends = [for (final (i, s) in route.indexed) if (off(s, to) <= _maxOffM) (i, off(s, to))];
  final most = stops == null ? route.length : stops * 2 + 8;
  (Stop, Stop)? best;
  var least = double.infinity;
  for (final (i, s) in route.indexed) {
    final a = off(s, from);
    if (!(a <= _maxOffM)) continue;
    for (final (j, b) in ends) {
      final cost = a + b + _perStopM * (j - i);
      if (j <= i || j - i > most || cost >= least) continue;
      least = cost;
      best = (s, route[j]);
    }
  }
  return best;
}

/// Finds the Chalo routes and stops behind rides of the timetable. Asked only for rides that are shown.
class LiveIds {
  final RouteRepository routes;
  final DateTime Function() now;
  LiveIds(this.routes, {this.now = DateTime.now});

  final _known = <String, _Known>{};
  final _pending = <String, Future<LiveMatch?>>{};
  final _failed = <String, DateTime>{};
  final _searches = <String, Future<List<RouteSummary>>>{};
  final _details = <String, Future<RouteInfo>>{};
  final _waiting = Queue<Completer<void>>();
  int _running = 0;
  bool _dirty = false, _writing = false;
  late final Future<void> _loaded = _load();

  /// Null when Chalo has no such route. Throws when that could not be found out.
  Future<LiveMatch?> find(TimetableRide r) => _pending[r.routeId] ??= _find(r).whenComplete(() {
        _pending.remove(r.routeId);
      });

  Future<LiveMatch?> _find(TimetableRide r) async {
    await _loaded;
    final key = r.routeId, seen = _known[key];
    if (seen != null && now().isBefore(seen.until)) return seen.match;
    final failed = _failed[key];
    if (failed != null && now().difference(failed) < _retryAfter) throw const Failure('Live buses could not be looked up');
    if (_running >= _maxParallel) {
      final turn = Completer<void>();
      _waiting.add(turn);
      await turn.future;
    } else {
      _running++;
    }
    try {
      final (match, sure) = await _ask(r);
      _failed.remove(key);
      _known[key] = _Known(match, now().add(sure ? _keepFor : _keepUnsureFor));
      unawaited(_save());
      return match;
    } catch (_) {
      _failed[key] = now();
      rethrow;
    } finally {
      _waiting.isEmpty ? _running-- : _waiting.removeFirst().complete();
    }
  }

  Future<(LiveMatch?, bool)> _ask(TimetableRide r) async {
    final no = routeNo(r.route), number = _number(r.route), name = _plain(r.route), to = _plain(r.headsign);
    final tried = <String>{};
    Object? error;
    LiveMatch? stale;
    for (final q in {no, no.replaceAll('-', ''), r.route.trim()}) {
      if (stale != null) break;
      final found = [for (final s in await _once(_searches, q, routes.search)) if (_number(s.name) == number) s];
      bool headed(String end) => to.isNotEmpty && end.isNotEmpty && (end.startsWith(to) || to.startsWith(end));
      int rank(RouteSummary s) => (_plain(s.name) == name ? 0 : 2) + (headed(_plain(s.to)) ? 0 : 1);
      for (var k = 0; k < 4; k++) {
        for (final s in found.where((s) => rank(s) == k)) {
          if (stale != null && _plain(s.name) != name) continue;
          if (tried.length >= _maxDetails || !tried.add(s.id)) continue;
          final RouteInfo info;
          try {
            info = await _once(_details, s.id, routes.route);
          } catch (e) {
            error = e;
            continue;
          }
          final at = passes(info.stops, r.board, r.alight, stops: r.stops);
          if (at == null) continue;
          List<String>? same;
          try {
            same = await routes.group(routeNo(s.name), [(at.$1.id, at.$2.id)]);
          } catch (_) {
            // Its own ID still works.
          }
          final match = LiveMatch(board: at.$1, alight: at.$2, routeIds: {s.id, ...?same}.toList(), tags: info.tags);
          if (same == null) return (stale ?? match, false);
          if (same.contains(s.id)) return (match, true);
          // Chalo no longer lists this one between its own stops: a twin with other stop IDs may have the buses.
          stale ??= match;
        }
      }
    }
    if (stale != null) return (stale, false);
    if (error != null) throw error;
    return (null, false);
  }

  static Future<T> _once<T>(Map<String, Future<T>> asked, String key, Future<T> Function(String) ask) async {
    final f = asked[key] ??= ask(key);
    try {
      return await f;
    } catch (_) {
      if (identical(asked[key], f)) asked.remove(key);
      rethrow;
    }
  }

  Future<void> _load() async {
    try {
      final raw = (await SharedPreferences.getInstance()).getString(_store);
      if (raw == null) return;
      for (final MapEntry(:key, :value) in (jsonDecode(raw) as Map<String, dynamic>).entries) {
        try {
          final k = _Known.fromJson(value as Map<String, dynamic>);
          if (now().isBefore(k.until)) _known[key] = k;
        } catch (_) {}
      }
    } catch (_) {
      // What can't be read is looked up again.
    }
  }

  Future<void> _save() async {
    _dirty = true;
    if (_writing) return;
    _writing = true;
    try {
      while (_dirty) {
        _dirty = false;
        if (_known.length > _maxKept) {
          final old = _known.entries.toList()..sort((a, b) => a.value.until.compareTo(b.value.until));
          for (final e in old.take(_known.length - _maxKept)) {
            _known.remove(e.key);
          }
        }
        await (await SharedPreferences.getInstance()).setString(_store, jsonEncode({for (final e in _known.entries) e.key: e.value.toJson()}));
      }
    } catch (_) {
    } finally {
      _writing = false;
    }
  }
}

/// What was found, or null for a route Chalo doesn't have, and until when to believe it.
class _Known {
  final LiveMatch? match; final DateTime until;
  const _Known(this.match, this.until);

  static Stop _stop(Object? j) {
    final [id as String, name as String, lat as num, lon as num] = j as List;
    return Stop(id: id, name: name, lat: lat.toDouble(), lon: lon.toDouble());
  }

  static List<Object> _list(Stop s) => [s.id, s.name, s.lat, s.lon];

  static _Known fromJson(Map<String, dynamic> j) {
    final until = DateTime.fromMillisecondsSinceEpoch(j['t'] as int);
    if (j['r'] == null) return _Known(null, until);
    final ids = (j['r'] as List).cast<String>().toList();
    if (ids.isEmpty) throw const FormatException();
    return _Known(LiveMatch(board: _stop(j['b']), alight: _stop(j['a']), routeIds: ids, tags: (j['g'] as List).cast<String>().toList()), until);
  }

  Map<String, Object?> toJson() => {
        't': until.millisecondsSinceEpoch,
        if (match case final m?) ...{'b': _list(m.board), 'a': _list(m.alight), 'r': m.routeIds, 'g': m.tags},
      };
}

/// Routes by their stand-in IDs too.
class MatchingRoutes implements RouteRepository {
  final RouteRepository inner; final LiveIds ids;
  const MatchingRoutes(this.inner, this.ids);

  @override
  Future<RouteInfo> route(String id) async {
    if (!TimetableRide.isStandIn(id)) return inner.route(id);
    final r = TimetableRide.parse(id), m = r == null ? null : await ids.find(r);
    if (m == null) throw const Failure('This bus is only in the timetable. It has no live route.');
    return inner.route(m.routeIds.first);
  }

  @override
  Future<List<RouteSummary>> search(String q) => inner.search(q);
  @override
  Future<List<NearbyRoute>> nearby(double lat, double lon) => inner.nearby(lat, lon);
  @override
  Future<List<String>> group(String routeNo, List<(String, String)> pairs) => inner.group(routeNo, pairs);
}

/// Live buses of rides that were shown before they were matched: they come once the match is there, and never if there
/// is none. Stand-in IDs are not sent to the live feed.
class MatchingLive implements LiveRepository {
  final LiveRepository inner; final LiveIds ids;
  const MatchingLive(this.inner, this.ids);

  @override
  Stream<Map<String, LiveBus>> watchRoute(String routeId) => TimetableRide.isStandIn(routeId)
      ? _late(routeId, (m, id) => inner.watchRoute(id), (all) => newestBuses(all.values))
      : inner.watchRoute(routeId);

  @override
  Stream<Map<String, EtaReading>> watchEtas(String stopId, String routeId) {
    if (!TimetableRide.isStandIn(routeId)) return TimetableRide.isStandIn(stopId) ? const Stream.empty() : inner.watchEtas(stopId, routeId);
    final r = TimetableRide.parse(routeId);
    return _late(
      routeId,
      (m, id) => inner.watchEtas(stopId == r?.boardId ? m.board.id : stopId == r?.alightId ? m.alight.id : stopId, id),
      (all) => newestEtas(all).map((k, v) => MapEntry(k, v.eta)),
    );
  }

  Stream<Map<String, T>> _late<T>(String routeId, Stream<Map<String, T>> Function(LiveMatch, String) watch,
      Map<String, T> Function(Map<String, Map<String, T>>) merge) {
    final ride = TimetableRide.parse(routeId);
    if (ride == null) return const Stream.empty();
    final subs = <StreamSubscription<Object?>>[], all = <String, Map<String, T>>{};
    Timer? retry;
    var over = false;
    late final StreamController<Map<String, T>> c;
    Future<void> start() async {
      final LiveMatch? m;
      try {
        m = await ids.find(ride);
      } catch (_) {
        if (!over) retry = Timer(_retryAfter, start);
        return;
      }
      if (over || m == null) return;
      for (final id in m.routeIds) {
        subs.add(watch(m, id).listen((v) {
          all[id] = v;
          c.add(merge(all));
        }, onError: (_) {}));
      }
    }

    c = StreamController(
      onListen: start,
      onCancel: () async {
        over = true;
        retry?.cancel();
        for (final s in subs) {
          await s.cancel();
        }
      },
    );
    return c.stream;
  }
}
