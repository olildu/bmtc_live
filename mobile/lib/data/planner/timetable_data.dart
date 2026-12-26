import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import '../../core/walking.dart';
import '../../core/geo.dart';
import '../../domain/entities/metro.dart' show MetroStation;
import '../../domain/logic/metro_logic.dart';

/// Streets are longer than the straight line, and people walk 80 m a minute.
int walkSecs(double straightM) => (straightM * walkDetour * 60 / walkPace).ceil();

/// Furthest change of vehicle on foot, in a straight line.
const maxFootM = 600.0;

/// The timetables of buses and metro in flat arrays. Stops come first, then metro stations.
///
/// A lane is one stop pattern whose trips never overtake each other, so the first trip to leave any of its stops is
/// the first to reach the rest. Times are seconds since midnight in India and can pass 86400.
class TimetableData {
  final int busStops;
  final List<String> stopNames;
  final Float64List lat, lon;
  final List<MetroStation> stations;

  /// Route names, and per name its number without the variant (an index into [numbers]).
  final List<String> routes, headsigns, numbers;
  final Int32List routeNumber;

  /// Lanes from [firstMetroLane] on are metro ones, which run only on days of their [laneService].
  final int lanes, firstMetroLane;
  final Int32List laneRoute, laneHead, laneService;
  final Int32List laneStopsAt, laneStops, laneTripsAt;

  /// Per lane its fare class and its place in [fareTableAt], -1 without fares. A table has a row per stop to board at:
  /// from [fareRowAt] on, pairs of stops ahead and rupees from there on (0 when unknown).
  final Int32List laneClass, laneFares, fareTableAt, fareRowAt, fares;

  /// By fare class, the usual fare per started km.
  final Map<int, List<int>> perKm;

  /// Per trip its start and where its minutes-per-stop begin in [offsets].
  final Int32List tripStart, tripOffsets, offsets;
  final List<String> metroServices;

  /// Bus lanes at each stop, with the stop's place in the lane.
  final Int32List atStopAt, atStopLane, atStopPos;

  /// Walks between stops, nearest first.
  final Int32List footAt, footTo;
  final Uint16List footM;
  final _Grid _grid;

  TimetableData._(
      this.busStops, this.stopNames, this.lat, this.lon, this.stations, this.routes, this.headsigns, this.numbers,
      this.routeNumber, this.lanes, this.firstMetroLane, this.laneRoute, this.laneHead, this.laneService,
      this.laneClass, this.laneFares, this.fareTableAt, this.fareRowAt, this.fares, this.perKm, this.laneStopsAt, this.laneStops, this.laneTripsAt, this.tripStart, this.tripOffsets, this.offsets,
      this.metroServices, this.atStopAt, this.atStopLane, this.atStopPos, this.footAt, this.footTo, this.footM,
      this._grid);

  int get stops => lat.length;
  int laneLength(int lane) => laneStopsAt[lane + 1] - laneStopsAt[lane];
  int stopAt(int lane, int pos) => laneStops[laneStopsAt[lane] + pos];
  int numberOf(int lane) => routeNumber[laneRoute[lane]];

  /// Rupees from the stop at [i] to the one at [j] of [lane], if BMTC's price for it is known.
  int? fareOn(int lane, int i, int j) {
    if (laneFares[lane] < 0) return null;
    final row = fareTableAt[laneFares[lane]] + i;
    if (row >= fareTableAt[laneFares[lane] + 1]) return null;
    var fare = 0;
    for (var k = fareRowAt[row]; k < fareRowAt[row + 1] && fares[k] <= j - i; k += 2) {
      fare = fares[k + 1];
    }
    return fare == 0 ? null : fare;
  }

  double metres(int a, int b) => distanceM(lat[a], lon[a], lat[b], lon[b]);

  /// Stops and stations within [radius] metres, with how far they are.
  Map<int, double> near(double la, double lo, double radius) => _grid.near(la, lo, radius);

  static TimetableData fromGzip(List<int> bytes, MetroNetwork? metro) =>
      fromJson(utf8.decoder.fuse(json.decoder).convert(gzip.decode(bytes)) as Map<String, dynamic>, metro);

  static int _class(Object? c) => c is String ? c.codeUnitAt(0) : -1;

  static TimetableData fromJson(Map<String, dynamic> j, MetroNetwork? metro) {
    final stopRows = j['stops'] as List, busStops = stopRows.length;
    final stations = metro?.stations ?? const <MetroStation>[], n = busStops + stations.length;
    final names = <String>[], lat = Float64List(n), lon = Float64List(n);
    for (final s in stopRows) {
      lat[names.length] = (s[1] as num).toDouble();
      lon[names.length] = (s[2] as num).toDouble();
      names.add(s[0] as String);
    }
    for (final s in stations) {
      lat[names.length] = s.lat;
      lon[names.length] = s.lon;
      names.add(s.name);
    }

    final routes = <String, int>{}, heads = <String, int>{}, numbers = <String, int>{}, routeNumber = <int>[];
    int intern(Map<String, int> m, String s) => m[s] ??= m.length;
    final laneClass = <int>[], laneFares = <int>[];
    final laneRoute = <int>[], laneHead = <int>[], laneService = <int>[], laneStopsAt = [0], laneTripsAt = [0];
    final laneStops = <int>[], starts = <int>[], tripOffsets = <int>[], offsets = <int>[];

    /// [trips] are (start, where its offsets begin), sorted by start.
    void addLanes(int route, int head, int service, List<int> stops, List<(int, int)> trips, {int fareClass = -1, int fares = -1}) {
      final split = <List<(int, int)>>[];
      bool behind((int, int) a, (int, int) b) {
        if (a.$2 == b.$2) return true;
        for (var k = 0; k < stops.length; k++) {
          if (b.$1 + offsets[b.$2 + k] < a.$1 + offsets[a.$2 + k]) return false;
        }
        return true;
      }

      for (final t in trips) {
        final lane = split.where((l) => behind(l.last, t)).firstOrNull;
        lane == null ? split.add([t]) : lane.add(t);
      }
      for (final l in split) {
        laneRoute.add(route);
        laneHead.add(head);
        laneService.add(service);
        laneClass.add(fareClass);
        laneFares.add(fares);
        laneStops.addAll(stops);
        laneStopsAt.add(laneStops.length);
        for (final (start, at) in l) {
          starts.add(start);
          tripOffsets.add(at);
        }
        laneTripsAt.add(starts.length);
      }
    }

    int route(String name) {
      final known = routes.length, r = intern(routes, name);
      if (r == known) routeNumber.add(intern(numbers, routeNo(name)));
      return r;
    }

    for (final s in j['services'] as List) {
      final profiles = <int>[];
      for (final o in s['o'] as List) {
        profiles.add(offsets.length);
        for (final m in o as List) {
          offsets.add((m as int) * 60);
        }
      }
      final trips = [for (final t in s['t'] as List) ((t[0] as int) * 60, profiles[t[1] as int])]
        ..sort((a, b) => a.$1 - b.$1);
      if (trips.isEmpty) continue;
      addLanes(route(s['n'] as String), intern(heads, '${s['h']}'), -1, (s['s'] as List).cast<int>(), trips,
          fareClass: _class(s['c']), fares: s['f'] as int? ?? -1);
    }

    final fareTableAt = [0], fareRowAt = [0], fares = <int>[];
    for (final table in j['fares'] as List? ?? const []) {
      for (final row in table as List) {
        fares.addAll((row as List).cast<int>());
        fareRowAt.add(fares.length);
      }
      fareTableAt.add(fareRowAt.length - 1);
    }

    final firstMetroLane = laneRoute.length, services = <String, int>{};
    if (metro != null) {
      final index = {for (final (i, s) in stations.indexed) s.id: busStops + i};
      for (final MapEntry(key: service, value: byLine) in metro.runs.entries) {
        for (final l in metro.lines) {
          for (var dir = 0; dir < 2; dir++) {
            final all = metro.offsets[l.key]![dir];
            final order = [for (final s in dir == 0 ? l.stations : l.stations.reversed) index[s.id]!];
            final spans = <(int, int), List<int>>{};
            for (final (first, last, start) in byLine[l.key]?[dir] ?? const <MetroRun>[]) {
              if (last > first) (spans[(first, last)] ??= []).add(start);
            }
            for (final MapEntry(key: (first, last), value: at) in spans.entries) {
              final base = offsets.length;
              for (var k = first; k <= last; k++) {
                offsets.add(all[k] - all[first]);
              }
              addLanes(route(l.name), 0, intern(services, service), order.sublist(first, last + 1),
                  [for (final s in at..sort()) (s, base)]);
            }
          }
        }
      }
    }

    // Bus lanes at each stop.
    final atStopAt = Int32List(n + 1), busSlots = laneStopsAt[firstMetroLane];
    for (var i = 0; i < busSlots; i++) {
      atStopAt[laneStops[i] + 1]++;
    }
    for (var i = 0; i < n; i++) {
      atStopAt[i + 1] += atStopAt[i];
    }
    final fill = Int32List.fromList(atStopAt), atStopLane = Int32List(busSlots), atStopPos = Int32List(busSlots);
    for (var l = 0; l < firstMetroLane; l++) {
      for (var i = laneStopsAt[l]; i < laneStopsAt[l + 1]; i++) {
        final slot = fill[laneStops[i]]++;
        atStopLane[slot] = l;
        atStopPos[slot] = i - laneStopsAt[l];
      }
    }

    final grid = _Grid(lat, lon), footAt = Int32List(n + 1), footTo = <int>[], footM = <int>[];
    for (var s = 0; s < n; s++) {
      final near = grid.near(lat[s], lon[s], maxFootM).entries.where((e) => e.key != s).toList()
        ..sort((a, b) => a.value.compareTo(b.value));
      for (final e in near) {
        footTo.add(e.key);
        footM.add(e.value.round());
      }
      footAt[s + 1] = footTo.length;
    }

    return TimetableData._(
        busStops, names, lat, lon, stations, routes.keys.toList(), heads.keys.toList(), numbers.keys.toList(),
        Int32List.fromList(routeNumber), laneRoute.length, firstMetroLane, Int32List.fromList(laneRoute),
        Int32List.fromList(laneHead), Int32List.fromList(laneService), Int32List.fromList(laneClass),
        Int32List.fromList(laneFares), Int32List.fromList(fareTableAt), Int32List.fromList(fareRowAt), Int32List.fromList(fares),
        {for (final e in (j['perKm'] as Map? ?? const {}).entries) _class(e.key): (e.value as List).cast<int>()},
        Int32List.fromList(laneStopsAt),
        Int32List.fromList(laneStops), Int32List.fromList(laneTripsAt), Int32List.fromList(starts),
        Int32List.fromList(tripOffsets), Int32List.fromList(offsets), services.keys.toList(), atStopAt, atStopLane,
        atStopPos, footAt, Int32List.fromList(footTo), Uint16List.fromList(footM), grid);
  }
}

/// Stops by square of about 600 m.
class _Grid {
  static const cell = maxFootM / 111320;
  final Float64List lat, lon;
  final cells = <int, List<int>>{};

  _Grid(this.lat, this.lon) {
    for (var i = 0; i < lat.length; i++) {
      (cells[_key((lat[i] / cell).floor(), (lon[i] / cell).floor())] ??= []).add(i);
    }
  }

  static int _key(int a, int b) => a * 1000003 + b;

  Map<int, double> near(double la, double lo, double radius) {
    final out = <int, double>{}, dLat = radius / 111320, dLon = dLat / math.cos(la * math.pi / 180);
    for (var a = ((la - dLat) / cell).floor(); a <= ((la + dLat) / cell).floor(); a++) {
      for (var b = ((lo - dLon) / cell).floor(); b <= ((lo + dLon) / cell).floor(); b++) {
        for (final i in cells[_key(a, b)] ?? const <int>[]) {
          final m = distanceM(la, lo, lat[i], lon[i]);
          if (m <= radius) out[i] = m;
        }
      }
    }
    return out;
  }
}
