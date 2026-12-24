import 'dart:async';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../../core/failure.dart';
import '../../domain/entities/entities.dart';
import '../../domain/logic/live_logic.dart';
import '../../domain/repositories/live_activity_gateway.dart';
import '../../domain/repositories/live_repository.dart';
import '../../domain/repositories/route_repository.dart';
import '../../domain/repositories/tracking_repository.dart';
import '../datasources/location_device.dart';
import '../datasources/notifications_local.dart';
import 'tracking_logic.dart';

const _prefsKey = 'bmtc.tracked.v1';
const _firstSeenWithin = Duration(seconds: 45);
const _minPushGap = Duration(seconds: 10);
const _maxTrackFor = Duration(hours: 2);
const _keepDeparted = Duration(minutes: 5);
const _relockAfter = Duration(minutes: 2);

class TrackingRepositoryImpl implements TrackingRepository {
  final LiveRepository live;
  final RouteRepository routes;
  final LiveActivityGateway activities;
  final NotificationsLocal notifications;
  final LocationDevice location;
  final DateTime Function() now;

  final _sessions = <String, _Session>{};
  final _out = StreamController<List<TrackedBus>>.broadcast();
  bool _permsAsked = false;

  TrackingRepositoryImpl({
    required this.live,
    required this.routes,
    required this.activities,
    required this.notifications,
    required this.location,
    this.now = DateTime.now,
  });

  @override
  List<TrackedBus> get current => [for (final s in _sessions.values) s.bus];

  @override
  Stream<List<TrackedBus>> watchTracked() async* {
    yield current;
    yield* _out.stream;
  }

  void _emit() {
    if (!_out.isClosed) _out.add(current);
  }

  @override
  Future<TrackedBus> track(TrackRequest r) => _start(r, id: now().microsecondsSinceEpoch.toString());

  Future<TrackedBus> _start(TrackRequest r, {required String id, DateTime? startedAt}) async {
    if (!_permsAsked) {
      _permsAsked = true;
      await _quietly(notifications.requestPermission);
    }
    final bus = TrackedBus(
      id: id,
      routeNo: r.routeNo,
      headsign: r.headsign,
      routeIds: r.routeIds,
      boardStop: r.boardStop,
      vehicleKey: r.vehicleKey,
      serviceTag: r.serviceTag,
      alertMins: r.alertMins,
      state: BusState(status: BusStatus.approaching, updatedAt: now()),
    );
    final s = _Session(this, r, bus, startedAt ?? now());
    _sessions[id] = s;
    _emit();
    await location.startBackground();
    await s.begin();
    await _persist();
    return bus;
  }

  @override
  Future<void> untrack(String id) async {
    final s = _sessions.remove(id);
    if (s == null) return;
    await _quietly(() => s.stop(endActivity: true));
    _emit();
    await _persist();
    if (_sessions.isEmpty) await location.stopBackground();
  }

  @override
  Future<void> setAlert(String id, int mins) async {
    final s = _sessions[id];
    if (s == null) return;
    s.bus.alertMins = mins;
    s._alerted = false;
    _emit();
    await _persist();
  }

  @override
  Future<void> restore() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_prefsKey);
    await activities.endAll();
    if (raw == null) return;
    final List<dynamic> list;
    try {
      list = jsonDecode(raw) as List<dynamic>;
    } catch (_) {
      await prefs.remove(_prefsKey);
      return;
    }
    for (final e in list.whereType<Map<String, dynamic>>()) {
      final started = DateTime.fromMillisecondsSinceEpoch((e['startedAt'] as num?)?.toInt() ?? 0);
      if (now().difference(started) > _maxTrackFor) continue;
      try {
        await _start(_requestFromJson(e), id: '${e['id']}', startedAt: started);
      } catch (_) {}
    }
    await _persist();
  }

  Future<void> _persist() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefsKey, jsonEncode([
      for (final s in _sessions.values)
        if (s.bus.state.status != BusStatus.departed) _requestToJson(s),
    ]));
  }

  Future<void> _finished(_Session s) async {
    if (_sessions[s.bus.id] != s) return;
    _sessions.remove(s.bus.id);
    _emit();
    await _persist();
    if (_sessions.isEmpty) await location.stopBackground();
  }

  static Map<String, dynamic> _requestToJson(_Session s) => {
        'id': s.bus.id,
        'startedAt': s.startedAt.millisecondsSinceEpoch,
        'routeNo': s.req.routeNo,
        'headsign': s.req.headsign,
        'routeIds': s.req.routeIds,
        'stop': {'id': s.req.boardStop.id, 'name': s.req.boardStop.name, 'lat': s.req.boardStop.lat, 'lon': s.req.boardStop.lon},
        'vehicleKey': s.locked ?? s.req.vehicleKey,
        'serviceTag': s.req.serviceTag,
        'alertMins': s.bus.alertMins,
      };

  static TrackRequest _requestFromJson(Map<String, dynamic> e) {
    final st = e['stop'] as Map<String, dynamic>;
    return TrackRequest(
      routeNo: '${e['routeNo']}',
      headsign: '${e['headsign']}',
      routeIds: [for (final r in e['routeIds'] as List) '$r'],
      boardStop: Stop(id: '${st['id']}', name: '${st['name']}', lat: (st['lat'] as num).toDouble(), lon: (st['lon'] as num).toDouble()),
      vehicleKey: e['vehicleKey'] as String?,
      serviceTag: '${e['serviceTag']}',
      alertMins: (e['alertMins'] as num?)?.toInt() ?? 5,
    );
  }
}

Future<T?> _quietly<T>(Future<T?> Function() f) async {
  try {
    return await f();
  } catch (e) {
    Failure.from(e);
    return null;
  }
}

class _Session {
  final TrackingRepositoryImpl repo;
  final TrackRequest req;
  final TrackedBus bus;
  final DateTime startedAt;
  final _subs = <StreamSubscription<dynamic>>[];
  final _etasBy = <String, Map<String, EtaReading>>{};
  final _busesBy = <String, Map<String, LiveBus>>{};
  List<Stop> _stops = const [];
  String? locked;
  final DateTime _began;
  DateTime? _lastSeen;
  BusState? _pushed;
  DateTime _pushedAt = DateTime.fromMillisecondsSinceEpoch(0);
  Timer? _tick;
  bool _alerted = false, _arrivingAlerted = false, _done = false;

  _Session(this.repo, this.req, this.bus, this.startedAt)
      : locked = req.vehicleKey,
        _began = repo.now();

  Future<void> begin() async {
    if (_done) return;
    for (final id in req.routeIds) {
      _subs.add(repo.live.watchEtas(req.boardStop.id, id).listen((m) {
        _etasBy[id] = m;
        _evaluate();
      }, onError: (_) {}));
      _subs.add(repo.live.watchRoute(id).listen((m) {
        _busesBy[id] = m;
        _evaluate();
      }, onError: (_) {}));
    }
    _tick = Timer.periodic(const Duration(seconds: 5), (_) => _evaluate());
    _loadStops();
    final first = bus.state;
    // Refused when Live Activities are off. The bus is still tracked in the app.
    final activity = await _quietly(() => repo.activities.start(
          routeNo: req.routeNo,
          headsign: req.headsign,
          boardStopName: req.boardStop.name,
          serviceTag: req.serviceTag,
          state: first,
        ));
    bus.activityId = activity;
    if (_done) {
      // Untracked or departed while iOS was starting the activity.
      if (activity != null) await _quietly(() => repo.activities.end(activity, finalState: bus.state));
      return;
    }
    _pushed = first;
    _pushedAt = repo.now();
  }

  Future<void> _loadStops() async {
    for (final id in req.routeIds) {
      try {
        final r = await repo.routes.route(id);
        if (r.stops.any((s) => s.id == req.boardStop.id)) {
          _stops = r.stops;
          return;
        }
      } catch (_) {}
    }
  }

  void _evaluate() {
    if (_done) return;
    final now = repo.now();
    if (now.difference(startedAt) > _maxTrackFor) {
      repo.untrack(bus.id);
      return;
    }
    final buses = newestBuses(_busesBy.values);
    final all = liveCandidates(newestEtas(_etasBy), buses, now);
    final boardId = req.boardStop.id;
    var c = pickCandidate(all, locked, _stops, boardId);
    final lb = locked == null ? null : buses[locked];
    if (c == null && lb != null && freshness(lb.ts, now) == Freshness.live && (stopsAway(_stops, boardId, lb) ?? 0) < 0) {
      c = Candidate(locked!, lb.routeId, -1, lb);
    }
    if (c == null) {
      // Updates can be 20-30 s apart, so hold the last known state for a while before giving up on the bus.
      final waited = now.difference(_lastSeen ?? _began);
      if (waited < (_lastSeen == null ? _firstSeenWithin : _relockAfter)) {
        repo._emit();
        return;
      }
      if (locked != null) {
        locked = null;
        _lastSeen = null;
        _alerted = _arrivingAlerted = false;
        c = pickCandidate(all, null, _stops, boardId);
      }
    }
    if (c != null) _lastSeen = now;
    if (c != null && locked == null && c.eta >= 0) locked = c.key;

    final next = stateFor(c, _stops, boardId, now);
    bus.state = next;
    repo._emit();
    _maybeNotify(c);

    if (next.status == BusStatus.departed) {
      _depart();
      return;
    }
    final statusChanged = _pushed?.status != next.status;
    if (!worthPushing(_pushed, next)) return;
    // The first ETA goes out at once, so a new activity never sits there without a time.
    if (!statusChanged && _pushed?.eta != null && now.difference(_pushedAt) < _minPushGap) return;
    _pushed = next;
    _pushedAt = now;
    final id = bus.activityId;
    // Fails once the user has swiped the card away, which is fine.
    if (id != null) repo.activities.update(id, next).ignore();
  }

  void _maybeNotify(Candidate? c) {
    if (c == null || c.eta < 0) return;
    final title = '${req.routeNo} → ${req.headsign}';
    if (!_alerted && c.eta <= bus.alertMins * 60 && c.eta >= 60) {
      _alerted = true;
      final m = (c.eta / 60).round();
      repo.notifications.show(_nid(1), title, '$m min from ${req.boardStop.name}');
    }
    if (!_arrivingAlerted && c.eta < 60) {
      _alerted = true;
      _arrivingAlerted = true;
      repo.notifications.show(_nid(2), title, 'Arriving at ${req.boardStop.name} now');
    }
  }

  int _nid(int kind) => (bus.id.hashCode & 0x0fffffff) * 4 + kind;

  void _depart() {
    _done = true;
    _cancel();
    final id = bus.activityId;
    if (id != null) repo.activities.end(id, finalState: bus.state).ignore();
    Timer(_keepDeparted, () => repo._finished(this));
    repo._persist();
  }

  void _cancel() {
    _tick?.cancel();
    for (final s in _subs) {
      s.cancel();
    }
    _subs.clear();
  }

  Future<void> stop({required bool endActivity}) async {
    _done = true;
    _cancel();
    final id = bus.activityId;
    if (endActivity && id != null) await repo.activities.end(id);
  }
}
