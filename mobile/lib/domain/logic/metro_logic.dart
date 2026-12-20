import 'dart:math' as math;

import '../../core/geo.dart';
import '../../core/ist.dart';
import '../entities/metro.dart';

const stationEntry = Duration(minutes: 3);
const metroChange = Duration(minutes: 4);

/// One scheduled run: first and last station index in its direction's order, and its start in seconds since midnight
/// IST, which can pass 86400.
typedef MetroRun = (int first, int last, int start);

/// The timetable and the sums over it. Direction 0 runs in the order of a line's stations, direction 1 against it.
class MetroNetwork {
  final List<MetroLine> lines;
  final List<MetroStation> stations;

  /// Line key to, per direction, the seconds from the first station to each.
  final Map<String, List<List<int>>> offsets;

  /// Service ("weekday", "holiday"...) to line key to runs per direction.
  final Map<String, Map<String, List<List<MetroRun>>>> runs;

  /// The service of each weekday, Monday first, and the YYYYMMDD days that run the holiday service instead.
  final List<String> services;
  final Set<String> holidays;

  /// [fareMatrix] holds, per pair of [fareStations], an index into [farePrices], or a dot when unknown.
  final List<String> fareStations;
  final List<int> farePrices;
  final String fareMatrix;

  late final _tracks = {for (final l in lines) l.key: _Track(l)};
  late final _byId = {for (final s in stations) s.id: s};

  MetroNetwork({
    required this.lines,
    required this.stations,
    required this.offsets,
    required this.runs,
    required this.services,
    required this.holidays,
    this.fareStations = const [],
    this.farePrices = const [],
    this.fareMatrix = '',
  });

  MetroStation? station(String id) => _byId[id];

  String serviceOn(DateTime t) {
    final d = toIst(t);
    final ymd = '${d.year}${d.month.toString().padLeft(2, '0')}${d.day.toString().padLeft(2, '0')}';
    return holidays.contains(ymd) ? 'holiday' : services[d.weekday - 1];
  }

  /// Runs of the Indian days [from] to [to] days from [now], each with its day's midnight.
  Iterable<(DateTime, MetroRun)> _runs(String line, int dir, DateTime now, int from, int to) sync* {
    for (var shift = from; shift <= to; shift++) {
      final day = istMidnight(now, shift);
      for (final r in runs[serviceOn(day)]?[line]?[dir] ?? const <MetroRun>[]) {
        yield (day, r);
      }
    }
  }

  static DateTime _at(DateTime day, int secs) => day.add(Duration(seconds: secs));

  /// Every train between its first and last station at [now], yesterday's late ones included.
  List<MetroTrain> trainsAt(DateTime now) {
    final out = <MetroTrain>[];
    for (final l in lines) {
      final n = l.stations.length, track = _tracks[l.key]!;
      for (var dir = 0; dir < 2; dir++) {
        final off = offsets[l.key]![dir];
        int index(int j) => dir == 0 ? j : n - 1 - j;
        for (final (day, (first, last, start)) in _runs(l.key, dir, now, -1, 0)) {
          final secs = now.difference(day).inMilliseconds / 1000 - start + off[first];
          if (secs < off[first] || secs > off[last]) continue;
          var j = first;
          while (j < last - 1 && off[j + 1] <= secs) {
            j++;
          }
          final span = off[j + 1] - off[j], f = span > 0 ? (secs - off[j]) / span : 0.0;
          final a = track.stationAt[index(j)], b = track.stationAt[index(j + 1)], at = a + (b - a) * f;
          final p = track.point(at), sign = dir == 0 ? 60 : -60;
          final back = track.point(at - sign), ahead = track.point(at + sign);
          out.add(MetroTrain(
            id: '${l.key}_${dir}_${day.millisecondsSinceEpoch ~/ 1000 + start}_${first}_$last',
            lineName: l.name,
            to: l.stations[index(last)].name,
            lat: p[0],
            lon: p[1],
            dLat: ahead[0] - back[0],
            dLon: ahead[1] - back[1],
            nextIndex: j + 1 - first,
            stops: [
              for (var k = first; k <= last; k++)
                (station: l.stations[index(k)], at: _at(day, start + off[k] - off[first])),
            ],
          ));
        }
      }
    }
    return out;
  }

  /// Null once it has finished.
  MetroTrain? train(String id, DateTime now) => trainsAt(now).where((t) => t.id == id).firstOrNull;

  /// The next [n] trains each way on every line of the station; after the last one, tomorrow's first.
  List<MetroDeparture> departures(String stationId, DateTime now, {int n = 3}) {
    final out = <MetroDeparture>[];
    for (final l in lines) {
      final i = l.stations.indexWhere((s) => s.id == stationId), count = l.stations.length;
      if (i < 0) continue;
      for (var dir = 0; dir < 2; dir++) {
        final j = dir == 0 ? i : count - 1 - i, off = offsets[l.key]![dir];
        if (j == count - 1) continue;
        final times = [
          for (final (day, (first, last, start)) in _runs(l.key, dir, now, -1, 1))
            if (first <= j && last > j) _at(day, start + off[j] - off[first]),
        ]
          ..removeWhere((t) => t.isBefore(now.subtract(const Duration(seconds: 30))))
          ..sort();
        // Short runs are listed next to the full ones, so the same minute can appear twice.
        final minutes = <int>{};
        times.retainWhere((t) => minutes.add(t.millisecondsSinceEpoch ~/ 60000));
        out.add(MetroDeparture(
            lineName: l.name, to: (dir == 0 ? l.stations.last : l.stations.first).name, times: times.take(n).toList()));
      }
    }
    return out;
  }

  MetroLeg? _next(MetroLine l, String from, String to, DateTime ready) {
    final i = l.stations.indexWhere((s) => s.id == from), k = l.stations.indexWhere((s) => s.id == to);
    if (i < 0 || k < 0 || i == k) return null;
    final n = l.stations.length, dir = k > i ? 0 : 1, off = offsets[l.key]![dir];
    final a = dir == 0 ? i : n - 1 - i, b = dir == 0 ? k : n - 1 - k;
    DateTime? dep;
    for (final (day, (first, last, start)) in _runs(l.key, dir, ready, -1, 1)) {
      if (first > a || last < b) continue;
      final t = _at(day, start + off[a] - off[first]);
      if (!t.isBefore(ready) && (dep == null || t.isBefore(dep))) dep = t;
    }
    if (dep == null) return null;
    return MetroLeg(
      lineName: l.name,
      towards: (dir == 0 ? l.stations.last : l.stations.first).name,
      from: l.stations[i],
      to: l.stations[k],
      dep: dep,
      arr: dep.add(Duration(seconds: off[b] - off[a])),
      stops: b - a,
      shape: _tracks[l.key]!.between(i, k),
    );
  }

  /// Ways from one station to another: one line, or two with one change. Each is (line, from, to) per leg.
  Iterable<List<(MetroLine, String, String)>> _paths(String from, String to) sync* {
    if (from == to) return;
    bool on(MetroLine l, String id) => l.stations.any((s) => s.id == id);
    final starts = lines.where((l) => on(l, from)), ends = lines.where((l) => on(l, to)).toList();
    for (final a in starts) {
      if (on(a, to)) yield [(a, from, to)];
      for (final b in ends) {
        if (a.key == b.key) continue;
        for (final s in a.stations) {
          if (s.id != from && s.id != to && on(b, s.id)) yield [(a, from, s.id), (b, s.id, to)];
        }
      }
    }
  }

  /// The earliest arrival for someone reaching the first station at [ready]. Null when it takes two changes.
  MetroTrip? trip(String fromId, String toId, DateTime ready) {
    List<MetroLeg>? best;
    for (final path in _paths(fromId, toId)) {
      final legs = <MetroLeg>[];
      for (final (line, from, to) in path) {
        final leg = _next(line, from, to, legs.isEmpty ? ready.add(stationEntry) : legs.last.arr.add(metroChange));
        if (leg == null) break;
        legs.add(leg);
      }
      if (legs.length < path.length) continue;
      if (best == null || legs.last.arr.isBefore(best.last.arr)) best = legs;
    }
    return best == null ? null : MetroTrip(legs: best, fare: fare(fromId, toId));
  }

  /// Rough seconds between two stations whatever the time, to choose which stations are worth a bus ride.
  int? estimate(String fromId, String toId) {
    int? best;
    for (final path in _paths(fromId, toId)) {
      var t = 300 + (path.length - 1) * metroChange.inSeconds;
      for (final (l, from, to) in path) {
        int at(String id) => offsets[l.key]![0][l.stations.indexWhere((s) => s.id == id)];
        t += (at(to) - at(from)).abs();
      }
      if (best == null || t < best) best = t;
    }
    return best;
  }

  int? fare(String fromId, String toId) {
    final a = fareStations.indexOf(fromId), b = fareStations.indexOf(toId), i = a * fareStations.length + b;
    final p = a < 0 || b < 0 || i >= fareMatrix.length ? null : int.tryParse(fareMatrix[i]);
    return p == null || p >= farePrices.length ? null : farePrices[p];
  }

  /// Nearest first, in a straight line.
  List<({MetroStation station, double metres})> near(double lat, double lon, {double within = 2600}) => [
        for (final s in stations) (station: s, metres: distanceM(lat, lon, s.lat, s.lon)),
      ]
        ..removeWhere((s) => s.metres > within)
        ..sort((a, b) => a.metres.compareTo(b.metres));
}

/// A line's shape measured in metres, with where each station sits along it.
class _Track {
  final List<List<double>> shape;
  final along = <double>[0];
  final stationAt = <double>[];

  _Track(MetroLine l) : shape = l.shape {
    for (var i = 1; i < shape.length; i++) {
      along.add(along.last + distanceM(shape[i - 1][0], shape[i - 1][1], shape[i][0], shape[i][1]));
    }
    for (final s in l.stations) {
      var best = double.infinity, at = 0.0;
      for (var i = 1; i < shape.length; i++) {
        final a = shape[i - 1], dx = shape[i][1] - a[1], dy = shape[i][0] - a[0], sq = dx * dx + dy * dy;
        final t = sq == 0 ? 0.0 : (((s.lon - a[1]) * dx + (s.lat - a[0]) * dy) / sq).clamp(0.0, 1.0);
        final ex = s.lon - a[1] - t * dx, ey = s.lat - a[0] - t * dy, d = math.sqrt(ex * ex + ey * ey);
        if (d < best) {
          best = d;
          at = along[i - 1] + t * (along[i] - along[i - 1]);
        }
      }
      stationAt.add(at);
    }
  }

  List<double> point(double at) {
    final d = at.clamp(0.0, along.last);
    var i = 1;
    while (i < along.length - 1 && along[i] < d) {
      i++;
    }
    final a = shape[i - 1], b = shape[i], span = along[i] - along[i - 1], f = span > 0 ? (d - along[i - 1]) / span : 0.0;
    return [a[0] + (b[0] - a[0]) * f, a[1] + (b[1] - a[1]) * f];
  }

  List<List<double>> between(int from, int to) {
    final a = stationAt[from], b = stationAt[to], lo = math.min(a, b), hi = math.max(a, b);
    final out = [
      point(lo),
      for (var i = 0; i < along.length; i++)
        if (along[i] > lo && along[i] < hi) shape[i],
      point(hi),
    ];
    return a <= b ? out : out.reversed.toList();
  }
}
