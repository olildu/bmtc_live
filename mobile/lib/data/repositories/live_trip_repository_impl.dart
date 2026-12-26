import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/geo.dart';
import '../../domain/entities/entities.dart';
import '../../domain/entities/hail.dart';
import '../../domain/entities/live_trip.dart';
import '../../domain/entities/metro.dart';
import '../../domain/logic/trip_engine.dart';
import '../../domain/repositories/journey_repository.dart';
import '../../domain/repositories/live_repository.dart';
import '../../domain/repositories/live_trip_repository.dart';
import '../../domain/repositories/metro_repository.dart';
import '../../domain/repositories/route_repository.dart';
import '../../domain/repositories/trip_card_gateway.dart';
import '../datasources/location_device.dart';
import '../datasources/notifications_local.dart';

const _prefsKey = 'bmtc.trip.v1';
const _maxTripFor = Duration(hours: 4);
const _stepEvery = Duration(seconds: 5);
const _minStepGap = Duration(seconds: 1);
const _minPushGap = Duration(seconds: 5);
const _minMoveGap = Duration(seconds: 15);
// iOS calls the card stale after 2 minutes.
const _maxPushGap = Duration(seconds: 45);
const _saveEvery = Duration(seconds: 30);
const _retryAfter = Duration(seconds: 30);
const _maxOptionTries = 5;
const _relaxAfter = Duration(seconds: 20);
const _sameStopM = 200.0;
const _maxExtraOptions = 5;

typedef TripEngineFactory = TripEngine Function(TripStart start, MetroNetwork? net);
typedef _EtaRef = ({String stopId, String routeId});

class LiveTripRepositoryImpl implements LiveTripRepository {
  final LiveRepository live;
  final RouteRepository routes;
  final JourneyRepository journeys;
  final MetroRepository metro;
  final TripCardGateway cards;
  final NotificationsLocal notifications;
  final LocationDevice location;
  final TripEngineFactory engine;
  final DateTime Function() now;

  final _out = StreamController<LiveTrip?>.broadcast();
  _Session? _session;
  Future<void>? _restoring;
  Future<void> _writes = Future.value();
  Future<void>? _asked;
  bool _timedOut = false;

  LiveTripRepositoryImpl({
    required this.live,
    required this.routes,
    required this.journeys,
    required this.metro,
    required this.cards,
    required this.notifications,
    required this.location,
    this.engine = _engine,
    this.now = DateTime.now,
  }) {
    cards.actions.listen(_act, onError: (_) {});
  }

  static TripEngine _engine(TripStart start, MetroNetwork? net) => TripEngine(start, net: net);

  @override
  LiveTrip? get current => _session?.last;
  @override
  TripStart? get trip => _session?.trip;
  @override
  bool get timedOut => _timedOut;

  @override
  Stream<LiveTrip?> watch() => Stream.multi((c) {
        c.add(current);
        final sub = _out.stream.listen(c.add);
        c.onCancel = sub.cancel;
      });

  @override
  Future<void> start(TripStart trip) => _begin(_Session(this, trip, now(), engine(trip, null)));

  Future<void> _begin(_Session s) async {
    final old = _session;
    _session = s;
    _timedOut = false;
    final ended = old?.close();
    // A tap nobody has taken yet was on an older card.
    unawaited(_quietly(cards.takeAction));
    s.begin();
    await ended;
    await s.cardStarted;
  }

  @override
  Future<void> stop() => _end(_session);

  Future<void> _end(_Session? s, {bool showLast = false}) async {
    if (s == null || _session != s) return;
    _session = null;
    _out.add(null);
    _write(null);
    final closed = s.close(showLast: showLast);
    await _quietly(location.stopTrip);
    await closed;
    await _writes;
  }

  @override
  void answerOnBus(bool yes) => _session?.tell((e) => e.answerOnBus(yes));
  @override
  void choose(String vehicleKey) => _session?.tell((e) => e.choose(vehicleKey));

  void _act(TripCardAction? a) {
    switch (a) {
      case TripCardAction.onBusYes:
        answerOnBus(true);
      case TripCardAction.onBusNo:
        answerOnBus(false);
      case TripCardAction.end:
        unawaited(stop());
      case null:
    }
  }

  /// Reads the saved trip the first time only. After that, as the app comes back to the front, it catches the running
  /// trip up: card buttons tapped, permission given and a card iOS refused while in the background.
  @override
  Future<void> restore() => _restoring == null ? _restoring = _restore() : _resume();

  Future<void> _resume() async {
    await _restoring;
    if (_session == null) return;
    _act(await _quietly(cards.takeAction));
    _session?.resume();
  }

  Future<void> _restore() async {
    try {
      final tapped = await _quietly(cards.takeAction);
      await _quietly(cards.endAll);
      final raw = (await SharedPreferences.getInstance()).getString(_prefsKey);
      if (raw == null || _session != null) return;
      final j = jsonDecode(raw) as Map<String, dynamic>;
      final startedAt = _time(j['startedAt'])!;
      if (tapped == TripCardAction.end) return _write(null);
      if (now().difference(startedAt) >= _maxTripFor) {
        _timedOut = true;
        return _write(null);
      }
      final trip = _tripFromJson(j['trip'] as Map<String, dynamic>);
      final net = _hasMetro(trip) ? await _quietly(() => metro.load().timeout(const Duration(seconds: 2))) : null;
      if (_session != null) return;
      final saved = j['engine'] as Map<String, dynamic>?;
      var e = engine(trip, net);
      if (saved != null) {
        try {
          e.load(saved);
        } catch (_) {
          e = engine(trip, net);
        }
      }
      final s = _Session(this, trip, startedAt, e, net: net, optionsFound: j['optionsFound'] == true)
        .._sent.addAll([for (final id in j['sent'] as List? ?? const []) '$id']);
      final begun = _begin(s);
      _act(tapped);
      await begun;
    } catch (_) {
      // What was saved can't be read.
      if (_session == null) _write(null);
    }
  }

  /// One write at a time, so that a late save can't bring back a trip that has ended.
  void _write(String? json) {
    _writes = _writes.then((_) async {
      try {
        final prefs = await SharedPreferences.getInstance();
        json == null ? await prefs.remove(_prefsKey) : await prefs.setString(_prefsKey, json);
      } catch (_) {}
    });
  }

  Future<void> _askOnce() => _asked ??= _quietly(notifications.requestPermission);
}

Future<T?> _quietly<T>(Future<T?> Function() f) async {
  try {
    return await f();
  } catch (_) {
    return null;
  }
}

bool _hasMetro(TripStart t) => t.legs.any((l) => l is TripMetroLeg);

class _Session {
  final LiveTripRepositoryImpl repo;
  final DateTime startedAt;
  TripStart trip;
  TripEngine engine;
  MetroNetwork? net;
  LiveTrip? last;

  /// The other buses have been looked up for every leg.
  bool optionsFound;
  int _optionTries = 0;

  final _etaSubs = <_EtaRef, StreamSubscription<void>>{};
  final _busSubs = <String, StreamSubscription<void>>{};
  final _etas = <_EtaRef, Map<String, EtaReading>>{};
  final _buses = <String, Map<String, LiveBus>>{};
  final _routes = <String, RouteInfo>{};

  /// When a route may be asked for again. Far away while it is being loaded.
  final _routeRetry = <String, DateTime?>{};
  StreamSubscription<TripFix>? _fixSub;
  TripFix? _fix;
  DateTime? _feedAt;
  TripAccuracy? _accuracy;
  DateTime? _relaxedSince;

  final _sent = <String>{};
  Map<String, dynamic>? _engineJson;
  DateTime? _savedAt, _steppedAt, _pushedAt;
  LiveTrip? _pushed;
  String? _cardId;
  Future<void>? cardStarted;
  bool _cardFailed = false, _closed = false;
  Timer? _tick, _soon, _retry;

  _Session(this.repo, this.trip, this.startedAt, this.engine, {this.net, this.optionsFound = false});

  void begin() {
    _fixSub = repo.location.fixes.listen((f) {
      _fix = f;
      _changed();
    }, onError: (_) {});
    _tick = Timer.periodic(_stepEvery, (_) => step());
    step();
    if (_closed) return;
    if (_accuracy == null) _follow(TripAccuracy.precise);
    save();
    if (net == null && _hasMetro(trip)) unawaited(_loadMetro());
    if (!optionsFound) unawaited(_findOptions());
  }

  Future<void> close({bool showLast = false}) async {
    _closed = true;
    _tick?.cancel();
    _soon?.cancel();
    _retry?.cancel();
    _fixSub?.cancel();
    for (final s in [..._etaSubs.values, ..._busSubs.values]) {
      s.cancel();
    }
    final id = _cardId;
    // Without an ID yet, _startCard ends the card once it is there.
    if (id != null) await _quietly(() => repo.cards.end(id, last: showLast ? last : null));
  }

  void resume() {
    if (_closed) return;
    _cardFailed = false;
    unawaited(_quietly(() => repo.location.followTrip(_accuracy ?? TripAccuracy.precise, restart: true)));
    step();
  }

  void tell(void Function(TripEngine e) f) {
    try {
      f(engine);
    } catch (_) {}
    step();
    if (!_closed) save();
  }

  /// Something new came in: step now, or as soon as a second has passed since the last one.
  void _changed() {
    if (_closed || _soon != null) return;
    final at = _steppedAt, wait = at == null ? Duration.zero : _minStepGap - repo.now().difference(at);
    if (wait <= Duration.zero) return step();
    _soon = Timer(wait, step);
  }

  void step() {
    if (_closed) return;
    _soon?.cancel();
    _soon = null;
    final now = _steppedAt = repo.now();
    if (now.difference(startedAt) >= _maxTripFor) {
      repo._timedOut = true;
      unawaited(repo._end(this));
      return;
    }
    final TripStep s;
    try {
      s = engine.step(TripInputs(now: now, fix: _fix, etas: Map.of(_etas), buses: Map.of(_buses), routes: Map.of(_routes), feedAt: _feedAt));
    } catch (e, st) {
      debugPrint('Trip step failed: $e\n$st');
      return;
    }
    final phaseChanged = last?.phase != s.trip.phase;
    last = s.trip;
    repo._out.add(s.trip);
    final alerted = _alert(s.alerts);
    if (s.done) {
      unawaited(repo._end(this, showLast: true));
      return;
    }
    _need(s.needs, now);
    _push(s.trip, now);
    if (phaseChanged || alerted || _savedAt == null || now.difference(_savedAt!) >= _saveEvery) save();
  }

  bool _alert(List<TripAlert> alerts) {
    var any = false;
    for (final a in alerts) {
      if (!_sent.add(a.id)) continue;
      any = true;
      // The first one can come while iOS is still asking whether notifications are allowed.
      unawaited(repo._askOnce().then((_) => _quietly(() => repo.notifications.show(_nid(a.id), a.title, a.body))));
    }
    return any;
  }

  /// 3 above a multiple of 4: tracked buses use 1 and 2, reminders 0.
  int _nid(String id) => ('${startedAt.millisecondsSinceEpoch} $id'.hashCode & 0x0fffffff) * 4 + 3;

  void _need(TripNeeds n, DateTime now) {
    // New ones first: the socket closes when nothing is left on it.
    for (final ref in n.etas) {
      _etaSubs[ref] ??= repo.live.watchEtas(ref.stopId, ref.routeId).listen((m) {
        _etas[ref] = m;
        _fed();
      }, onError: (_) {});
    }
    for (final id in n.routes) {
      _busSubs[id] ??= repo.live.watchRoute(id).listen((m) {
        _buses[id] = m;
        _fed();
      }, onError: (_) {});
      if (!_routes.containsKey(id)) unawaited(_loadRoute(id, now));
    }
    _drop(_etaSubs, _etas, n.etas);
    _drop(_busSubs, _buses, n.routes);

    // Closer at once, looser only once it has stayed so.
    if (n.accuracy == TripAccuracy.precise) {
      _relaxedSince = null;
      _follow(TripAccuracy.precise);
    } else if (now.difference(_relaxedSince ??= now) >= _relaxAfter) {
      _follow(TripAccuracy.relaxed);
    }
  }

  static void _drop<K>(Map<K, StreamSubscription<void>> subs, Map<K, Object> data, Set<K> wanted) {
    for (final k in subs.keys.where((k) => !wanted.contains(k)).toList()) {
      subs.remove(k)!.cancel();
      data.remove(k);
    }
  }

  void _fed() {
    _feedAt = repo.now();
    _changed();
  }

  void _follow(TripAccuracy a) {
    if (_accuracy == a) return;
    final first = _accuracy == null;
    _accuracy = a;
    unawaited(() async {
      // One permission question at a time, but a trip that may use the location doesn't wait for an answer about something else.
      if (first) {
        final asked = repo._askOnce();
        if (!await repo.location.hasPermission()) await asked;
      }
      if (!_closed) await _quietly(() => repo.location.followTrip(_accuracy!));
    }());
  }

  Future<void> _loadRoute(String id, DateTime now) async {
    if (_routeRetry.containsKey(id)) {
      final at = _routeRetry[id];
      if (at == null || now.isBefore(at)) return;
    }
    _routeRetry[id] = null;
    final r = await _quietly(() => repo.routes.route(id));
    if (r == null) {
      _routeRetry[id] = repo.now().add(_retryAfter);
      return;
    }
    _routes[id] = r;
    _changed();
  }

  Future<void> _loadMetro() async {
    final n = await _quietly(repo.metro.load);
    if (n == null || _closed) return;
    net = n;
    _rebuild(trip);
  }

  /// The other buses that do each leg.
  Future<void> _findOptions() async {
    _optionTries++;
    final buses = [for (final l in trip.legs) if (l is TripBusLeg) l];
    final found = await Future.wait([
      for (final l in buses)
        _quietly(() => repo.journeys.directRides(_place(l.planned.board), _place(l.planned.alight))),
    ]);
    if (_closed) return;
    optionsFound = !found.contains(null);
    var added = false;
    final legs = <TripLeg>[];
    var i = 0;
    for (final l in trip.legs) {
      final rides = l is TripBusLeg ? found[i++] : null;
      if (l is! TripBusLeg || rides == null) {
        legs.add(l);
        continue;
      }
      final options = [...l.options];
      for (final r in rides) {
        if (options.length > _maxExtraOptions) break;
        if (options.any((o) => o.routeNo == r.routeNo) || !_near(r.board, l.planned.board) || !_near(r.alight, l.planned.alight)) continue;
        options.add(r);
        added = true;
      }
      legs.add(TripBusLeg(options: options, dep: l.dep, arr: l.arr, vehicleKey: l.vehicleKey, walkBefore: l.walkBefore));
    }
    if (added) {
      _rebuild(TripStart(from: trip.from, to: trip.to, legs: legs, walkEnd: trip.walkEnd, arriveAt: trip.arriveAt, remainingM: trip.remainingM,
          hailStart: trip.hailStart, hailEnd: trip.hailEnd));
    }
    if (_closed) return;
    if (optionsFound) {
      save();
    } else if (_optionTries < _maxOptionTries) {
      _retry = Timer(_retryAfter, _findOptions);
    }
  }

  static Place _place(Stop s) => Place(name: s.name, lat: s.lat, lon: s.lon);
  static bool _near(Stop a, Stop b) => distanceM(a.lat, a.lon, b.lat, b.lon) <= _sameStopM;

  /// A new engine that knows more, carrying on from where the old one is.
  void _rebuild(TripStart t) {
    try {
      final e = repo.engine(t, net)..load(engine.save());
      engine = e;
      trip = t;
    } catch (_) {
      return;
    }
    step();
  }

  void _push(LiveTrip t, DateTime now) {
    final id = _cardId;
    if (id == null) {
      if (!_cardFailed) cardStarted ??= _startCard(t);
      return;
    }
    final before = _pushed!, gap = now.difference(_pushedAt!);
    final due = before.phase != t.phase
        || gap >= _maxPushGap
        || (gap >= _minPushGap && _words(before) != _words(t))
        || (gap >= _minMoveGap && before.position != t.position);
    if (!due) return;
    _pushed = t;
    _pushedAt = now;
    // Fails once the user has swiped the card away, which is fine.
    unawaited(_quietly(() => repo.cards.update(id, t)));
  }

  static Object _words(LiveTrip t) => (
        (t.badge, t.badgeTag, t.badgeKind, t.title, t.subtitle, t.big, t.bigCaption, t.tone, t.compact),
        (t.foot, t.footTone, t.arrival, t.also, t.asks, t.vehicle, t.vehicleLive),
      );

  Future<void> _startCard(LiveTrip t) async {
    final id = await _quietly(() => repo.cards.start(t));
    cardStarted = null;
    if (id == null) {
      _cardFailed = true;
      return;
    }
    if (_closed) {
      // Stopped while iOS was starting the card.
      await _quietly(() => repo.cards.end(id));
      return;
    }
    _cardId = id;
    _pushed = t;
    _pushedAt = repo.now();
    if (last != null) _push(last!, repo.now());
  }

  void save() {
    try {
      _engineJson = engine.save();
    } catch (_) {}
    _savedAt = repo.now();
    try {
      repo._write(jsonEncode({
        'startedAt': startedAt.millisecondsSinceEpoch,
        'trip': _tripToJson(trip),
        'engine': _engineJson,
        'optionsFound': optionsFound,
        'sent': [..._sent],
      }));
    } catch (_) {}
  }
}

typedef _Json = Map<String, dynamic>;

int? _ms(DateTime? t) => t?.millisecondsSinceEpoch;
DateTime? _time(Object? ms) => ms is num ? DateTime.fromMillisecondsSinceEpoch(ms.toInt()) : null;
double _double(Object? v) => (v as num).toDouble();
List<String> _strings(Object? v) => [for (final s in v as List) '$s'];

_Json _tripToJson(TripStart t) => {
      'from': _placeToJson(t.from),
      'to': _placeToJson(t.to),
      'legs': [for (final l in t.legs) _legToJson(l)],
      'walkEnd': t.walkEnd,
      'arriveAt': _ms(t.arriveAt),
      'remainingM': t.remainingM,
      'hailStart': t.hailStart?.toJson(),
      'hailEnd': t.hailEnd?.toJson(),
    };

TripStart _tripFromJson(_Json j) => TripStart(
      from: _placeFromJson(j['from'] as _Json),
      to: _placeFromJson(j['to'] as _Json),
      legs: [for (final l in j['legs'] as List) _legFromJson(l as _Json)],
      walkEnd: j['walkEnd'] as int,
      arriveAt: _time(j['arriveAt']),
      remainingM: j['remainingM'] as int?,
      hailStart: HailPart.fromJson(j['hailStart']),
      hailEnd: HailPart.fromJson(j['hailEnd']),
    );

_Json _legToJson(TripLeg l) => switch (l) {
      TripBusLeg() => {
          'walkBefore': l.walkBefore,
          'options': [for (final r in l.options) _rideToJson(r)],
          'dep': _ms(l.dep),
          'arr': _ms(l.arr),
          'vehicleKey': l.vehicleKey,
        },
      TripMetroLeg(:final leg) => {
          'walkBefore': l.walkBefore,
          'metro': {
            'lineName': leg.lineName,
            'towards': leg.towards,
            'from': _stationToJson(leg.from),
            'to': _stationToJson(leg.to),
            'dep': _ms(leg.dep),
            'arr': _ms(leg.arr),
            'stops': leg.stops,
            'shape': leg.shape,
          },
        },
    };

TripLeg _legFromJson(_Json j) {
  final walk = j['walkBefore'] as int;
  if (j['metro'] case final _Json m) {
    return TripMetroLeg(
      MetroLeg(
        lineName: m['lineName'] as String,
        towards: m['towards'] as String,
        from: _stationFromJson(m['from'] as _Json),
        to: _stationFromJson(m['to'] as _Json),
        dep: _time(m['dep'])!,
        arr: _time(m['arr'])!,
        stops: m['stops'] as int,
        shape: [for (final p in m['shape'] as List) [for (final v in p as List) _double(v)]],
      ),
      walkBefore: walk,
    );
  }
  return TripBusLeg(
    options: [for (final r in j['options'] as List) _rideFromJson(r as _Json)],
    dep: _time(j['dep']),
    arr: _time(j['arr']),
    vehicleKey: j['vehicleKey'] as String?,
    walkBefore: walk,
  );
}

_Json _placeToJson(Place p) => {'name': p.name, 'detail': p.detail, 'lat': p.lat, 'lon': p.lon};
Place _placeFromJson(_Json j) =>
    Place(name: j['name'] as String, detail: j['detail'] as String, lat: _double(j['lat']), lon: _double(j['lon']));

_Json _stopToJson(Stop s) => {'id': s.id, 'name': s.name, 'lat': s.lat, 'lon': s.lon};
Stop _stopFromJson(_Json j) => Stop(id: j['id'] as String, name: j['name'] as String, lat: _double(j['lat']), lon: _double(j['lon']));

_Json _stationToJson(MetroStation s) => {'id': s.id, 'name': s.name, 'lat': s.lat, 'lon': s.lon, 'lines': s.lines};
MetroStation _stationFromJson(_Json j) => MetroStation(
    id: j['id'] as String, name: j['name'] as String, lat: _double(j['lat']), lon: _double(j['lon']), lines: _strings(j['lines']));

_Json _rideToJson(Ride r) => {
      'routeId': r.routeId,
      'routeNo': r.routeNo,
      'routeIds': r.routeIds,
      'tags': r.tags,
      'board': _stopToJson(r.board),
      'alight': _stopToJson(r.alight),
      'walkStart': r.walkStart,
      'walkEnd': r.walkEnd,
      'rideSecs': r.rideSecs,
      'fare': r.fare,
      'fareAbout': r.fareAbout,
    };

Ride _rideFromJson(_Json j) => Ride(
      routeId: j['routeId'] as String,
      routeNo: j['routeNo'] as String,
      routeIds: _strings(j['routeIds']),
      tags: _strings(j['tags']),
      board: _stopFromJson(j['board'] as _Json),
      alight: _stopFromJson(j['alight'] as _Json),
      walkStart: j['walkStart'] as int,
      walkEnd: j['walkEnd'] as int,
      rideSecs: j['rideSecs'] as int,
      fare: j['fare'] as num?,
      fareAbout: j['fareAbout'] as bool? ?? false,
    );
