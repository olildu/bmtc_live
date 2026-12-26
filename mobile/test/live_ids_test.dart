import 'dart:convert';

import 'package:bmtc_live/data/repositories/live_ids.dart';
import 'package:bmtc_live/domain/entities/entities.dart';
import 'package:bmtc_live/domain/repositories/route_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes.dart';

/// 0.001 degrees north is 111 m.
Stop _s(String id, double at, {double lon = 77.6}) => Stop(id: id, name: id, lat: 12.9 + at / 1000, lon: lon);

class _Routes implements RouteRepository {
  final all = <String, RouteInfo>{};
  final groups = <String, List<String>>{};
  final asked = <String>[];
  bool down = false;
  int running = 0, most = 0;

  void add(String id, String name, List<Stop> stops) =>
      all[id] = RouteInfo(id: id, name: name, from: stops.first.name, to: stops.last.name, tags: const ['Ordinary'], shape: const [], stops: stops);

  Future<T> _answer<T>(String what, T Function() f) async {
    asked.add(what);
    most = ++running > most ? running : most;
    await Future<void>.delayed(Duration.zero);
    running--;
    if (down) throw 'down';
    return f();
  }

  /// Like the server, other numbers come along.
  @override
  Future<List<RouteSummary>> search(String q) =>
      _answer('q=$q', () => [for (final r in all.values) RouteSummary(id: r.id, name: r.name, from: r.from, to: r.to)]);
  @override
  Future<RouteInfo> route(String id) => _answer('id=$id', () => all[id]!);
  @override
  Future<List<String>> group(String routeNo, List<(String, String)> pairs) =>
      _answer('group', () => groups['${pairs.single.$1}>${pairs.single.$2}'] ?? const []);
  @override
  Future<List<NearbyRoute>> nearby(double lat, double lon) async => const [];
}

void main() {
  late _Routes routes;
  final now = DateTime(2026, 12, 24, 9);
  LiveIds ids({DateTime? at}) => LiveIds(routes, now: () => at ?? now);
  TimetableRide ride(double from, double to, {String route = '500-D', int? stops, String headsign = ''}) =>
      TimetableRide(route: route, board: (lat: 12.9 + from / 1000, lon: 77.6), alight: (lat: 12.9 + to / 1000, lon: 77.6), stops: stops, headsign: headsign);

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    routes = _Routes();
  });

  test('the direction that runs from the first stop to the second is taken', () async {
    // The two sides of the road are 33 m apart.
    routes
      ..add('down', '500-D', [_s('d9', 90.3), _s('d5', 50.3), _s('d0', .3)])
      ..add('up', '500-D', [_s('u0', 0), _s('u5', 50), _s('u9', 90)])
      ..add('other', '500-DC', [_s('u0', 0), _s('u9', 90)]);
    final up = await ids().find(ride(0, 90)), down = await ids().find(ride(90, 0));
    expect([...up!.routeIds, up.board.id, up.alight.id, ...up.tags], ['up', 'u0', 'u9', 'Ordinary']);
    expect((down!.routeIds.single, down.board.id, down.alight.id), ('down', 'd9', 'd0'));
    expect(routes.asked, isNot(contains('id=other')));
  });

  test('a loop gives the short way, and none when only the long way round is left', () {
    final loop = [for (var i = 0; i < 20; i++) _s('a$i', i * 10), _s('b0', 0), _s('b1', 10)];
    LatLonPair at(double a, double b) => ((lat: 12.9 + a / 1000, lon: 77.6), (lat: 12.9 + b / 1000, lon: 77.6));
    final (a, b) = at(0, 10);
    final (c, d) = at(20, 10);
    expect(passes(loop, a, b)?.$1.id, 'a0');
    expect(passes(loop, a, b)?.$2.id, 'a1');
    expect(passes(loop, c, d)?.$2.id, 'b1');
    expect(passes(loop, c, d, stops: 2), isNull);
  });

  test('of two stops with one name the near one is meant', () {
    const p = (lat: 12.9, lon: 77.6);
    final route = [const Stop(id: 'far', name: 'Market', lat: 12.901, lon: 77.6), const Stop(id: 'near', name: 'Market', lat: 12.9001, lon: 77.6), _s('end', 50)];
    expect(passes(route, p, (lat: 12.95, lon: 77.6))?.$1.id, 'near');
    expect(passes(route, (lat: 12.89, lon: 77.6), (lat: 12.95, lon: 77.6)), isNull);
  });

  test('every ID between the two stops counts, the compared one first', () async {
    routes
      ..add('x', '500-D KRP-CSB', [_s('p', 30), _s('q', 60)])
      ..add('main', '500-D', [_s('u0', 0), _s('u9', 90)]);
    routes.groups['u0>u9'] = ['stale', 'main'];
    expect((await ids().find(ride(0, 90)))?.routeIds, ['main', 'stale']);
    expect(routes.asked, ['q=500-D', 'id=main', 'group']);
  });

  test('a twin that Chalo still lists is taken over a stale one', () async {
    routes
      ..add('stale', '500-D', [_s('s0', 0), _s('s9', 90)])
      ..add('twin', '500-D', [_s('u0', .1), _s('u9', 90)]);
    expect((await ids().find(ride(0, 90)))?.board.id, 's0', reason: 'neither is listed: the first');
    routes.groups['u0>u9'] = ['twin', 'short'];
    expect((await ids().find(ride(0, 90, headsign: 'x')))?.routeIds, ['stale'], reason: 'remembered for a day');
    SharedPreferences.setMockInitialValues({});
    final m = await ids().find(ride(0, 90));
    expect([m?.board.id, ...?m?.routeIds], ['u0', 'twin', 'short']);
  });

  test('the route headed the right way is looked at first', () async {
    routes
      ..add('down', '500-D', [_s('d9', 90), _s('Central', 0)])
      ..add('up', '500-D', [_s('u0', 0), _s('u5', 50), _s('Hebbala', 90)]);
    routes.groups['u0>Hebbala'] = ['up'];
    expect(await ids().find(ride(0, 90, headsign: 'Hebbala Bridge')), isNotNull);
    expect(routes.asked, ['q=500-D', 'id=up', 'group']);
  });

  test('a variant is used when the route itself does not pass, whatever the hyphens', () async {
    routes
      ..add('main', '500-D', [_s('u0', 0), _s('u5', 50)])
      ..add('var', '500D ABC-XYZ', [_s('v0', 0), _s('v9', 90)]);
    expect((await ids().find(ride(0, 90)))?.routeIds, ['var']);
  });

  test('no match is remembered for a day, a found one for 14, across restarts', () async {
    routes.add('up', '500-D', [_s('u0', 0), _s('u9', 90)]);
    routes.groups['u0>u9'] = ['up'];
    expect((await ids().find(ride(0, 90)))?.board.name, 'u0');
    expect(await ids().find(ride(0, 400)), isNull);
    await pumpEventQueue();
    final n = routes.asked.length;
    expect((await ids(at: now.add(const Duration(days: 13))).find(ride(0, 90)))?.routeIds, ['up']);
    expect(await ids().find(ride(0, 400)), isNull);
    expect(routes.asked.length, n);
    await ids(at: now.add(const Duration(days: 15))).find(ride(0, 90));
    expect(routes.asked.length, greaterThan(n));
  });

  test('a corrupted file or entry is looked up again', () async {
    routes.add('up', '500-D', [_s('u0', 0), _s('u9', 90)]);
    final key = ride(0, 90).routeId, t = now.add(const Duration(days: 1)).millisecondsSinceEpoch;
    for (final bad in [
      '{"a":',
      '[]',
      jsonEncode({key: {'t': t, 'r': ['x'], 'b': 3}}),
      jsonEncode({key: {'t': t, 'r': []}}),
      jsonEncode({key: 'x'}),
    ]) {
      SharedPreferences.setMockInitialValues({'live_ids_v1': bad});
      expect((await ids().find(ride(0, 90)))?.routeIds, ['up'], reason: bad);
    }
  });

  test('without a network it throws, is not remembered as no match, and is not hammered', () async {
    var t = now;
    final i = LiveIds(routes, now: () => t);
    routes
      ..add('up', '500-D', [_s('u0', 0), _s('u9', 90)])
      ..down = true;
    await expectLater(i.find(ride(0, 90)), throwsA(anything));
    final n = routes.asked.length;
    await expectLater(i.find(ride(0, 90)), throwsA(anything));
    expect(routes.asked.length, n);
    routes.down = false;
    t = t.add(const Duration(minutes: 1));
    expect(await i.find(ride(0, 90)), isNotNull);
  });

  test('the same question is asked once, and at most 4 at a time', () async {
    for (var r = 0; r < 12; r++) {
      routes.add('r$r', '$r', [_s('u0', 0), _s('u9', 90)]);
    }
    final i = ids();
    await Future.wait([for (var r = 0; r < 12; r++) ...[i.find(ride(0, 90, route: '$r')), i.find(ride(0, 90, route: '$r'))]]);
    expect(routes.asked.toSet().where((a) => a != 'group').length, 24);
    expect(routes.asked.length, 36);
    expect(routes.most, lessThanOrEqualTo(4));
  });

  group('stand-ins', () {
    test('carry the ride', () {
      final r = ride(0, 90, route: '500-D KRP-CSB'), p = TimetableRide.parse(r.routeId)!;
      expect((p.route, p.routeId, p.boardId, p.alightId), ('500-D KRP-CSB', r.routeId, r.boardId, r.alightId));
      expect(TimetableRide.parse('O8oSF0Jc'), isNull);
      expect(TimetableRide.parse('tt~x~1~2'), isNull);
    });

    test('get live buses once matched, and nothing is subscribed without a match', () async {
      final live = FakeLive(), i = ids();
      final feed = MatchingLive(live, i), found = MatchingRoutes(routes, i), r = ride(0, 90), none = ride(0, 400);
      routes
        ..add('up', '500-D', [_s('u0', 0), _s('u9', 90)])
        ..groups['u0>u9'] = ['up', 'twin'];
      final etas = <Map<String, EtaReading>>[], buses = <Map<String, LiveBus>>[];
      final subs = [
        feed.watchEtas(r.boardId, r.routeId).listen(etas.add),
        feed.watchRoute(r.routeId).listen(buses.add),
        feed.watchEtas(none.boardId, none.routeId).listen(etas.add),
        feed.watchRoute(none.routeId).listen(buses.add),
        feed.watchEtas(r.boardId, 'real').listen(etas.add),
      ];
      await pumpEventQueue();
      expect(live.open.keys, unorderedEquals(['etas:u0:up', 'etas:u0:twin', 'routes:up', 'routes:twin']));
      live
        ..eta('u0', 'twin', 'bus', 60, now)
        ..bus(liveBus('bus', 'twin', now));
      await pumpEventQueue();
      expect((etas.last['bus']?.seconds, buses.last['bus']?.routeId), (60, 'twin'));
      expect((await found.route(r.routeId)).id, 'up');
      await expectLater(found.route(none.routeId), throwsA(anything));
      for (final s in subs) {
        await s.cancel();
      }
      expect(live.open, isEmpty);
    });
  });
}

typedef LatLonPair = (({double lat, double lon}), ({double lat, double lon}));
