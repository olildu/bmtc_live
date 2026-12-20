import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../core/failure.dart';
import '../../core/geo.dart';
import '../../domain/entities/entities.dart';
import '../../domain/entities/metro.dart';
import '../../domain/entities/trip.dart';
import '../../domain/logic/live_logic.dart';
import '../../domain/logic/trip_logic.dart';
import '../../domain/repositories/journey_repository.dart';
import '../datasources/bmtc_api_remote.dart';
import '../models/dtos.dart';

const _maxRides = 10, _maxStationRides = 14, _maxPairs = 30;

/// Photon refuses Dart's default client name.
const _client = {'user-agent': 'flutter-app/1.0'};

class JourneyRepositoryImpl implements JourneyRepository {
  final BmtcApiRemote api;
  JourneyRepositoryImpl(this.api);

  @override
  Future<List<Place>> searchPlaces(String q) async {
    final uri = Uri.https('photon.komoot.io', '/api/', {
      'q': q, 'lat': '12.97', 'lon': '77.59', 'limit': '14', 'lang': 'en', 'bbox': '77.2,12.7,77.95,13.3',
    });
    final http.Response res;
    try {
      res = await api.client.get(uri, headers: _client).timeout(const Duration(seconds: 10));
    } catch (_) {
      throw const Failure('Could not search places. Check your connection.');
    }
    if (res.statusCode != 200) throw Failure('Place search failed (${res.statusCode})');
    final j = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
    final out = <Place>[];
    for (final f in j['features'] as List? ?? const []) {
      final p = PlaceDto.fromPhoton(f as Map<String, dynamic>);
      // OpenStreetMap has several points for one junction or station.
      if (p != null && !out.any((o) => o.name == p.name && distanceM(o.lat, o.lon, p.lat, p.lon) < 1500)) out.add(p);
    }
    return out;
  }

  @override
  Future<FoundTrips> trips(Place from, Place to, {DateTime? at}) async {
    final j = await api.get('/api/plan', {
      ..._ends(from, to),
      if (at != null) 'at': '${at.millisecondsSinceEpoch}',
    }) as Map<String, dynamic>;
    final all = [
      for (final o in [...?j['journeys'] as List?, ...?j['partial'] as List?].whereType<Map<String, dynamic>>()) ?TripPlanDto.fromJson(o, from, to),
    ];
    final single = <String, (Ride, num)>{};
    for (final o in (j['journeys'] as List? ?? const []).whereType<Map<String, dynamic>>()) {
      final p = TripPlanDto.fromJson(o, from, to);
      if (p == null || p.legs.length != 1 || p.legs.single is! PlanBus) continue;
      final l = (p.legs.single as PlanBus).ride, time = _num(o['totalTime']), seen = single[l.routeNo];
      if (seen != null && seen.$2 <= time) continue;
      single[l.routeNo] = (l.copyWith(walkStart: _num(o['walkStart']).round(), walkEnd: _num(o['walkEnd']).round(), fare: o['fare'] as num?), time);
    }
    final rides = (single.values.toList()..sort((a, b) => a.$2.compareTo(b.$2))).take(_maxRides).map((e) => e.$1).toList();
    final plans = pickPlans([for (final p in all) if (p.remainingM != null || p.legs.length > 1) p], from, to);
    final groups = await _groups({
      for (final r in [...rides, for (final p in plans) ...p.rides]) '${r.board.id}>${r.alight.id}',
    });
    Ride grouped(Ride r) => r.copyWith(routeIds: _ids(groups, r.routeId, r.routeNo, r.board, r.alight));
    return FoundTrips(
      rides: rides.map(grouped).toList(),
      plans: [
        for (final p in plans)
          TripPlan(key: p.key, fare: p.fare, remainingM: p.remainingM, legs: [
            for (final l in p.legs) l is PlanBus ? PlanBus(grouped(l.ride), dep: l.dep, arr: l.arr) : l,
          ]),
      ],
    );
  }

  @override
  Future<List<Ride>> directRides(Place from, Place to) async {
    final j = await api.get('/api/direct', _ends(from, to)) as List;
    final best = <String, Ride>{};
    for (final r in j.whereType<Map<String, dynamic>>()) {
      final no = routeNo('${r['name']}');
      // Least walking first, so the first of a route number is the one to keep.
      if (best.containsKey(no) || best.length == _maxRides) continue;
      best[no] = RideDto.fromJson(r, walkFrom: (lat: from.lat, lon: from.lon), walkTo: (lat: to.lat, lon: to.lon));
    }
    if (best.isEmpty) return const [];
    final groups = await _groups({for (final r in best.values) '${r.board.id}>${r.alight.id}'});
    return [for (final r in best.values) r.copyWith(routeIds: _ids(groups, r.routeId, r.routeNo, r.board, r.alight))];
  }

  static Map<String, String> _ends(Place from, Place to) =>
      {'flat': '${from.lat}', 'flon': '${from.lon}', 'tlat': '${to.lat}', 'tlon': '${to.lon}'};

  @override
  Future<List<StationRide>> ridesToStations(Place from, List<MetroStation> stations) async {
    if (stations.isEmpty) return const [];
    final byId = {for (final s in stations) s.id: s};
    final j = await api.get('/api/tometro', {
      'flat': '${from.lat}', 'flon': '${from.lon}', 'st': [for (final s in stations) '${s.lat},${s.lon},${s.id}'].join(';'),
    }) as List;
    // Nearest boarding stop first, so the first of a route number to a station is the one to keep.
    final best = <(String, String), Map<String, dynamic>>{};
    for (final r in j.whereType<Map<String, dynamic>>()) {
      if (byId.containsKey(r['stationId'])) best.putIfAbsent((routeNo('${r['name']}'), '${r['stationId']}'), () => r);
    }
    final top = best.entries.take(_maxStationRides).toList();
    if (top.isEmpty) return const [];
    final groups = await _groups({for (final e in top) '${e.value['board']['id']}>${e.value['alight']['id']}'});
    return [
      for (final MapEntry(key: (no, id), value: r) in top)
        () {
          final board = StopDto.fromJson(r['board'] as Map<String, dynamic>);
          final alight = StopDto.fromJson(r['alight'] as Map<String, dynamic>);
          final station = byId[id]!;
          return (
            stationId: id,
            ride: Ride(
              routeId: '${r['routeId']}',
              routeNo: no,
              routeIds: _ids(groups, '${r['routeId']}', no, board, alight),
              tags: [for (final t in r['tags'] as List? ?? const []) '$t'],
              board: board,
              alight: alight,
              walkStart: walkSecs(from.lat, from.lon, board.lat, board.lon),
              walkEnd: walkSecs(alight.lat, alight.lon, station.lat, station.lon),
              rideSecs: (distanceM(board.lat, board.lon, alight.lat, alight.lon) * 1.4 / busMetresPerMin * 60).round(),
            ),
          );
        }(),
    ];
  }

  Future<Map<String, dynamic>> _groups(Set<String> pairs) async {
    try {
      return await api.get('/api/group', {'p': pairs.take(_maxPairs).join(',')}) as Map<String, dynamic>;
    } catch (_) {
      // Without the groups each ride still has its own route ID.
      return const {};
    }
  }

  static List<String> _ids(Map<String, dynamic> groups, String routeId, String no, Stop board, Stop alight) => {
        routeId,
        if (groups['${board.id}>${alight.id}'] case final List<dynamic> same)
          for (final r in same.whereType<Map>())
            if (routeNo('${r['name']}') == no) '${r['routeId']}',
      }.toList();

  static num _num(Object? v) => v is num ? v : 0;
}
