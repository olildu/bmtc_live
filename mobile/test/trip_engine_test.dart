import 'dart:convert';
import 'dart:math' as math;

import 'package:bmtc_live/core/geo.dart';
import 'package:bmtc_live/core/ist.dart';
import 'package:bmtc_live/core/walking.dart';
import 'package:bmtc_live/domain/entities/entities.dart';
import 'package:bmtc_live/domain/entities/hail.dart';
import 'package:bmtc_live/domain/entities/live_trip.dart';
import 'package:bmtc_live/domain/entities/metro.dart';
import 'package:bmtc_live/domain/logic/trip_engine.dart';
import 'package:flutter_test/flutter_test.dart';

/// A small town: a road going south with a stop every 450 m, and a metro line going east from near the tenth stop.
const _lat0 = 12.9968, _lon0 = 77.6695;
LatLon m(double south, double east) =>
    (lat: _lat0 - south / 111320, lon: _lon0 + east / (111320 * math.cos(_lat0 * math.pi / 180)));

const gap = 450.0, speed = 11.0, dwell = 8.0, board = 4, alight = 9;
const names = [
  'KR Puram', 'Hoodi Gate', 'Mahadevapura', 'B Narayanapura', 'Tin Factory', 'Ramamurthy Nagar', //
  'Marathahalli Bridge', 'Bellandur Gate', 'HSR Layout', 'Central Silk Board', 'Madiwala', 'Koramangala',
];
double reach(int i) => i * (gap / speed + dwell) - dwell;
double along(double secs) {
  if (secs <= 0) return 0;
  const lap = gap / speed + dwell;
  final n = (secs / lap).floor();
  return n * gap + math.min((secs - n * lap) * speed, gap);
}

final stops = [for (final (i, n) in names.indexed) Stop(id: 's$i', name: n, lat: m((i - board) * gap, 0).lat, lon: _lon0)];
Stop stopAt(String id, double south, double east) => Stop(id: id, name: id, lat: m(south, east).lat, lon: m(south, east).lon);

const metroSouth = (alight - board) * gap + 90;
MetroStation station(int i, String name, double south, double east, List<String> lines) =>
    MetroStation(id: 'm$i', name: name, lat: m(south, east).lat, lon: m(south, east).lon, lines: lines);
final yellow = [
  for (final (i, n) in ['Central Silk Board', 'Bommanahalli', 'Hongasandra', 'Electronic City'].indexed)
    station(i, n, metroSouth, i * 900.0, i == 3 ? const ['Yellow', 'Green'] : const ['Yellow']),
];
final green = [
  yellow[3],
  station(4, 'Jayanagar', metroSouth + 900, 2700, const ['Green']),
  station(5, 'Banashankari', metroSouth + 1800, 2700, const ['Green']),
  station(6, 'Yelachenahalli', metroSouth + 2700, 2700, const ['Green']),
];
const offs = [0, 75, 150, 225];
final t0 = DateTime.parse('2026-12-22T10:00:00+05:30');
DateTime at(num s) => t0.add(Duration(milliseconds: (s * 1000).round()));

final home = Place(name: 'Home', lat: m(-130, 60).lat, lon: m(-130, 60).lon);
final work = Place(name: 'Work', lat: m(metroSouth, 2830).lat, lon: m(metroSouth, 2830).lon);
final silk = Place(name: 'Silk Board Office', lat: m(2250, 110).lat, lon: m(2250, 110).lon);

MetroNetwork network(int trainAt, {int every = 240}) {
  final first = at(trainAt).difference(istMidnight(t0)).inSeconds;
  final runs = [for (var i = 0; i < 30; i++) (0, 3, first + i * every)];
  MetroLine line(String key, String name, List<MetroStation> s) =>
      MetroLine(key: key, name: name, shape: [for (final x in s) [x.lat, x.lon]], stations: s);
  return MetroNetwork(
    lines: [line('y', 'Yellow', yellow), line('g', 'Green', green)],
    stations: [...yellow, ...green.skip(1)],
    offsets: const {'y': [offs, offs], 'g': [offs, offs]},
    runs: {'all': {'y': [runs, const []], 'g': [[for (final r in runs) (0, 3, r.$3 + 60)], const []]}},
    services: List.filled(7, 'all'),
    holidays: const {},
  );
}

Ride ride(String no) => Ride(
    routeId: no, routeNo: no, routeIds: [no, '$no-x'], tags: const [], board: stops[board], alight: stops[alight], //
    walkStart: 140, walkEnd: 107, rideSecs: (reach(alight) - reach(board)).round());

class Bus {
  final String key, no;
  final double atBoard;
  bool Function(double t) quiet;
  Bus(this.key, this.no, this.atBoard, {bool Function(double)? quiet}) : quiet = quiet ?? ((_) => false);
  double get leaves => atBoard - reach(board);
  /// Seconds since it left the first stop, standing still in traffic not counted.
  double driven(double t) => t - leaves;
  double south(double t) => along(driven(t)) - board * gap;
  double reaches(int i) => leaves + reach(i);
}

/// Where the person really is: pieces of walking, waiting and riding, one after another.
class Person {
  LatLon last;
  double t = 0;
  final _parts = <(double, LatLon Function(double))>[];
  Person(this.last);

  void wait(double until) {
    final p = last;
    _parts.add((t = math.max(t, until), (_) => p));
  }

  void walk(LatLon to, {double mps = 1.33}) {
    final a = last, from = t, secs = distanceM(a.lat, a.lon, to.lat, to.lon) / mps;
    t += secs;
    _parts.add((t, (x) {
      final f = secs == 0 ? 1.0 : (x - from) / secs;
      return (lat: a.lat + (to.lat - a.lat) * f, lon: a.lon + (to.lon - a.lon) * f);
    }));
    last = to;
  }

  void bus(Bus b, {int off = alight}) {
    wait(b.atBoard);
    t = b.reaches(off) + 4;
    _parts.add((t, (x) => m(b.south(x), 0)));
    last = m(b.south(t), 0);
  }

  void train(double dep, {double late = 0}) {
    wait(dep + late);
    final from = t;
    t += 225;
    _parts.add((t, (x) => m(metroSouth, (x - from) * 12)));
    last = m(metroSouth, 2700);
  }

  void green(double dep) {
    wait(dep);
    final from = t;
    t += 225;
    _parts.add((t, (x) => m(metroSouth + (x - from) * 12, 2700)));
    last = m(metroSouth + 2700, 2700);
  }

  LatLon at(double x) => _parts.where((p) => x <= p.$1).firstOrNull?.$2(x) ?? last;
}

typedef Shot = ({double t, TripStep s});

class Sim {
  final TripStart start;
  final List<Bus> buses;
  final MetroNetwork? net;
  final Person person;

  /// The phone's accuracy at a moment, or null when it has no place.
  double? Function(double t) gps;
  bool Function(double t) offline;
  bool speedKnown = false, speedStuck = false;
  LatLon Function(double t, LatLon p) blur = (_, p) => p;
  late TripEngine e = TripEngine(start, net: net);
  final shots = <Shot>[];
  TripFix? _fix;
  Map<({String stopId, String routeId}), Map<String, EtaReading>> _etas = {};
  Map<String, Map<String, LiveBus>> _live = {};
  DateTime? _feedAt;
  double t = 0, _fed = -100;

  Sim(this.start, this.person, {this.buses = const [], this.net, double? Function(double)? gps, bool Function(double)? offline})
      : gps = gps ?? ((_) => 10),
        offline = offline ?? ((_) => false);

  void _feed(TripNeeds n) {
    if (offline(t) || t - _fed < 10 || n.routes.isEmpty) return;
    _fed = t;
    _feedAt = at(t);
    _etas = {for (final k in n.etas) k: {...?_etas[k]}};
    _live = {for (final r in n.routes) r: {...?_live[r]}};
    for (final b in buses) {
      final x = b.driven(t);
      if (b.quiet(t)) continue;
      final next = [for (var i = 0; i < names.length; i++) i].firstWhere((i) => reach(i) + dwell > x, orElse: () => -1);
      if (next < 0) continue;
      for (final k in n.etas.where((k) => k.routeId == b.no)) {
        final left = reach(int.parse(k.stopId.substring(1))) - x;
        _etas[k]![b.key] = EtaReading(left < -dwell ? -1 : math.max(0, left.round()), at(t));
      }
      _live[b.no]?[b.key] = LiveBus(
          key: b.key, routeId: b.no, vNo: 'KA51${b.key}', lat: m(b.south(t), 0).lat, lon: _lon0, halted: false, nextStopId: 's$next', ts: at(t));
    }
  }

  TripNeeds _needs = const TripNeeds();
  TripStep tick([double by = 5]) {
    t += by;
    _feed(_needs);
    final acc = gps(t);
    if (acc != null) {
      final p = blur(t, person.at(t)), q = person.at(t - 1), r = person.at(t);
      _fix = TripFix(lat: p.lat, lon: p.lon, accuracy: acc, at: at(t), speed: speedStuck ? 0 : speedKnown ? distanceM(q.lat, q.lon, r.lat, r.lon) : null);
    }
    final s = e.step(TripInputs(
        now: at(t), fix: _fix, etas: _etas, buses: _live, feedAt: _feedAt, //
        routes: {
          for (final r in _needs.routes)
            if (!r.endsWith('-x'))
              r: RouteInfo(id: r, name: r, from: names.first, to: names.last, tags: const [], shape: [for (final s in stops) [s.lat, s.lon]], stops: stops),
        }));
    final first = _needs.etas.isEmpty && _needs.routes.isEmpty && s.needs.routes.isNotEmpty && shots.isEmpty;
    _needs = s.needs;
    // The very first card comes before any reading.
    if (first) return tick(0);
    shots.add((t: t, s: s));
    return s;
  }

  void run(double until, {double by = 5}) {
    while (t < until) {
      tick(by);
    }
  }

  LiveTrip get now => shots.last.s.trip;

  /// Each phase once per time it was shown.
  List<String> get phases {
    final out = <String>[];
    for (final s in shots) {
      if (out.isEmpty || out.last != s.s.trip.phase.name) out.add(s.s.trip.phase.name);
    }
    return out;
  }

  List<String> get alerts => [for (final s in shots) for (final a in s.s.alerts) a.id];
  LiveTrip first(TripPhase p) => shots.firstWhere((s) => s.s.trip.phase == p).s.trip;
  double when(TripPhase p) => shots.firstWhere((s) => s.s.trip.phase == p, orElse: () => throw 'never $p: $phases').t;
  bool saw(TripPhase p) => shots.any((s) => s.s.trip.phase == p);
  String trace() {
    final out = StringBuffer();
    String? last;
    for (final s in shots) {
      final x = s.s.trip, line = '${x.phase.name} | ${x.title} | ${x.subtitle} | ${x.badge}';
      if (line == last && s.s.alerts.isEmpty) continue;
      last = line;
      out.writeln('${s.t.round()} $line | ${x.big} ${x.bigCaption} | ${x.foot} | ${x.also} | ${x.arrival} | ${x.position.toStringAsFixed(2)} ${[for (final a in s.s.alerts) a.id]}');
    }
    return '$out';
  }
}

TripStart busTrip(List<String> nos, {double? dep = 300, String? key}) => TripStart(from: home, to: silk, walkEnd: 107, legs: [
      TripBusLeg(options: [for (final n in nos) ride(n)], dep: dep == null ? null : at(dep), arr: dep == null ? null : at(dep + 237), vehicleKey: key, walkBefore: 140),
    ]);

TripStart fullTrip(MetroNetwork net, double dep, {List<String> nos = const ['500-D']}) => TripStart(from: home, to: work, walkEnd: 126, legs: [
      TripBusLeg(options: [for (final n in nos) ride(n)], dep: at(dep), arr: at(dep + 237), walkBefore: 140),
      TripMetroLeg(net.trip('m0', 'm3', at(dep + 237 + 90))!.legs.first, walkBefore: 90),
    ]);

LatLon get stopSpot => m(0, 5);
LatLon where(Place p) => (lat: p.lat, lon: p.lon);

void main() {
  const debug = bool.fromEnvironment('TRACE');
  late Sim sim;
  tearDown(() {
    // ignore: avoid_print
    if (debug) print(sim.trace());
    for (final (:t, :s) in sim.shots) {
      final x = s.trip, why = '$t ${x.phase}';
      for (final text in [x.title, x.subtitle, x.big, x.bigCaption, x.foot, x.also, x.arrival, x.compact]) {
        expect(text.contains('—') || text.contains('null'), isFalse, reason: '$why $text');
      }
      expect(x.title.length, lessThan(36), reason: x.title);
      expect(x.position, inInclusiveRange(0, x.parts.length), reason: why);
      expect(x.parts.fold(0.0, (a, p) => a + p.weight), closeTo(1, .001));
      expect(x.asks, x.phase == TripPhase.askOnBus);
    }
    expect(sim.alerts.toSet().length, sim.alerts.length, reason: 'each alert once');
  });

  /// A bike from [far] to the first stop, and one from the last stop to [farWork].
  HailPart bikeOver(LatLon a, LatLon b) => HailPart.over(HailKind.bike, distanceM(a.lat, a.lon, b.lat, b.lon), t0);

  for (final (located, off) in [(true, 800.0), (false, 800.0), (true, 660.0)]) {
    if (off > 700) {
      test('a bike to the first stop${located ? '' : ', with no location'}', () {
      final far = m(-3000, 1500), h = bikeOver(far, stopSpot), wait = h.waitSecs.toDouble(), leave = 1500.0 - h.secs;
      final b = Bus('A', '500-D', 1500);
      final p = Person(far)
        ..wait(leave + wait - 60)
        ..walk(stopSpot, mps: 6)
        ..bus(b)
        ..walk(where(silk));
      sim = Sim(
          TripStart(from: Place(name: 'Far Home', lat: far.lat, lon: far.lon), to: silk, walkEnd: 107, hailStart: h, legs: [
            TripBusLeg(options: [ride('500-D')], dep: at(1500), arr: at(1737), walkBefore: h.secs),
          ]),
          p,
          buses: [b],
          gps: located ? null : (_) => null)
        ..run(2200);
      expect(sim.alerts.first, 'leave-0');
      final told = sim.shots.firstWhere((s) => s.s.alerts.isNotEmpty);
      expect(told.t, inInclusiveRange(leave - 180, leave + 90));
      expect(told.s.alerts.single.title, 'Book a bike now');
      expect(told.s.alerts.single.body, contains('min by bike to Tin Factory'));
      expect(told.s.trip.title, 'Book a bike now');
      expect(told.s.trip.offer?.toName, 'Tin Factory');
      expect(sim.first(TripPhase.leaveSoon).bigCaption, 'to book');
      expect(sim.first(TripPhase.leaveSoon).offer, isNull);
      expect(sim.first(TripPhase.walkToStop).title, 'Bike to Tin Factory');
      if (located) expect(sim.shots.lastWhere((s) => s.s.trip.phase == TripPhase.walkToStop).s.trip.offer, isNull);
      expect(sim.first(TripPhase.leaveSoon).parts.first.kind, TripPartKind.hail);
      expect(sim.saw(TripPhase.missedBus), isFalse);
      expect(sim.saw(TripPhase.offRoute), isFalse);
      expect([for (final s in sim.shots) if (s.s.trip.foot.contains('miss it')) '${s.t} ${s.s.trip.title} ${s.s.trip.subtitle} ${s.s.trip.big}'], isEmpty);
      expect(sim.saw(located ? TripPhase.onBus : TripPhase.getReady), isTrue);
      expect(sim.first(TripPhase.lastWalk).title, startsWith('Walk to '));
      expect(sim.phases.last, 'arrived');
    });
    }

    test('a bike from the last stop, booked on the bus${located ? '' : ', with no location'}${off > 700 ? '' : ', already waiting there'}', () {
      final end = m(metroSouth + 2600, 2600), last = m((alight - board) * gap, 0), h = bikeOver(last, end);
      final b = Bus('A', '500-D', 400);
      final p = Person(where(home))
        ..wait(205)
        ..walk(stopSpot)
        ..bus(b)
        ..wait(off)
        ..walk(end, mps: 6);
      sim = Sim(
          TripStart(from: home, to: Place(name: 'Far Work', lat: end.lat, lon: end.lon), walkEnd: h.secs, hailEnd: h, legs: [
            TripBusLeg(options: [ride('500-D')], dep: at(400), arr: at(637), walkBefore: 140),
          ]),
          p,
          buses: [b],
          gps: located ? null : (_) => null)
        ..run(3000);
      expect(sim.alerts.where((a) => a == 'book-end'), hasLength(1));
      final told = sim.shots.firstWhere((s) => s.s.alerts.any((a) => a.id == 'book-end'));
      expect(told.t, lessThan(b.reaches(alight)), reason: 'before getting off');
      expect(told.s.trip.offer?.fromName, 'Central Silk Board');
      expect(told.s.trip.offer?.toName, 'Far Work');
      final there = sim.first(TripPhase.lastWalk);
      if (off > 700) {
        expect(there.title, 'Book a bike to Far Work');
        expect(there.subtitle, contains('about ₹'));
      }
      if (located) {
        expect(sim.shots.any((s) => s.s.trip.title == 'Bike to Far Work' && s.s.trip.offer == null), isTrue);
      }
      expect(sim.saw(TripPhase.offRoute), isFalse);
      expect(sim.shots.any((s) => s.s.trip.title == 'Get off now'), isFalse);
      expect(sim.phases.last, 'arrived');
    });
  }

  test('closed while the bike is on its way: the same card after opening again', () {
    final far = m(-3000, 1500), h = bikeOver(far, stopSpot), b = Bus('A', '500-D', 1500);
    sim = Sim(
        TripStart(from: Place(name: 'Far Home', lat: far.lat, lon: far.lon), to: silk, walkEnd: 107, hailStart: h, legs: [
          TripBusLeg(options: [ride('500-D')], dep: at(1500), arr: at(1737), walkBefore: h.secs),
        ]),
        Person(far)..wait(4000),
        buses: [b])
      ..run(1500.0 - h.secs + 60);
    expect(sim.now.offer, isNotNull);
    sim.e = TripEngine(sim.start)..load(jsonDecode(jsonEncode(sim.e.save())) as Map<String, dynamic>);
    sim.tick();
    expect(sim.now.title, 'Book a bike now');
    expect(sim.now.offer, isNotNull);
    expect(sim.alerts.where((a) => a == 'leave-0'), hasLength(1));
  });

  Sim good({bool speed = false, bool stuck = false, double? Function(double)? gps}) {
    final net = network(700), b = Bus('A', '500-D', 400);
    final p = Person(where(home))
      ..wait(205)
      ..walk(stopSpot)
      ..bus(b)
      ..walk(m(metroSouth, 0))
      ..train(940)
      ..walk(where(work));
    return Sim(fullTrip(net, 400), p, buses: [b], net: net, gps: gps)
      ..speedKnown = speed
      ..speedStuck = stuck;
  }

  for (final (name, speed, stuck, by) in [('5 s, no speed', false, false, 5.0), ('1 s, no speed', false, false, 1.0), ('10 s, with speed', true, false, 10.0), ('1 s, speed stuck at 0', false, true, 1.0)]) {
    test('a good trip by bus and metro, a reading every $name', () {
      sim = good(speed: speed, stuck: stuck)..run(1700, by: by);
      expect(sim.phases, [
        'leaveSoon', 'leaveNow', 'walkToStop', 'waitBus', 'getOn', 'onBus', 'getReady', 'getOffNext', 'change', 'waitTrain', //
        'onMetro', 'getReady', 'getOffNext', 'lastWalk', 'arrived',
      ]);
      expect(sim.alerts, ['leave-0', 'getOn-0-A', 'getReady-0', 'getOff-0', 'getReady-1', 'getOff-1', 'arrived']);
      final soon = sim.first(TripPhase.leaveSoon);
      expect((soon.title, soon.subtitle, soon.badge, soon.bigCaption), ('Leave soon', '2 min walk to Tin Factory', '500-D', 'to leave'));
      final walk = sim.first(TripPhase.walkToStop);
      expect((walk.title, walk.bigCaption, walk.badge), ('Walk to Tin Factory', 'until bus', ''));
      expect(walk.foot, matches(r'^500-D live, \d stops? away$'));
      expect(walk.subtitle, contains('min to spare'));
      final wait = sim.first(TripPhase.waitBus);
      expect((wait.title, wait.subtitle), ('Wait for the 500-D', 'at Tin Factory'));
      expect(wait.foot, contains('live'));
      final on = sim.first(TripPhase.onBus);
      expect((on.title, on.subtitle, on.tone, on.vehicle), ('5 stops to go', 'Get off at Central Silk Board', TripTone.live, TripPartKind.bus));
      expect((on.foot, on.compact), ('Next: Ramamurthy Nagar', '5 stops'));
      expect((on.options.single.vehicleKey, on.options.single.chosen), ('A', true));
      expect(sim.first(TripPhase.getReady).subtitle, 'Get off at Central Silk Board in 2 stops');
      expect(sim.first(TripPhase.waitTrain).title, 'Take the Yellow Line');
      final metro = sim.first(TripPhase.onMetro);
      expect((metro.title, metro.subtitle, metro.foot, metro.tone), ('3 stops to go', 'Get off at Electronic City', 'Live from your phone', TripTone.live));
      expect(sim.first(TripPhase.lastWalk).title, 'Walk to Work');
      expect(sim.now.title, "You're at Work");
      expect(sim.shots.last.s.done, isTrue);
      final positions = [for (final s in sim.shots) s.s.trip.position];
      for (var i = 1; i < positions.length; i++) {
        expect(positions[i], greaterThan(positions[i - 1] - .35), reason: 'at ${sim.shots[i].t}');
      }
    });
  }

  test('getting off is said while still on the bus, and the arrival is honest', () {
    sim = good()..run(1700);
    expect(sim.when(TripPhase.getOffNext), lessThan(400 + 237 - 20));
    final arrived = sim.when(TripPhase.arrived);
    for (final s in sim.shots.where((s) => s.t < arrived && s.t > 300)) {
      expect(s.s.trip.arrivalAtSecs, closeTo(arrived, 100), reason: '${s.t} ${s.s.trip.arrival}');
      expect(s.s.trip.arrival, startsWith('Work 10:'));
    }
  });

  test('the time to spare moves with how they walk', () {
    final b = Bus('A', '500-D', 360);
    sim = Sim(busTrip(['500-D']), Person(m(-330, 0))..walk(m(-230, 0))..wait(130)..walk(stopSpot, mps: 1.8)..bus(b)..walk(where(silk)), buses: [b]);
    sim.run(700);
    final feet = {for (final s in sim.shots) if (s.s.trip.phase == TripPhase.walkToStop) s.s.trip.foot};
    expect(feet, containsAll(['500-D live, walk faster', '500-D live, you may miss it']));
    final lefts = [for (final s in sim.shots) if (s.s.trip.phase == TripPhase.walkToStop) s.s.trip.walkLeftSecs!];
    expect(lefts.first, greaterThan(lefts.last + 100));
    expect(sim.phases.last, 'arrived');
  });

  Sim twoBuses(void Function(Person, Bus, Bus) then, {double? Function(double)? gps, List<String> nos = const ['500-D', 'V-500D']}) {
    final a = Bus('A', '500-D', 300), b = Bus('B', nos.last, 600);
    final p = Person(where(home))
      ..wait(130)
      ..walk(stopSpot);
    then(p, a, b);
    return Sim(busTrip(nos), p, buses: [a, b], gps: gps);
  }

  test('a missed bus switches to the next one by itself', () {
    sim = twoBuses((p, a, b) => p..bus(b)..walk(where(silk)))..run(1300);
    expect(sim.phases, ['leaveSoon', 'leaveNow', 'walkToStop', 'waitBus', 'getOn', 'missedBus', 'waitBus', 'getOn', 'onBus', 'getReady', 'getOffNext', 'lastWalk', 'arrived']);
    final x = sim.first(TripPhase.missedBus);
    expect((x.title, x.subtitle, x.tone), ('Missed the 500-D', 'Next is the V-500D', TripTone.act));
    expect(sim.shots.where((s) => s.s.trip.phase == TripPhase.missedBus).length, inInclusiveRange(7, 9));
    expect(sim.alerts.where((a) => a.startsWith('missed')), ['missed-0-A']);
    final wait = sim.shots.firstWhere((s) => s.s.trip.phase == TripPhase.waitBus).s.trip;
    expect(wait.also, startsWith('Also: V-500D '));
    expect([for (final o in wait.options) (o.routeNo, o.chosen, o.catchable)], [('500-D', true, true), ('V-500D', false, true)]);
  });

  test('too far away for the bus: the next one, without saying it has gone', () {
    final a = Bus('A', '500-D', 330), b = Bus('B', '500-CA', 700);
    sim = Sim(busTrip(['500-D', '500-CA'], key: 'A'), Person(m(-330, 0))..walk(m(-250, 0))..wait(200)..walk(stopSpot)..bus(b)..walk(where(silk)), buses: [a, b])..run(1200);
    final x = sim.first(TripPhase.missedBus);
    expect((x.title, x.subtitle), ('Too late for the 500-D', 'Next is the 500-CA'));
    expect(sim.first(TripPhase.onBus).badge, '500-CA');
    expect(sim.phases.last, 'arrived');
  });

  test('told to leave but still at home: the next bus instead of running for this one', () {
    final a = Bus('A', '500-D', 330), b = Bus('B', '500-CA', 700);
    sim = Sim(busTrip(['500-D', '500-CA'], key: 'A'), Person(where(home))..wait(480)..walk(stopSpot)..bus(b)..walk(where(silk)), buses: [a, b])..run(1200);
    final x = sim.first(TripPhase.missedBus);
    expect((x.title, x.subtitle), ('Too late for the 500-D', 'Next is the 500-CA'));
    expect(sim.when(TripPhase.missedBus), lessThan(260), reason: 'while the 500-D is still on its way');
    expect(sim.alerts.where((a) => a.startsWith('leave-0')), ['leave-0', 'leave-0-1'], reason: 'each bus has its own Leave now');
    expect(sim.phases.last, 'arrived');
  });

  test('told to leave but still at home and no other bus: it stays, with a warning', () {
    sim = Sim(busTrip(['500-D'], key: 'A'), Person(where(home))..wait(900), buses: [Bus('A', '500-D', 330)])..run(230);
    expect((sim.now.title, sim.now.foot), ('Leave now', 'You may miss it'));
  });

  test('a slow walker is told to leave earlier', () {
    double told() => (Sim(busTrip(['500-D'], key: 'A'), Person(where(home))..wait(900), buses: [Bus('A', '500-D', 600)])..run(590)).when(TripPhase.leaveNow);
    addTearDown(() => walkPace = normalPace);
    final normal = told();
    walkPace = 55;
    // About 150 m of street to the stop.
    expect(normal - told(), inInclusiveRange(35, 80));
  });

  test('getting on another bus that does the same leg counts', () {
    final a = Bus('A', '500-D', 420), b = Bus('B', '500-CA', 330);
    sim = Sim(busTrip(['500-D', '500-CA'], key: 'A'), Person(where(home))..wait(100)..walk(stopSpot)..bus(b)..walk(where(silk)), buses: [a, b]);
    sim.run(900);
    expect(sim.first(TripPhase.waitBus).badge, '500-D', reason: 'stays with the planned one');
    expect(sim.first(TripPhase.onBus).badge, '500-CA');
    expect(sim.phases.last, 'arrived');
    expect(sim.saw(TripPhase.missedBus), isFalse);
  });

  test('a bus that gets there much sooner is followed instead, and a pinned one is kept', () {
    final a = Bus('A', '500-D', 900), b = Bus('B', '500-CA', 420, quiet: (t) => t < 60);
    Sim make() => Sim(busTrip(['500-D', '500-CA']), Person(where(home)), buses: [a, b]);
    sim = make()..run(50);
    expect(sim.now.badge, '500-D');
    sim.run(90);
    expect(sim.now.badge, '500-CA');
    sim.e.choose('A');
    sim.run(200);
    expect(sim.now.badge, '500-D');
    expect(sim.now.options.singleWhere((o) => o.chosen).vehicleKey, 'A');
  });

  group('when it is not clear whether they got on', () {
    // The phone loses its place just before the bus comes.
    double? lost(double t) => t < 290 ? 10 : null;

    test('it asks, and yes is on the bus', () {
      sim = twoBuses((p, a, b) => p.bus(a), gps: lost)..run(365);
      final x = sim.now;
      expect((x.phase, x.title, x.asks), (TripPhase.askOnBus, 'Are you on the 500-D?', true));
      expect(x.subtitle, startsWith('It left at 10:05'));
      sim.e.answerOnBus(true);
      sim.run(375);
      expect((sim.now.phase, sim.now.badge, sim.now.tone), (TripPhase.onBus, '500-D', TripTone.live));
      sim.run(1100);
      expect(sim.phases.last, 'arrived');
    });

    test('no waits for the next', () {
      sim = twoBuses((p, a, b) => p.bus(b), gps: lost)..run(365);
      sim.e.answerOnBus(false);
      sim.run(370);
      expect(sim.now.phase, TripPhase.missedBus);
      sim.run(450);
      expect((sim.now.phase, sim.now.badge), (TripPhase.waitBus, 'V-500D'));
    });

    test('and the phone can answer for them, even against what they said', () {
      sim = twoBuses((p, a, b) => p.bus(a), gps: (t) => t < 290 || t > 400 ? 10 : null)..run(365);
      sim.e.answerOnBus(false);
      sim.run(460);
      expect((sim.now.phase, sim.now.badge), (TripPhase.getReady, '500-D'));
    });

    test('a phone that goes silent at the stop is never a ride: it asks, then moves on to the next bus', () {
      sim = twoBuses((p, a, b) => p.wait(2000), gps: lost)..run(600);
      expect((sim.now.phase, sim.now.asks), (TripPhase.askOnBus, true));
      sim.run(700);
      expect(sim.saw(TripPhase.missedBus), isTrue);
      sim.run(3000);
      expect(sim.phases.where((p) => const {'onBus', 'getReady', 'getOffNext', 'lastWalk', 'arrived'}.contains(p)), isEmpty);
    });

    test('yes, but the phone is still at the stop', () {
      sim = twoBuses((p, a, b) => p.wait(2000), gps: (t) => t < 290 || t > 380 ? 10 : null)..run(365);
      sim.e.answerOnBus(true);
      sim.run(430);
      expect(sim.saw(TripPhase.missedBus), isTrue);
      sim.run(480);
      expect((sim.now.phase, sim.now.badge), (TripPhase.waitBus, 'V-500D'));
    });
  });

  test('no live bus: planned time with a ~, then found by the phone', () {
    sim = Sim(busTrip(['500-D']), Person(where(home))..wait(130)..walk(stopSpot)..bus(Bus('A', '500-D', 330))..walk(where(silk)), buses: [Bus('Z', '999', 5)]);
    sim.run(900);
    final x = sim.first(TripPhase.noLiveBus);
    expect((x.big, x.bigCaption, x.tone), ('~5 min', 'timetable', TripTone.scheduled));
    expect(x.arrival, contains('~'));
    expect(sim.saw(TripPhase.missedBus), isFalse);
    expect(sim.phases, ['leaveSoon', 'noLiveBus', 'onBus', 'getReady', 'getOffNext', 'lastWalk', 'arrived']);
    expect(sim.first(TripPhase.onBus).foot, endsWith('by phone'));
  });

  test('until the feed has answered, the plan is shown and nothing is alerted', () {
    sim = Sim(busTrip(['500-D'], dep: 200), Person(where(home)), buses: [Bus('A', '500-D', 200)], offline: (t) => t < 40)..run(35);
    expect(sim.phases, ['leaveNow']);
    expect((sim.now.title, sim.now.big, sim.now.bigCaption, sim.now.tone, sim.now.foot), ('Leave now', '~3 min', 'timetable', TripTone.scheduled, 'Checking live buses'));
    expect(sim.alerts, isEmpty);
    sim.run(45);
    expect((sim.now.phase, sim.now.tone, sim.now.bigCaption), (TripPhase.leaveNow, TripTone.act, 'until bus'));
    expect(sim.alerts, ['leave-0']);
  });

  test('an empty first answer gets a grace too, also after a restart', () {
    sim = Sim(busTrip(['500-D'], dep: 400), Person(where(home)), buses: [Bus('Z', '999', 5)])..run(15);
    expect((sim.now.phase, sim.now.big, sim.now.bigCaption), (TripPhase.leaveSoon, '~2 min', 'to leave'));
    sim.run(30);
    expect(sim.now.phase, TripPhase.noLiveBus);
    sim.e = TripEngine(sim.start)..load(sim.e.save());
    sim.run(40);
    expect((sim.now.phase, sim.now.foot), (TripPhase.leaveSoon, 'Checking live buses'));
    sim.run(60);
    expect(sim.now.phase, TripPhase.noLiveBus);
  });

  test('no live bus and no planned time says so', () {
    sim = Sim(busTrip(['500-D'], dep: null), Person(where(home)), buses: [Bus('Z', '999', 5)])..run(60);
    expect((sim.now.phase, sim.now.big, sim.now.bigCaption), (TripPhase.noLiveBus, '?', 'no time'));
  });

  test('the bus goes quiet: stops are counted from the phone', () {
    final b = Bus('A', '500-D', 300, quiet: (t) => t > 340);
    sim = Sim(busTrip(['500-D']), Person(where(home))..wait(130)..walk(stopSpot)..bus(b)..walk(where(silk)), buses: [b]);
    sim.run(900);
    expect(sim.phases, ['leaveSoon', 'leaveNow', 'walkToStop', 'waitBus', 'getOn', 'onBus', 'getReady', 'getOffNext', 'lastWalk', 'arrived']);
    final late = sim.shots.firstWhere((s) => s.t == 455).s.trip;
    expect((late.tone, late.foot.endsWith('by phone')), (TripTone.live, true));
  });

  test('offline while waiting and back again', () {
    final b = Bus('A', '500-D', 700);
    sim = Sim(busTrip(['500-D'], dep: 700), Person(stopSpot)..bus(b)..walk(where(silk)), buses: [b], offline: (t) => t > 60 && t < 400);
    sim.run(300);
    expect((sim.now.phase, sim.now.big, sim.now.foot), (TripPhase.offline, 'Not live', 'Get off at Central Silk Board'));
    sim.run(410);
    expect((sim.now.phase, sim.now.tone), (TripPhase.waitBus, TripTone.live));
    sim.run(1200);
    expect(sim.phases.last, 'arrived');
  });

  test('offline on the bus with no phone place keeps where to get off', () {
    final b = Bus('A', '500-D', 300);
    sim = Sim(busTrip(['500-D']), Person(stopSpot)..bus(b), buses: [b], gps: (t) => t < 360 ? 10 : null, offline: (t) => t > 350);
    sim.run(500);
    expect((sim.now.phase, sim.now.title, sim.now.big), (TripPhase.offline, 'Get off at Central Silk Board', 'Not live'));
  });

  test('no location at all: the clock and the feed carry it, and it says so', () {
    final net = network(700), b = Bus('A', '500-D', 400);
    sim = Sim(fullTrip(net, 400), Person(where(home)), buses: [b], net: net, gps: (_) => null)..run(465);
    expect(sim.phases, ['leaveSoon', 'leaveNow', 'walkToStop', 'getOn', 'askOnBus']);
    expect(sim.first(TripPhase.walkToStop).foot, '500-D live, no location');
    sim.run(2000);
    final guess = sim.shots.firstWhere((s) => s.t > 500 && s.s.trip.phase != TripPhase.askOnBus).s.trip;
    expect((guess.foot, guess.tone == TripTone.live, guess.arrival.contains('~')), ('Guessing you got on', false, true));
    expect(sim.phases.sublist(sim.phases.indexOf('change')), ['change', 'waitTrain', 'onMetro', 'getReady', 'getOffNext', 'lastWalk', 'arrived']);
    expect(sim.first(TripPhase.lastWalk).big, startsWith('~'));
    expect(sim.shots.any((s) => s.s.trip.vehicleLive && s.s.trip.vehicle == TripPartKind.metro), isFalse);
  });

  Sim metroOnly(void Function(Person) then, {int trainAt = 400, double? Function(double)? gps, int every = 240}) {
    final net = network(trainAt, every: every), from = Place(name: 'Silk Flat', lat: m(metroSouth, -200).lat, lon: m(metroSouth, -200).lon);
    final p = Person(where(from));
    then(p);
    return Sim(TripStart(from: from, to: work, walkEnd: 126, legs: [TripMetroLeg(net.trip('m0', 'm3', at(195))!.legs.first, walkBefore: 195)]), p, net: net, gps: gps);
  }

  test('metro only, with no place underground', () {
    sim = metroOnly(trainAt: 600, (p) => p..wait(230)..walk(m(metroSouth, 0))..train(600)..walk(where(work)), gps: (t) => t < 400 || t > 840 ? 10 : null)..run(1200);
    expect(sim.phases, ['leaveSoon', 'leaveNow', 'walkToStop', 'waitTrain', 'onMetro', 'getReady', 'getOffNext', 'lastWalk', 'arrived']);
    final x = sim.first(TripPhase.onMetro);
    expect((x.title, x.foot, x.tone, x.vehicleLive), ('3 stops to go', 'On the timetable', TripTone.scheduled, false));
    expect(sim.needsBus, isFalse);
  });

  test('a late train: the phone corrects the timetable and the delay is kept', () {
    sim = metroOnly((p) => p..walk(m(metroSouth, 0))..train(400, late: 60)..walk(where(work)), gps: (t) => t < 390 || (t > 500 && t < 560) || t > 700 ? 10 : null)..run(1200);
    final live = sim.shots.firstWhere((s) => s.t == 510).s.trip, after = sim.shots.firstWhere((s) => s.t == 610).s.trip;
    expect((live.foot, live.stopsLeft), ('Live from your phone', 3));
    expect(after.foot, 'On the timetable');
    expect(after.due!.difference(at(685)).inSeconds.abs(), lessThan(15));
    expect(sim.phases.last, 'arrived');
  });

  test('still on the platform after the train left: the next train', () {
    sim = metroOnly((p) => p..walk(m(metroSouth, 0))..train(640)..walk(where(work)))..run(1500);
    expect(sim.phases, contains('missTrain'));
    final x = sim.first(TripPhase.missTrain);
    expect((x.title, x.big, x.bigCaption, x.subtitle), ('Missed the train', '+4', 'extra min', 'Now taking the 10:10'));
    expect(sim.alerts.where((a) => a == 'missTrain-0').length, 1);
    expect(sim.phases.last, 'arrived');
  });

  test('changing lines', () {
    final net = network(400), from = Place(name: 'Silk Flat', lat: m(metroSouth, -200).lat, lon: m(metroSouth, -200).lon);
    final end = Place(name: 'Mall', lat: m(metroSouth + 2700, 2830).lat, lon: m(metroSouth + 2700, 2830).lon);
    final legs = net.trip('m0', 'm6', at(195))!.legs;
    expect(legs.length, 2);
    final dep = legs.last.dep.difference(t0).inSeconds.toDouble();
    sim = Sim(TripStart(from: from, to: end, walkEnd: 126, legs: [for (final (i, l) in legs.indexed) TripMetroLeg(l, walkBefore: i == 0 ? 195 : 0)]),
        Person(where(from))..walk(m(metroSouth, 0))..train(400)..green(dep)..walk(where(end)), net: net);
    sim.run(1800);
    expect((sim.first(TripPhase.change).title, sim.first(TripPhase.change).subtitle), ('Change to the Green Line', 'Towards Yelachenahalli'));
    final from2 = sim.phases.indexOf('change');
    expect(sim.phases.sublist(from2), ['change', 'waitTrain', 'onMetro', 'getReady', 'getOffNext', 'lastWalk', 'arrived']);
    expect(sim.saw(TripPhase.missTrain), isFalse);
  });

  test('a late bus misses the train: +N once and the next train', () {
    final net = network(760);
    final late = _LateBus('A', '500-D', 300, 380, 180);
    final start = TripStart(from: home, to: work, walkEnd: 126, legs: [
      TripBusLeg(options: [ride('500-D')], dep: at(300), arr: at(537), walkBefore: 140),
      TripMetroLeg(net.trip('m0', 'm3', at(520))!.legs.first, walkBefore: 90),
    ]);
    expect(start.legs.last, isA<TripMetroLeg>().having((l) => l.leg.dep.difference(t0).inSeconds, 'dep', 760));
    sim = Sim(start, Person(where(home))..wait(130)..walk(stopSpot)..bus(late)..walk(m(metroSouth, 0))..train(1000)..walk(where(work)), buses: [late], net: net);
    sim.run(1700);
    final x = sim.first(TripPhase.missTrain);
    expect((x.title, x.big, x.subtitle, x.badge), ("You'll miss the train", '+4', 'Now taking the 10:16', 'Yellow'));
    expect(sim.alerts.where((a) => a.startsWith('missTrain')), ['missTrain-1']);
    expect(sim.shots.where((s) => s.s.trip.phase == TripPhase.missTrain).length, lessThan(10));
    expect(sim.phases.last, 'arrived');
  });

  test('closed and opened at any moment, the trip goes on the same', () {
    final whole = good()..run(1700);
    for (var cut = 50.0; cut < 1400; cut += 130) {
      sim = good()..run(cut);
      final saved = jsonDecode(jsonEncode(sim.e.save())) as Map<String, dynamic>;
      sim.e = TripEngine(sim.start, net: sim.net)..load(saved);
      sim.run(1700);
      expect(sim.phases, whole.phases, reason: 'cut at $cut');
      expect(sim.alerts, whole.alerts, reason: 'cut at $cut');
    }
  });

  test('closed for a long time, it jumps to where they are now', () {
    sim = good()..run(420);
    for (final (gone, phase) in [(840.0, TripPhase.waitTrain), (970.0, TripPhase.onMetro), (1600.0, TripPhase.arrived)]) {
      final s = good()..run(420);
      final saved = jsonDecode(jsonEncode(s.e.save())) as Map<String, dynamic>;
      s.t = gone;
      s.e = TripEngine(s.start, net: s.net)..load(saved);
      s.run(gone + 90);
      expect(s.shots.map((x) => x.s.trip.phase), contains(phase), reason: '$gone ${s.phases}');
      expect(s.alerts.where((a) => a.startsWith('missTrain')), isEmpty, reason: '$gone');
    }
  });

  test('more buses found mid-trip: a new engine with a longer list goes on from the old one', () {
    final a = Bus('A', '500-D', 300), b = Bus('B', '500-CA', 360);
    final p = Person(where(home))..wait(130)..walk(stopSpot)..bus(a)..walk(where(silk));
    sim = Sim(busTrip(['500-D']), p, buses: [a, b])..run(240);
    final before = sim.now, longer = TripEngine(busTrip(['500-D', '500-CA']));
    longer.load(sim.e.save());
    sim.e = longer;
    sim.run(255);
    expect((sim.now.phase, sim.now.badge), (before.phase, before.badge));
    expect(sim.now.options.length, 2);
    sim.run(900);
    expect(sim.phases.last, 'arrived');
  });

  test('a load that is not of this trip is ignored', () {
    sim = good();
    sim.e
      ..load({'stage': 'metro', 'leg': 0})
      ..load({'stage': 'bus', 'leg': 9});
    sim.run(20);
    expect(sim.now.phase, TripPhase.leaveSoon);
  });

  test('bad fixes at the stop change nothing', () {
    final b = Bus('A', '500-D', 700), rnd = math.Random(4);
    sim = Sim(busTrip(['500-D'], dep: 700), Person(stopSpot), buses: [b], gps: (t) => t % 35 == 0 ? 400 : (t % 20 == 0 ? 60 : 25));
    sim.blur = (t, p) {
      final far = t % 35 == 0 ? 900.0 : (t == 200 ? 5000.0 : (t % 20 == 0 ? 70.0 : 25.0)), a = rnd.nextDouble() * 2 * math.pi;
      return (lat: p.lat + far * math.sin(a) / 111320, lon: p.lon + far * math.cos(a) / 108500);
    };
    sim.run(640);
    expect(sim.phases.where((p) => p != 'walkToStop' && p != 'leaveSoon'), ['waitBus']);
  });

  test('riding past the stop says to get off', () {
    final b = Bus('A', '500-D', 300);
    sim = Sim(busTrip(['500-D']), Person(where(home))..wait(130)..walk(stopSpot)..bus(b, off: 11)..walk(where(silk)), buses: [b])..run(660);
    expect(sim.shots.map((s) => s.s.trip.title), contains('Get off now'));
    expect(sim.alerts.where((a) => a.startsWith('over')).length, 1);
    sim.run(1500);
    expect(sim.phases.last, 'arrived');
  });

  test('off the route for over 3 minutes', () {
    final b = Bus('A', '500-D', 1500);
    sim = Sim(busTrip(['500-D'], dep: 1500), Person(where(home))..walk(m(-60, 40))..walk(m(-60, 1500), mps: 1.6)..walk(stopSpot), buses: [b])..run(900);
    final x = sim.first(TripPhase.offRoute);
    expect((x.title, x.subtitle, x.tone), ('Off your route', 'Head for Tin Factory', TripTone.act));
  });

  test('a trip that only gets closer ends at the last stop', () {
    final b = Bus('A', '500-D', 300), whole = busTrip(['500-D']);
    sim = Sim(TripStart(from: home, to: work, legs: whole.legs, walkEnd: 0, remainingM: 2700), Person(where(home))..wait(130)..walk(stopSpot)..bus(b)..walk(m(2400, 60)), buses: [b]);
    sim.run(800);
    expect((sim.now.title, sim.now.subtitle), ('End of this trip', '2.7 km left to Work'));
    expect(sim.first(TripPhase.onBus).arrival, startsWith('Central Silk '));
  });

  test('two buses: the second is asked for ahead, and the change is walked', () {
    final second = Ride(routeId: '201', routeNo: '201', routeIds: const ['201'], tags: const [], board: stops[alight], alight: stops[11], walkStart: 0, walkEnd: 0, rideSecs: 100);
    final a = Bus('A', '500-D', 300), c = Bus('C', '201', 760 - (reach(alight) - reach(board)));
    final to = Place(name: 'Forum Mall', lat: m(3150, 100).lat, lon: m(3150, 100).lon);
    final p = Person(where(home))..wait(130)..walk(stopSpot)..bus(a);
    p.wait(c.reaches(alight));
    p._parts.add((p.t = c.reaches(11) + 4, (x) => m(c.south(x), 0)));
    p.last = m(3150, 0);
    p.walk(where(to));
    sim = Sim(TripStart(from: home, to: to, walkEnd: 98, legs: [
      busTrip(['500-D']).legs.first,
      TripBusLeg(options: [second], dep: at(760), arr: at(860), walkBefore: 0),
    ]), p, buses: [a, c]);
    sim.run(1300);
    expect(sim.shots.first.s.needs.etas, containsAll([(stopId: 's4', routeId: '500-D'), (stopId: 's9', routeId: '500-D'), (stopId: 's9', routeId: '201'), (stopId: 's11', routeId: '201')]));
    expect(sim.phases.last, 'arrived');
    final rides = {for (final s in sim.shots) if (s.s.trip.phase == TripPhase.onBus || s.s.trip.phase == TripPhase.getReady) s.s.trip.badge};
    expect(rides, {'500-D', '201'});
  });

  test('the phone is only asked to be exact when it matters', () {
    sim = good()..run(1700);
    for (final (:t, :s) in sim.shots) {
      final riding = s.trip.phase == TripPhase.onBus || s.trip.phase == TripPhase.onMetro;
      expect(s.needs.accuracy, riding ? TripAccuracy.relaxed : TripAccuracy.precise, reason: '$t ${s.trip.phase}');
    }
  });
}

/// Stands still for [hold] seconds from [from].
class _LateBus extends Bus {
  final double from, hold;
  _LateBus(super.key, super.no, super.atBoard, this.from, this.hold);
  double _shift(double t) => t < from ? t : math.max(from, t - hold);
  @override
  double driven(double t) => super.driven(_shift(t));
  @override
  double reaches(int i) => super.reaches(i) > from ? super.reaches(i) + hold : super.reaches(i);
}

extension on LiveTrip {
  double get arrivalAtSecs => arriveAt!.difference(t0).inSeconds.toDouble();
}

extension on Sim {
  bool get needsBus => shots.any((s) => s.s.needs.routes.isNotEmpty);
}
