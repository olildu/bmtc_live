import 'dart:typed_data';

import '../../core/walking.dart';
import 'timetable_data.dart';

/// Time to change to a train on top of any walk ([changeSecsAt] is for a bus), to get down to a platform, and between two
/// metro lines.
const changeSecs = 180, metroEntrySecs = 180, metroChangeSecs = 240;

/// Nobody waits longer than this halfway.
const maxChangeWaitSecs = 90 * 60;
const daySecs = 86400;

/// Trips have to end within this: enough for a late night to reach the first buses of the morning.
const horizonSecs = 8 * 3600;
const _never = 1 << 30;

/// Buses the timetable has going faster than this in a straight line are errors in it.
bool plausible(double metres, int secs) => secs > 0 && metres / secs * 3.6 <= 60;

/// One ride: [trip] of [lane] on the day starting at [base], from place [i] to place [j] of the lane. For a metro ride
/// with a change these describe its first train, and only [from], [to], [dep] and [arr] the whole of it.
class Ride {
  int lane, trip, base, i, j, from, to, dep, arr;
  Ride(this.lane, this.trip, this.base, this.i, this.j, this.from, this.to, this.dep, this.arr);
}

/// What one search may use.
class SearchLimits {
  final double accessM, egressM, footM, maxBusM;
  final bool metro;

  /// By number, 1 for the ones to do without.
  final Uint8List? banned;
  const SearchLimits(
      {this.accessM = 1540, this.egressM = 1540, this.footM = maxFootM, this.maxBusM = 1e9, this.metro = true, this.banned});
}

/// Round-based search (RAPTOR): round k finds the earliest arrival everywhere with k rides, from round k - 1. A metro
/// ride counts once even with a change of line.
class Raptor {
  final TimetableData data;
  Raptor(this.data);

  late final _prev = Int32List(data.stops), _prevRec = Int32List(data.stops);
  late final _cur = Int32List(data.stops), _curRec = Int32List(data.stops);
  late final _ride = Int32List(data.stops), _rideRec = Int32List(data.stops), _best = Int32List(data.stops);
  late final _from = Int32List(data.lanes);

  // Rides found so far, [_width] numbers each: those of [Ride] and the ride before it, or -1.
  static const _width = 10;
  var _pool = Int32List(_width * 1 << 14);
  var _rides = 0;

  /// The metro service of yesterday, today and tomorrow, as indexes into the data's.
  List<int> days = const [-2, -2, -2];

  int _add(int lane, int trip, int base, int i, int j, int from, int to, int dep, int arr, int before) {
    final at = _rides * _width;
    if (at + _width > _pool.length) _pool = Int32List(_pool.length * 2)..setAll(0, _pool);
    _pool[at] = lane;
    _pool[at + 1] = trip;
    _pool[at + 2] = base;
    _pool[at + 3] = i;
    _pool[at + 4] = j;
    _pool[at + 5] = from;
    _pool[at + 6] = to;
    _pool[at + 7] = dep;
    _pool[at + 8] = arr;
    _pool[at + 9] = before;
    return _rides++;
  }

  List<Ride> _chain(int rec) {
    final out = <Ride>[];
    for (var r = rec; r >= 0; r = _pool[r * _width + 9]) {
      final p = r * _width;
      out.add(Ride(_pool[p], _pool[p + 1], _pool[p + 2], _pool[p + 3], _pool[p + 4], _pool[p + 5], _pool[p + 6],
          _pool[p + 7], _pool[p + 8]));
    }
    return out.reversed.toList();
  }

  int timeAt(int trip, int base, int pos) => base + data.tripStart[trip] + data.offsets[data.tripOffsets[trip] + pos];
  bool _runs(int lane, int day) => data.laneService[lane] < 0 || data.laneService[lane] == days[day + 1];

  /// The first trip leaving place [pos] of [lane] at [ready] or later, as (trip, base).
  (int, int)? earliest(int lane, int pos, int ready) {
    final first = data.laneTripsAt[lane], end = data.laneTripsAt[lane + 1];
    (int, int)? best;
    var bestDep = _never;
    for (var day = -1; day <= 1; day++) {
      final base = day * daySecs;
      if (!_runs(lane, day) || timeAt(end - 1, base, pos) < ready) continue;
      var lo = first, hi = end - 1;
      while (lo < hi) {
        final mid = (lo + hi) >> 1;
        timeAt(mid, base, pos) < ready ? lo = mid + 1 : hi = mid;
      }
      final dep = timeAt(lo, base, pos);
      if (dep < bestDep) {
        bestDep = dep;
        best = (lo, base);
      }
      if (day == 0) break;
    }
    return best;
  }

  /// The last trip leaving place [i] at [ready] or later and reaching place [j] by [limit].
  (int, int)? latest(int lane, int i, int j, int ready, int limit) {
    final first = data.laneTripsAt[lane], end = data.laneTripsAt[lane + 1];
    for (var day = 1; day >= -1; day--) {
      final base = day * daySecs;
      if (!_runs(lane, day) || timeAt(first, base, j) > limit) continue;
      var lo = first, hi = end - 1;
      while (lo < hi) {
        final mid = (lo + hi + 1) >> 1;
        timeAt(mid, base, j) > limit ? hi = mid - 1 : lo = mid;
      }
      if (timeAt(lo, base, i) >= ready) return (lo, base);
    }
    return null;
  }

  /// Every way found to a stop of [egress], or to any stop when it is null. [slack] keeps those that much later than
  /// the best too.
  List<(List<Ride>, int stop, int arr)> search(Map<int, double> access, Map<int, double>? egress, int start,
      {SearchLimits limits = const SearchLimits(), int maxRides = 3, int slack = 1800}) {
    final d = data, n = d.stops, found = <(int, int, int)>[];
    _rides = 0;
    _best.fillRange(0, n, _never);
    _prev.fillRange(0, n, _never);
    _from.fillRange(0, d.lanes, -1);
    var marked = <int>[];
    access.forEach((s, m) {
      if (m > limits.accessM) return;
      _prev[s] = _best[s] = start + walkSecs(m);
      _prevRec[s] = -1;
      marked.add(s);
    });
    final exit = Int32List(n)..fillRange(0, n, -1);
    egress?.forEach((s, m) {
      if (m <= limits.egressM) exit[s] = walkSecs(m);
    });
    var limit = start + horizonSecs;

    for (var round = 1; round <= maxRides && marked.isNotEmpty; round++) {
      _ride.fillRange(0, n, _never);
      final reached = <int>[], queue = <int>[];
      void arrive(int stop, int at, int rec) {
        if (_ride[stop] == _never) reached.add(stop);
        _ride[stop] = _best[stop] = at;
        _rideRec[stop] = rec;
        if (exit[stop] >= 0 && at + exit[stop] + slack < limit) limit = at + exit[stop] + slack;
      }

      for (final s in marked) {
        for (var x = d.atStopAt[s]; x < d.atStopAt[s + 1]; x++) {
          final lane = d.atStopLane[x], pos = d.atStopPos[x];
          if (_from[lane] < 0) {
            if (limits.banned?[d.numberOf(lane)] == 1) continue;
            queue.add(lane);
            _from[lane] = pos;
          } else if (pos < _from[lane]) {
            _from[lane] = pos;
          }
        }
      }
      for (final lane in queue) {
        final first = d.laneStopsAt[lane], len = d.laneStopsAt[lane + 1] - first, number = d.numberOf(lane);
        var trip = -1, base = 0, at = 0, board = 0, dep = 0, before = -1;
        for (var pos = _from[lane]; pos < len; pos++) {
          final stop = d.laneStops[first + pos];
          if (trip >= 0) {
            final arr = at + d.offsets[d.tripOffsets[trip] + pos];
            if (arr > limit) break;
            if (arr < _best[stop]) {
              final from = d.laneStops[first + board], m = d.metres(from, stop);
              if (m <= limits.maxBusM && plausible(m, arr - dep)) {
                arrive(stop, arr, _add(lane, trip, base, board, pos, from, stop, dep, arr, before));
              }
            }
          }
          if (_prev[stop] == _never || pos == len - 1) continue;
          final ready = _prev[stop] + (round == 1 ? 0 : changeSecsAt(_prev[stop]));
          if (trip >= 0 && ready > at + d.offsets[d.tripOffsets[trip] + pos]) continue;
          final rec = _prevRec[stop];
          if (rec >= 0 && d.numberOf(_pool[rec * _width]) == number) continue;
          final next = earliest(lane, pos, ready);
          if (next == null || (next.$1 == trip && next.$2 == base)) continue;
          final leaves = timeAt(next.$1, next.$2, pos);
          if (leaves > limit) continue;
          (trip, base) = next;
          at = base + d.tripStart[trip];
          board = pos;
          dep = leaves;
          before = rec;
        }
        _from[lane] = -1;
      }

      if (limits.metro && d.stations.isNotEmpty) _metro(limit, arrive);

      // Walks to other stops. Labels of this round become the ones to board from in the next.
      _cur.fillRange(0, n, _never);
      final next = <int>[];
      for (final s in reached) {
        if (exit[s] >= 0) found.add((_rideRec[s], s, _ride[s] + exit[s]));
        if (egress == null) found.add((_rideRec[s], s, _ride[s]));
        next.add(s);
        _cur[s] = _ride[s];
        _curRec[s] = _rideRec[s];
      }
      if (round == maxRides) break;
      for (final s in reached) {
        for (var x = d.footAt[s]; x < d.footAt[s + 1]; x++) {
          if (d.footM[x] > limits.footM) break;
          final to = d.footTo[x], at = _ride[s] + walkSecs(d.footM[x].toDouble());
          if (at >= _best[to] || at > limit) continue;
          if (_cur[to] == _never) next.add(to);
          _cur[to] = _best[to] = at;
          _curRec[to] = _rideRec[s];
        }
      }
      _prev.setAll(0, _cur);
      _prevRec.setAll(0, _curRec);
      marked = next;
    }
    return [
      for (final (rec, stop, arr) in found)
        if (arr <= limit) (_chain(rec), stop, arr),
    ];
  }

  void _metro(int limit, void Function(int stop, int at, int rec) arrive) {
    final d = data, n = d.stations.length;
    var ready = Int32List(n), before = Int32List(n), via = Int32List(n)..fillRange(0, n, -1);
    var any = false;
    for (var s = 0; s < n; s++) {
      final at = _prev[d.busStops + s];
      final rec = before[s] = _prevRec[d.busStops + s];
      final offMetro = at != _never && rec >= 0 && _pool[rec * _width] >= d.firstMetroLane;
      ready[s] = at == _never ? _never : at + (offMetro ? metroChangeSecs : metroEntrySecs);
      any |= at != _never;
    }
    if (!any) return;
    final bestAt = Int32List(n)..fillRange(0, n, _never), bestRec = Int32List(n);
    // The second pass changes line at stations the first one reached.
    for (var pass = 0; pass < 2; pass++) {
      final improved = <int>{};
      for (var lane = d.firstMetroLane; lane < d.lanes; lane++) {
        if (!_runs(lane, -1) && !_runs(lane, 0) && !_runs(lane, 1)) continue;
        final len = d.laneLength(lane);
        var trip = -1, base = 0, board = 0;
        for (var pos = 0; pos < len; pos++) {
          final s = d.stopAt(lane, pos) - d.busStops;
          if (trip >= 0) {
            final arr = timeAt(trip, base, pos);
            if (arr > limit) break;
            if (arr < bestAt[s]) {
              final b = d.stopAt(lane, board) - d.busStops, first = via[b];
              final p = first * _width;
              bestAt[s] = arr;
              bestRec[s] = first < 0
                  ? _add(lane, trip, base, board, pos, d.busStops + b, d.busStops + s, timeAt(trip, base, board), arr, before[b])
                  : _add(_pool[p], _pool[p + 1], _pool[p + 2], _pool[p + 3], _pool[p + 4], _pool[p + 5], d.busStops + s,
                      _pool[p + 7], arr, _pool[p + 9]);
              improved.add(s);
            }
          }
          if (ready[s] == _never || pos == len - 1) continue;
          if (trip >= 0 && ready[s] > timeAt(trip, base, pos)) continue;
          final next = earliest(lane, pos, ready[s]);
          if (next == null || timeAt(next.$1, next.$2, pos) > limit) continue;
          if (trip >= 0 && timeAt(next.$1, next.$2, pos) >= timeAt(trip, base, pos)) continue;
          (trip, base) = next;
          board = pos;
        }
      }
      if (pass == 1) break;
      ready = Int32List(n)..fillRange(0, n, _never);
      for (final s in improved) {
        if (d.stations[s].lines.length < 2) continue;
        ready[s] = bestAt[s] + metroChangeSecs;
        via[s] = bestRec[s];
      }
    }
    for (var s = 0; s < n; s++) {
      if (bestAt[s] < _best[d.busStops + s]) arrive(d.busStops + s, bestAt[s], bestRec[s]);
    }
  }
}
