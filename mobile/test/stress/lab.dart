// Shared helpers of the stress lab: the real timetable, real places, and an independent re-reading of a plan.
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:bmtc_live/core/geo.dart';
import 'package:bmtc_live/core/ist.dart';
import 'package:bmtc_live/data/models/metro_dto.dart';
import 'package:bmtc_live/data/planner/planner_engine.dart';
import 'package:bmtc_live/data/planner/raptor.dart';
import 'package:bmtc_live/data/planner/timetable_data.dart';
import 'package:bmtc_live/domain/entities/metro.dart';
import 'package:bmtc_live/domain/logic/own_planner.dart';

const outDir = String.fromEnvironment('OUT', defaultValue: 'build/stress');

class Lab {
  final MetroNetwork net;
  final TimetableData data;
  final PlannerEngine engine;
  final Raptor raptor;
  Lab._(this.net, this.data, this.engine, this.raptor);

  static Lab? _one;
  static Lab load() => _one ??= () {
        final net = MetroDto.fromJson(jsonDecode(File('assets/metro.json').readAsStringSync()) as Map<String, dynamic>);
        final data = TimetableData.fromGzip(File('assets/timetable.json.gz').readAsBytesSync(), net);
        return Lab._(net, data, PlannerEngine(data, net), Raptor(data));
      }();

  late DateTime day;

  /// Sets the day of [at] for [secs], [time] and the timetable lookups. Returns [at] in seconds since its midnight.
  int begin(DateTime at) {
    day = istMidnight(at);
    raptor.days = [for (final d in [-1, 0, 1]) data.metroServices.indexOf(net.serviceOn(istMidnight(at, d)))];
    return secs(at);
  }

  int secs(DateTime t) => (t.difference(day).inMilliseconds / 1000).round();
  DateTime time(int s) => day.add(Duration(seconds: s));

  /// Stops with at least [minLanes] bus lanes, so that places are where buses go.
  late final busy = [
    for (var s = 0; s < data.busStops; s++)
      if (data.atStopAt[s + 1] - data.atStopAt[s] >= 4) s,
  ];

  /// Seeded pairs of places 2 to 28 km apart, each some metres off a real stop, like a door near it.
  List<(PlannerPoint, PlannerPoint)> pairs(int n, int seed) {
    final r = math.Random(seed), out = <(PlannerPoint, PlannerPoint)>[];
    PlannerPoint door(int s) {
      final d = 60 + r.nextDouble() * 440, a = r.nextDouble() * 2 * math.pi;
      return (lat: data.lat[s] + d * math.sin(a) / 111320, lon: data.lon[s] + d * math.cos(a) / (111320 * math.cos(data.lat[s] * math.pi / 180)));
    }

    while (out.length < n) {
      final a = busy[r.nextInt(busy.length)], b = busy[r.nextInt(busy.length)], m = data.metres(a, b);
      if (m < 2000 || m > 28000) continue;
      out.add((door(a), door(b)));
    }
    return out;
  }

  /// The lanes of the given route numbers that call near [board] and later near [alight], with the places in the lane.
  List<(int lane, int i, int j)> lanesBetween(Set<String> numbers, int board, int alight, {double within = 150}) {
    final on = <int, List<int>>{}, out = <(int, int, int)>[];
    for (final s in data.near(data.lat[board], data.lon[board], within).keys) {
      if (s >= data.busStops) continue;
      for (var x = data.atStopAt[s]; x < data.atStopAt[s + 1]; x++) {
        if (numbers.contains(data.numbers[data.numberOf(data.atStopLane[x])])) (on[data.atStopLane[x]] ??= []).add(data.atStopPos[x]);
      }
    }
    final offStops = {for (final s in data.near(data.lat[alight], data.lon[alight], within).keys) s};
    on.forEach((lane, is_) {
      for (final i in is_) {
        for (var j = i + 1; j < data.laneLength(lane); j++) {
          if (offStops.contains(data.stopAt(lane, j))) {
            out.add((lane, i, j));
            break;
          }
        }
      }
    });
    return out;
  }

  /// The first bus leaving at [ready] or later, as (dep, arr) in seconds of the day. Earliest arrival wins.
  (int, int)? nextBus(List<(int, int, int)> lanes, int ready) {
    (int, int)? best;
    for (final (lane, i, j) in lanes) {
      final t = raptor.earliest(lane, i, ready);
      if (t == null) continue;
      final dep = raptor.timeAt(t.$1, t.$2, i), arr = raptor.timeAt(t.$1, t.$2, j);
      if (arr <= dep) continue;
      if (best == null || arr < best.$2) best = (dep, arr);
    }
    return best;
  }

  /// Is there a trip in the timetable that leaves [board] at [dep] and is at [alight] at [arr] under this route name?
  bool busExists(String route, int board, int alight, int dep, int arr) {
    for (var x = data.atStopAt[board]; x < data.atStopAt[board + 1]; x++) {
      final lane = data.atStopLane[x], i = data.atStopPos[x];
      if (data.routes[data.laneRoute[lane]] != route) continue;
      for (var j = i + 1; j < data.laneLength(lane); j++) {
        if (data.stopAt(lane, j) != alight) continue;
        for (var trip = data.laneTripsAt[lane]; trip < data.laneTripsAt[lane + 1]; trip++) {
          for (final base in const [-daySecs, 0, daySecs]) {
            if (raptor.timeAt(trip, base, i) == dep && raptor.timeAt(trip, base, j) == arr) return true;
          }
        }
      }
    }
    return false;
  }
}

double metresBetween(double lat1, double lon1, double lat2, double lon2) => distanceM(lat1, lon1, lat2, lon2);

/// Quantile of a sorted list.
double q(List<num> sorted, double p) => sorted.isEmpty ? double.nan : sorted[((sorted.length - 1) * p).round()].toDouble();

String pct(num a, num b) => b == 0 ? '-' : '${(100 * a / b).toStringAsFixed(1)}%';

/// Standard normal, seeded.
double gauss(math.Random r) {
  final u = math.max(1e-12, r.nextDouble()), v = r.nextDouble();
  return math.sqrt(-2 * math.log(u)) * math.cos(2 * math.pi * v);
}

void writeOut(String name, Object json, {bool compact = false}) {
  Directory(outDir).createSync(recursive: true);
  File('$outDir/$name').writeAsStringSync(compact ? jsonEncode(json) : const JsonEncoder.withIndent(' ').convert(json));
}
