import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import 'core/di.dart';
import 'core/geo.dart';
import 'core/ist.dart';
import 'data/datasources/location_device.dart';
import 'domain/entities/entities.dart';
import 'domain/entities/hail.dart';
import 'domain/entities/live_trip.dart';
import 'domain/entities/metro.dart';
import 'domain/entities/trip.dart';
import 'domain/repositories/journey_repository.dart';
import 'domain/repositories/live_repository.dart';
import 'domain/repositories/metro_repository.dart';
import 'domain/repositories/route_repository.dart';
import 'domain/usecases/usecases.dart';
import 'main.dart' show BmtcLiveApp;
import 'presentation/shell/nav.dart';

/// The real app on scripted buses and trains, driven over http://localhost:8899 from the Mac:
/// `flutter run -t lib/main_trip_qa.dart`. main.dart never imports this, so none of it reaches the shipped app.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final w = QaWorld();
  sl.allowReassignment = true;
  await initDi();
  sl
    ..registerSingleton<LiveRepository>(w)
    ..registerSingleton<RouteRepository>(_Routes(w))
    ..registerSingleton<JourneyRepository>(_Journeys(w))
    ..registerSingleton<MetroRepository>(_Metro(w))
    ..registerLazySingleton(Nav.new);
  await w.restoreClock();
  await sl<RestoreTrip>()();
  AppLifecycleListener(onResume: () => sl<RestoreTrip>()());
  sl<Nav>().go(AppTab.tracking);
  await w.serve();
  runApp(const BmtcLiveApp());
}

/// Tin Factory going due south: a stop every 450 m, the metro crossing at the sixth stop and running due east.
const _lat0 = 12.9968, _lon0 = 77.6695;
List<double> _m(double south, double east) =>
    [_lat0 - south / 111320, _lon0 + east / (111320 * math.cos(_lat0 * math.pi / 180))];

const _gap = 450.0, _speed = 11.0, _dwell = 8.0, _board = 4, _alight = 9;
const _names = ['KR Puram', 'Hoodi Gate', 'Mahadevapura', 'B Narayanapura', 'Tin Factory', 'Ramamurthy Nagar', 'Marathahalli Bridge',
  'Bellandur Gate', 'HSR Layout', 'Central Silk Board', 'Madiwala', 'Koramangala'];

/// Metres along the route after [secs] on it, with a wait at every stop.
double _along(double secs) {
  if (secs <= 0) return 0;
  const lap = _gap / _speed + _dwell;
  final n = (secs / lap).floor(), rest = secs - n * lap;
  return n * _gap + math.min(rest * _speed, _gap);
}

/// Seconds from leaving the first stop to reaching stop [i].
double _reach(int i) => i * (_gap / _speed + _dwell) - _dwell;

class QaBus {
  final String key, no, reg;
  /// When it leaves the first stop, in seconds after the trip was started.
  double leaves;
  bool silent = false;
  QaBus(this.key, this.no, this.reg, this.leaves);
}

class QaWorld implements LiveRepository {
  DateTime t0 = DateTime.now();
  bool offline = false;
  final buses = <QaBus>[];
  final log = <Map<String, Object?>>[];
  int trainGap = 240, trainAt = 0;
  late MetroNetwork net = _network();
  final _tick = StreamController<void>.broadcast();
  String? _lastPhase;
  TripFix? _lastFix;
  int _fixes = 0;

  static List<Stop> stops = [
    for (final (i, n) in _names.indexed) Stop(id: 's$i', name: n, lat: _m((i - _board) * _gap, 0)[0], lon: _m(0, 0)[1]),
  ];
  static final stations = [
    for (final (i, n) in ['Central Silk Board', 'Bommanahalli', 'Hongasandra', 'Electronic City'].indexed)
      MetroStation(id: 'm$i', name: n, lat: _m((_alight - _board) * _gap + 90, i * 900)[0], lon: _m(0, i * 900.0)[1], lines: const ['Yellow']),
  ];
  static Place home = Place(name: 'Home', lat: _m(-130, 60)[0], lon: _m(-130, 60)[1]);
  static Place work = Place(name: 'Work', lat: stations.last.lat, lon: _m(0, 2700 + 130)[1]);
  static const _metroOff = [0, 75, 150, 225];

  double get secs => DateTime.now().difference(t0).inMilliseconds / 1000;
  File get _clock => File('${Directory.systemTemp.path}/trip_qa.json');

  Future<void> restoreClock() async {
    try {
      final j = jsonDecode(await _clock.readAsString()) as Map<String, dynamic>;
      t0 = DateTime.fromMillisecondsSinceEpoch(j['t0'] as int);
      trainAt = j['trainAt'] as int;
      buses.addAll([for (final b in j['buses'] as List) QaBus('${b['key']}', '${b['no']}', '${b['reg']}', (b['leaves'] as num).toDouble())]);
      net = _network();
    } catch (_) {}
  }

  MetroNetwork _network() {
    final day = istMidnight(DateTime.now()), first = t0.add(Duration(seconds: trainAt)).difference(day).inSeconds;
    final runs = [for (var i = 0; i < 30; i++) (0, 3, first + i * trainGap)];
    return MetroNetwork(
      lines: [MetroLine(key: 'y', name: 'Yellow', shape: [for (final s in stations) [s.lat, s.lon]], stations: stations)],
      stations: stations,
      offsets: const {'y': [_metroOff, _metroOff]},
      runs: {'all': {'y': [runs, const []]}},
      services: List.filled(7, 'all'),
      holidays: const {},
    );
  }

  List<double> busAt(QaBus b) => _m(_along(secs - b.leaves) - _board * _gap, 0);

  Map<String, LiveBus> _busesOf(String no) => {
        for (final b in buses)
          if (b.no == no && !b.silent && secs > b.leaves && _along(secs - b.leaves) < (_names.length - 1) * _gap)
            b.key: LiveBus(key: b.key, routeId: no, vNo: b.reg, lat: busAt(b)[0], lon: busAt(b)[1], bearing: 180, halted: false,
                nextStopId: 's${[for (var i = 0; i < _names.length; i++) i].firstWhere((i) => _reach(i) + _dwell > secs - b.leaves, orElse: () => _names.length - 1)}',
                ts: DateTime.now()),
      };

  @override
  Stream<Map<String, LiveBus>> watchRoute(String routeId) => _feed(() => _busesOf(routeId));

  @override
  Stream<Map<String, EtaReading>> watchEtas(String stopId, String routeId) {
    final i = int.parse(stopId.substring(1));
    return _feed(() => {
          for (final b in buses)
            if (b.no == routeId && !b.silent && secs > b.leaves)
              b.key: EtaReading(() {
                final left = _reach(i) - (secs - b.leaves);
                return left < -_dwell ? -1 : math.max(0, left.round());
              }(), DateTime.now()),
        });
  }

  Stream<T> _feed<T>(T Function() read) => Stream.multi((c) {
        void send(_) {
          if (!offline) c.add(read());
        }
        send(null);
        final a = Timer.periodic(const Duration(seconds: 6), send), b = _tick.stream.listen(send);
        c.onCancel = () {
          a.cancel();
          b.cancel();
        };
      });

  Ride ride(String no) => Ride(routeId: no, routeNo: no, routeIds: [no], tags: no.startsWith('V') ? const ['ac'] : const [], board: stops[_board], alight: stops[_alight],
      walkStart: 140, walkEnd: 90, rideSecs: (_reach(_alight) - _reach(_board)).round());

  Future<void> start(Map<String, String> q) async {
    t0 = DateTime.now();
    offline = false;
    log.clear();
    _lastPhase = null;
    // b=key:route:seconds until it reaches the boarding stop
    buses
      ..clear()
      ..addAll([
        for (final b in (q['b'] ?? '').split(',').where((s) => s.isNotEmpty))
          if (b.split(':') case [final k, final no, final at]) QaBus(k, no, 'KA51AK$k', double.parse(at) - _reach(_board)),
      ]);
    trainAt = int.parse(q['train'] ?? '0');
    net = _network();
    await _clock.writeAsString(jsonEncode({
      't0': t0.millisecondsSinceEpoch, 'trainAt': trainAt,
      'buses': [for (final b in buses) {'key': b.key, 'no': b.no, 'reg': b.reg, 'leaves': b.leaves}],
    }));
    final plan = buses.firstOrNull, dep = plan == null ? 300 : (plan.leaves + _reach(_board)).round(), r = ride(plan?.no ?? '500-D');
    final arr = t0.add(Duration(seconds: dep + r.rideSecs));
    final metroOnly = q['only'] == 'metro', busOnly = q['only'] == 'bus';
    final trip = metroOnly ? net.trip('m0', 'm3', t0.add(const Duration(seconds: 60)))! : net.trip('m0', 'm3', arr.add(const Duration(seconds: 90)))!;
    // bike=1: the office is 2 km from the stop, so the last part is by bike.
    final far = q['bike'] == '1' ? 2000.0 : 110.0, hail = far > 110 ? HailPart.over(HailKind.bike, far, arr) : null, end = hail?.secs ?? 107;
    final silk = Place(name: 'Silk Board Office', lat: stops[_alight].lat, lon: _m(0, far)[1]);
    await sl<StartTrip>()(TripStart(
      from: metroOnly ? silk : home,
      to: busOnly ? silk : work,
      legs: [
        if (!metroOnly) TripBusLeg(options: [r], dep: t0.add(Duration(seconds: dep)), arr: arr, vehicleKey: plan?.key, walkBefore: 140),
        if (!busOnly) for (final l in trip.legs) TripMetroLeg(l, walkBefore: metroOnly ? 60 : 90),
      ],
      walkEnd: busOnly ? end : 126,
      hailEnd: busOnly ? hail : null,
      arriveAt: busOnly ? arr.add(Duration(seconds: end)) : trip.legs.last.arr.add(const Duration(seconds: 126)),
    ));
  }

  static Map<String, Object?> json(LiveTrip t) => {
        'phase': t.phase.name, 'badge': t.badge, 'title': t.title, 'subtitle': t.subtitle, 'big': t.big, 'caption': t.bigCaption, 'tone': t.tone.name,
        'compact': t.compact, 'foot': t.foot, 'footTone': t.footTone?.name, 'also': t.also, 'arrival': t.arrival, 'position': t.position,
        'stopsLeft': t.stopsLeft, 'walkLeft': t.walkLeftSecs, 'asks': t.asks, 'vehicleLive': t.vehicleLive,
        'options': [for (final o in t.options) '${o.routeNo} ${o.eta.difference(DateTime.now()).inSeconds}s${o.chosen ? ' chosen' : ''}${o.catchable ? '' : ' too soon'}'],
      };

  Future<void> serve() async {
    sl<LocationDevice>().fixes.listen((f) {
      _lastFix = f;
      _fixes++;
    });
    sl<WatchTrip>()().listen((t) {
      if (t?.phase.name == _lastPhase) return;
      _lastPhase = t?.phase.name;
      log.add({'t': secs.round(), if (t == null) 'phase': 'none' else ...json(t)});
    });
    HttpServer s;
    try {
      s = await HttpServer.bind(InternetAddress.loopbackIPv4, 8899);
    } on SocketException {
      // A second simulator, next to one that has the port.
      s = await HttpServer.bind(InternetAddress.loopbackIPv4, 8901);
    }
    s.listen((r) async {
      final q = r.uri.queryParameters;
      Object? out = 'ok';
      try {
        switch (r.uri.path) {
          case '/start':
            await start(q);
          case '/stop':
            await sl<StopTrip>()();
          case '/offline':
            offline = q['on'] == '1';
          case '/silent':
            buses.firstWhere((b) => b.key == q['b']).silent = q['on'] == '1';
          case '/answer':
            sl<AnswerOnBus>()(q['yes'] == '1');
          case '/choose':
            sl<ChooseTripBus>()(q['b']!);
          case '/log':
            out = log;
          case '/state':
            final t = sl<WatchTrip>().current;
            out = {
              'fix': _lastFix == null ? null : [_lastFix!.lat, _lastFix!.lon, _lastFix!.accuracy, _lastFix!.speed, DateTime.now().difference(_lastFix!.at).inSeconds, _fixes],
              't': secs.round(), 'trip': t == null ? null : json(t),
              'home': [home.lat, home.lon], 'work': [work.lat, work.lon],
              'stops': [for (final s in stops) [s.lat, s.lon]], 'stations': [for (final s in stations) [s.lat, s.lon]],
              'buses': {for (final b in buses) b.key: {'at': busAt(b), 'toBoard': (_reach(_board) + b.leaves - secs).round(), 'toAlight': (_reach(_alight) + b.leaves - secs).round()}},
              'trains': [for (final t in net.trainsAt(DateTime.now())) [t.lat, t.lon]],
              'legDeps': [for (final d in net.departures('m0', DateTime.now(), n: 3)) for (final at in d.times) at.difference(t0).inSeconds],
            };
          default:
            r.response.statusCode = 404;
        }
      } catch (e, st) {
        r.response.statusCode = 500;
        out = '$e\n$st';
      }
      r.response.headers.contentType = ContentType.json;
      r.response.write(jsonEncode(out));
      await r.response.close();
    });
  }
}

class _Routes implements RouteRepository {
  final QaWorld w;
  _Routes(this.w);
  @override
  Future<RouteInfo> route(String id) async => RouteInfo(id: id, name: id, from: _names.first, to: _names.last, tags: id.startsWith('V') ? const ['ac'] : const [],
      shape: [for (final s in QaWorld.stops) [s.lat, s.lon]], stops: QaWorld.stops);
  @override
  Future<List<RouteSummary>> search(String q) async => const [];
  @override
  Future<List<NearbyRoute>> nearby(double lat, double lon) async => const [];
  @override
  Future<List<String>> group(String routeNo, List<(String, String)> pairs) async => [routeNo];
}

class _Journeys implements JourneyRepository {
  final QaWorld w;
  _Journeys(this.w);
  @override
  Future<List<Ride>> directRides(Place from, Place to) async =>
      distanceM(from.lat, from.lon, QaWorld.stops[_board].lat, QaWorld.stops[_board].lon) > 300 ? const [] : [for (final no in {for (final b in w.buses) b.no}) w.ride(no)];
  @override
  Future<List<Place>> searchPlaces(String q) async => [QaWorld.work];
  @override
  Future<FoundTrips> trips(Place from, Place to, {DateTime? at}) async => const FoundTrips();
  @override
  Future<List<StationRide>> ridesToStations(Place from, List<MetroStation> stations) async => const [];
}

class _Metro implements MetroRepository {
  final QaWorld w;
  _Metro(this.w);
  @override
  Future<MetroNetwork> load() async => w.net;
}
