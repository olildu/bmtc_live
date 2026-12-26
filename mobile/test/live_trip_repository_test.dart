import 'dart:async';
import 'dart:convert';

import 'package:bmtc_live/data/datasources/location_device.dart';
import 'package:bmtc_live/data/datasources/notifications_local.dart';
import 'package:bmtc_live/data/repositories/live_trip_repository_impl.dart';
import 'package:bmtc_live/domain/entities/entities.dart';
import 'package:bmtc_live/domain/entities/live_trip.dart';
import 'package:bmtc_live/domain/entities/metro.dart';
import 'package:bmtc_live/domain/logic/trip_engine.dart';
import 'package:bmtc_live/domain/repositories/metro_repository.dart';
import 'package:bmtc_live/domain/repositories/trip_card_gateway.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes.dart';

class _Notes extends NotificationsLocal {
  final shown = <(int, String)>[];
  bool unanswered = false;
  @override
  Future<void> init() async {}
  @override
  Future<bool> requestPermission() => unanswered ? Completer<bool>().future : Future.value(true);
  @override
  Future<void> show(int id, String title, String body) async => shown.add((id, title));
}

class _Device extends LocationDevice {
  _Device._(this.opened, this.streams, {super.open, super.tune});
  factory _Device() {
    final opened = <LocationSettings>[], streams = <StreamController<Position>>[];
    return _Device._(opened, streams, open: (s) {
      opened.add(s);
      streams.add(StreamController());
      return streams.last.stream;
    }, tune: (s) async => opened.add(s));
  }
  final List<LocationSettings> opened;
  final List<StreamController<Position>> streams;
  bool allowed = true;
  int get listening => streams.where((s) => s.hasListener).length;
  @override
  Future<bool> ensurePermission() async => allowed;
  @override
  Future<bool> hasPermission() async => allowed;
}

class _Cards implements TripCardGateway {
  final log = <String>[];
  final taps = StreamController<TripCardAction>.broadcast();
  TripCardAction? pending;
  Completer<void>? slow;
  bool broken = false;
  int get updates => log.where((l) => l.startsWith('update')).length;
  @override
  Stream<TripCardAction> get actions => taps.stream;
  @override
  Future<String?> start(LiveTrip t) async {
    log.add('start ${t.title}');
    await slow?.future;
    if (broken) throw 'no cards';
    return 'card';
  }

  @override
  Future<void> update(String id, LiveTrip t) async {
    log.add('update ${t.title}');
    if (broken) throw 'no cards';
  }

  @override
  Future<void> end(String id, {LiveTrip? last}) async => log.add('end ${last?.title}');
  @override
  Future<void> endAll() async => log.add('endAll');
  @override
  Future<TripCardAction?> takeAction() async {
    final a = pending;
    pending = null;
    return a;
  }
}

class _Metro implements MetroRepository {
  final net = MetroNetwork(lines: const [], stations: const [], offsets: const {}, runs: const {}, services: const [], holidays: const {});
  @override
  Future<MetroNetwork> load() async => net;
}

/// What every engine of a test answers with.
class _Script {
  final engines = <_Engine>[];
  final inputs = <TripInputs>[];
  final told = <String>[];
  TripPhase phase = TripPhase.walkToStop;
  String title = 'walk';
  double position = 0;
  TripNeeds needs = const TripNeeds();
  List<TripAlert> alerts = const [];
  bool done = false, fails = false;
}

class _Engine implements TripEngine {
  final _Script s;
  @override
  final TripStart start;
  @override
  final MetroNetwork? net;
  int progress = 0;
  _Engine(this.s, this.start, this.net) {
    s.engines.add(this);
  }
  @override
  TripStep step(TripInputs i) {
    if (s.fails) throw StateError('broken');
    s.inputs.add(i);
    progress++;
    return TripStep(
        trip: LiveTrip(phase: s.phase, title: s.title, position: s.position, updatedAt: i.now),
        needs: s.needs, alerts: s.alerts, done: s.done);
  }

  @override
  void answerOnBus(bool yes) => s.told.add('$yes');
  @override
  void choose(String vehicleKey) => s.told.add(vehicleKey);
  @override
  Map<String, dynamic> save() => {'progress': progress};
  @override
  void load(Map<String, dynamic> json) => progress = json['progress'] as int;
}

Ride _ride(String no, {double lat = 12.97}) => Ride(
    routeId: 'r$no', routeNo: no, routeIds: ['r$no', 'x$no'], tags: const ['AC'], board: stop('a', lat: lat), alight: stop('b', lat: 13),
    walkStart: 60, walkEnd: 30, rideSecs: 600, fare: 25.5);

const _place = Place(name: 'Home', detail: 'Bengaluru', lat: 12.9, lon: 77.6);

TripStart _trip({bool metro = false}) => TripStart(from: _place, to: _place, walkEnd: 120, remainingM: 40,
    arriveAt: DateTime.fromMillisecondsSinceEpoch(5000), legs: [
      TripBusLeg(options: [_ride('1')], walkBefore: 60, vehicleKey: 'v', dep: DateTime.fromMillisecondsSinceEpoch(1000)),
      if (metro)
        TripMetroLeg(
            MetroLeg(lineName: 'Yellow', towards: 'Bommasandra', stops: 4, shape: const [[12.9, 77.6], [12.8, 77.7]],
                from: const MetroStation(id: 's', name: 'S', lat: 12.9, lon: 77.6, lines: ['Yellow', 'Green']),
                to: const MetroStation(id: 't', name: 'T', lat: 12.8, lon: 77.7, lines: ['Yellow']),
                dep: DateTime.fromMillisecondsSinceEpoch(2000), arr: DateTime.fromMillisecondsSinceEpoch(3000)),
            walkBefore: 90),
    ]);

List<String> _options(TripStart t) => [for (final r in (t.legs.first as TripBusLeg).options) r.routeNo];

void main() {
  late FakeLive live;
  late FakeRoutes routes;
  late FakeJourneys journeys;
  late _Notes notes;
  late _Device device;
  late _Cards cards;
  late _Metro metro;
  late _Script script;

  LiveTripRepositoryImpl make(WidgetTester t) => LiveTripRepositoryImpl(
      live: live, routes: routes, journeys: journeys, metro: metro, cards: cards, notifications: notes, location: device,
      engine: (start, net) => _Engine(script, start, net), now: t.binding.clock.now);

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    live = FakeLive();
    routes = FakeRoutes();
    journeys = FakeJourneys();
    notes = _Notes();
    device = _Device();
    cards = _Cards();
    metro = _Metro();
    script = _Script();
  });

  Future<Map<String, dynamic>?> saved() async {
    final raw = (await SharedPreferences.getInstance()).getString('bmtc.trip.v1');
    return raw == null ? null : jsonDecode(raw) as Map<String, dynamic>;
  }

  Future<void> seconds(WidgetTester t, int n) async {
    for (var i = 0; i < n; i++) {
      await t.pump(const Duration(seconds: 1));
    }
  }

  testWidgets('starts at once, then adds the other buses from the same stops', (t) async {
    journeys.direct = [_ride('1'), _ride('2'), _ride('2'), _ride('far', lat: 12.98), for (var i = 3; i < 10; i++) _ride('$i')];
    final r = make(t);
    final started = r.start(_trip(metro: true));
    expect(r.current?.title, 'walk');
    expect(_options(r.trip!), ['1']);
    await started;
    await t.pump();
    expect(_options(r.trip!), ['1', '2', '3', '4', '5', '6']);
    expect(script.engines.last.start, r.trip);
    expect(script.engines.last.net, metro.net);
    expect(script.engines.last.progress, greaterThan(script.engines.length - 1), reason: 'progress is carried over');
    await r.stop();
  });

  testWidgets('listens to exactly what the engine needs, and keeps what stays', (t) async {
    script.needs = const TripNeeds(etas: {(stopId: 'a', routeId: 'r1')}, routes: {'r1', 'r2'});
    routes.routes['r1'] = const RouteInfo(id: 'r1', name: '1', from: '', to: '', tags: [], shape: [], stops: []);
    final r = make(t);
    await r.start(_trip());
    expect(live.open.keys, unorderedEquals(['etas:a:r1', 'routes:r1', 'routes:r2']));
    live.eta('a', 'r1', 'v', 60, t.binding.clock.now());
    await seconds(t, 2);
    expect(script.inputs.last.etas.values.single.keys, ['v']);
    expect(script.inputs.last.feedAt, isNotNull);
    expect(script.inputs.last.routes.keys, ['r1'], reason: 'r2 could not be loaded');
    script.needs = const TripNeeds(routes: {'r2'});
    await seconds(t, 5);
    expect(live.open, {'routes:r2': 1});
    expect(script.inputs.last.etas.length + script.inputs.last.buses.length, lessThanOrEqualTo(1));
    await r.stop();
    expect(live.open, isEmpty);
  });

  testWidgets('steps at most once a second however fast readings come', (t) async {
    script.needs = const TripNeeds(routes: {'r1'});
    final r = make(t);
    await r.start(_trip());
    await seconds(t, 1);
    final before = script.inputs.length;
    for (var i = 0; i < 40; i++) {
      live.bus(liveBus('v', 'r1', t.binding.clock.now()));
      await t.pump(const Duration(milliseconds: 50));
    }
    expect(script.inputs.length - before, inInclusiveRange(1, 3));
    await r.stop();
  });

  testWidgets('the card changes at once for a phase, after a gap for words, rarely for the position', (t) async {
    final r = make(t);
    await r.start(_trip());
    script.phase = TripPhase.waitBus;
    r.choose('v');
    expect(cards.updates, 1, reason: 'phase');
    script.title = 'new words';
    r.choose('v');
    expect(cards.updates, 1, reason: 'too soon');
    await seconds(t, 10);
    expect(cards.updates, 2);
    script.position = .5;
    await seconds(t, 5);
    expect(cards.updates, 2, reason: 'only moved');
    await seconds(t, 15);
    expect(cards.updates, 3);
    await seconds(t, 30);
    expect(cards.updates, 3, reason: 'nothing new');
    await seconds(t, 10);
    expect(cards.updates, 4, reason: 'kept fresh');
    await r.stop();
  });

  testWidgets('each alert is sent once, with an id tracking does not use', (t) async {
    script.alerts = const [TripAlert('a', 'Leave now', ''), TripAlert('b', 'Get off', '')];
    final r = make(t);
    await r.start(_trip());
    await seconds(t, 12);
    expect([for (final n in notes.shown) n.$2], ['Leave now', 'Get off']);
    expect({for (final n in notes.shown) n.$1}.length, 2);
    expect([for (final n in notes.shown) n.$1 % 4], [3, 3]);
    await r.stop();
  });

  testWidgets('card buttons answer and end, also when tapped while the app was away', (t) async {
    final r = make(t);
    cards.pending = TripCardAction.end;
    await r.restore();
    cards.pending = TripCardAction.end;
    await r.start(_trip());
    expect(r.current, isNotNull, reason: 'a tap on an older card');
    cards.taps.add(TripCardAction.onBusYes);
    await t.pump();
    cards.pending = TripCardAction.onBusNo;
    await r.restore();
    expect(script.told, ['true', 'false']);
    cards.taps.add(TripCardAction.end);
    await t.pump();
    expect(r.current, isNull);
    expect(cards.log.last, 'end null');
    expect(await saved(), isNull);
    expect(device.listening, 0);
  });

  testWidgets('a trip is picked up where it was, legs and all', (t) async {
    journeys.direct = [_ride('2')];
    script.alerts = const [TripAlert('a', 'Leave now', '')];
    final r = make(t);
    await r.start(_trip(metro: true));
    script.phase = TripPhase.onBus;
    await seconds(t, 6);
    final before = (await saved())!;
    final progress = (before['engine'] as Map)['progress'] as int;

    script = _Script()..alerts = script.alerts;
    cards = _Cards();
    final again = make(t);
    await again.restore();
    expect(cards.log, ['endAll', 'start walk']);
    expect(script.engines.first.progress, greaterThan(progress));
    expect(script.engines.first.net, metro.net);
    await t.pump();
    expect((await saved())!['trip'], before['trip']);
    expect(_options(again.trip!), ['1', '2']);
    final leg = (again.trip!.legs.last as TripMetroLeg).leg;
    expect((leg.from.lines, leg.shape.last, leg.arr.millisecondsSinceEpoch).toString(), '([Yellow, Green], [12.8, 77.7], 3000)');
    await seconds(t, 6);
    expect(notes.shown.length, 1, reason: 'said before the app closed');
    await r.stop();
    await again.stop();
  });

  testWidgets('a trip of 4 hours ends and says why, until the next one', (t) async {
    final r = make(t);
    await r.start(_trip());
    expect(r.timedOut, isFalse);
    await t.pump(const Duration(hours: 4));
    await t.pump(const Duration(seconds: 6));
    expect((r.trip, r.timedOut), (null, true));
    await r.start(_trip());
    expect(r.timedOut, isFalse);
    await r.stop();
    expect(r.timedOut, isFalse);
  });

  testWidgets('an old, ended or unreadable trip is not picked up', (t) async {
    final r = make(t);
    await r.start(_trip());
    final now = t.binding.clock.now().millisecondsSinceEpoch;
    final trip = await saved();
    await r.stop();
    for (final (raw, tap) in [
      (jsonEncode({...trip!, 'startedAt': now - const Duration(hours: 5).inMilliseconds}), null),
      (jsonEncode(trip), TripCardAction.end),
      ('{"startedAt": $now}', null),
      ('nonsense', null),
    ]) {
      SharedPreferences.setMockInitialValues({'bmtc.trip.v1': raw});
      cards.pending = tap;
      final again = make(t);
      await again.restore();
      await t.pump();
      expect(again.trip, isNull);
      expect(again.timedOut, raw.contains('legs') && tap == null, reason: 'only a trip that ran too long says so');
      expect(await saved(), isNull);
    }
  });

  testWidgets('without permission the trip runs without positions, and gets them once allowed', (t) async {
    device.allowed = false;
    final r = make(t);
    await r.restore();
    await r.start(_trip());
    await seconds(t, 6);
    expect(r.current, isNotNull);
    expect(device.opened, isEmpty);
    device.allowed = true;
    await r.restore();
    await t.pump();
    expect(device.listening, 1);
    device.streams.last.add(Position(latitude: 1, longitude: 2, timestamp: t.binding.clock.now(), accuracy: 9, altitude: 0,
        altitudeAccuracy: 0, heading: 0, headingAccuracy: 0, speed: -1, speedAccuracy: 0));
    await seconds(t, 2);
    expect((script.inputs.last.fix!.lat, script.inputs.last.fix!.speed), (1, null));
    await r.stop();
    expect(device.listening, 0);
  });

  testWidgets('an open question about notifications does not hold up the location', (t) async {
    notes.unanswered = true;
    final r = make(t);
    await r.restore();
    await r.start(_trip());
    await seconds(t, 2);
    expect(device.listening, 1);
    await r.stop();
  });

  testWidgets('a phone that stands still keeps saying where it is, but not every second', (t) async {
    final got = <TripFix>[], start = DateTime(2026, 12, 24, 9);
    final sub = device.fixes.listen(got.add);
    await device.followTrip(TripAccuracy.precise);
    void at(int secs, {double lat = 13}) => device.streams.last.add(Position(latitude: lat, longitude: 77.6, timestamp: start.add(Duration(seconds: secs)),
        accuracy: 9, altitude: 0, altitudeAccuracy: 0, heading: 0, headingAccuracy: 0, speed: 0, speedAccuracy: 0));
    for (var i = 0; i <= 60; i++) {
      at(i);
    }
    await t.pump();
    expect(got.length, 7);
    at(61, lat: 13.0001);
    await t.pump();
    expect(got.length, 8, reason: '11 m on');
    sub.cancel().ignore();
    await device.stopTrip();
  });

  testWidgets('location is shared with tracking, one stream at a time', (t) async {
    await device.startBackground();
    expect(device.opened.single.accuracy, LocationAccuracy.reduced);
    final r = make(t);
    await r.start(_trip());
    await t.pump();
    expect((device.opened.last.accuracy, device.opened.last.distanceFilter), (LocationAccuracy.best, 0));
    script.needs = const TripNeeds(accuracy: TripAccuracy.relaxed);
    await seconds(t, 15);
    expect(device.opened.length, 2, reason: 'waits to be sure');
    await seconds(t, 15);
    expect((device.opened.last.accuracy, device.opened.last.distanceFilter), (LocationAccuracy.medium, 0));
    expect(device.streams.length, 1, reason: 'iOS suspends the app if the updates ever stop in the background');
    expect(device.listening, 1);
    await device.stopBackground();
    expect(device.listening, 1);
    await device.startBackground();
    await r.stop();
    expect(device.opened.last.accuracy, LocationAccuracy.reduced);
    expect(device.listening, 1);
    await device.stopBackground();
    expect(device.listening, 0);
  });

  testWidgets('a failing engine or card keeps the trip and its last state', (t) async {
    cards.broken = true;
    final r = make(t);
    await r.start(_trip());
    script.fails = true;
    await seconds(t, 12);
    expect(r.current?.title, 'walk');
    script
      ..fails = false
      ..title = 'back';
    await seconds(t, 5);
    expect(r.current?.title, 'back');
    await r.stop();
  });

  testWidgets('stopping while the card is starting leaves nothing behind', (t) async {
    cards.slow = Completer();
    journeys.direct = [_ride('2')];
    final r = make(t);
    final started = r.start(_trip());
    await r.stop();
    cards.slow!.complete();
    await started;
    await t.pump();
    expect(cards.log, ['start walk', 'end null']);
    expect(r.trip, isNull);
    expect(await saved(), isNull);
    expect(live.open, isEmpty);
    expect(device.listening, 0);
  });

  testWidgets('a finished trip leaves its last state on the card', (t) async {
    final r = make(t);
    final seen = <String?>[];
    final sub = r.watch().listen((l) => seen.add(l?.title));
    await r.start(_trip());
    script
      ..done = true
      ..title = 'arrived';
    await seconds(t, 6);
    expect(cards.log.last, 'end arrived');
    expect(seen.first, isNull);
    expect(seen.sublist(seen.length - 2), ['arrived', null]);
    expect(await saved(), isNull);
    sub.cancel().ignore();
  });

  testWidgets('a new trip replaces the one that is running', (t) async {
    final r = make(t);
    await r.start(_trip());
    await r.start(_trip(metro: true));
    expect(cards.log, ['start walk', 'end null', 'start walk']);
    expect(r.trip!.legs.length, 2);
    await seconds(t, 1);
    expect(device.listening, 1);
    await r.stop();
  });
}
