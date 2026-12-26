import 'dart:math' as math;
import 'dart:typed_data';

import '../../core/walking.dart';
import '../../core/geo.dart';
import '../../core/ist.dart';
import '../../domain/entities/hail.dart';
import '../../domain/entities/metro.dart';
import '../../domain/logic/own_planner.dart';
import 'raptor.dart';
import 'timetable_data.dart';

/// Answers questions from [TimetableData] on the calling thread. OwnPlannerImpl keeps one in an isolate.
class PlannerEngine {
  final TimetableData data;
  final MetroNetwork? metro;
  PlannerEngine(this.data, this.metro);

  static const _nearM = 1540.0, _samePlaceM = 150.0, _changeCost = 360, _walkCost = 0.9;
  late final _raptor = Raptor(data);
  late DateTime _day;

  int _begin(DateTime at) {
    _day = istMidnight(at);
    _raptor.days = [
      for (final d in [-1, 0, 1]) metro == null ? -2 : data.metroServices.indexOf(metro!.serviceOn(istMidnight(at, d))),
    ];
    return (at.difference(_day).inMilliseconds / 1000).ceil();
  }

  DateTime _time(int secs) => _day.add(Duration(seconds: secs));

  List<PlannerTrip> plan(PlannerPoint from, PlannerPoint to, DateTime at, {int max = 25, int maxRides = 3}) {
    final start = _begin(at), access = data.near(from.lat, from.lon, _nearM), egress = data.near(to.lat, to.lon, _nearM);
    final straight = distanceM(from.lat, from.lon, to.lat, to.lon);
    if (access.isEmpty || maxRides < 1 || max < 1) return const [];

    final best = <String, _Way>{};
    List<_Way> keep(Iterable<List<Ride>> found) {
      final fresh = <String, _Way>{};
      for (final rides in found) {
        final way = _polish(rides, access, egress, start), old = fresh[way.key];
        if (old == null || way.score < old.score) fresh[way.key] = way;
      }
      fresh.forEach((k, w) {
        if (best[k] == null || w.score < best[k]!.score) best[k] = w;
      });
      return fresh.values.toList()..sort((a, b) => a.score.compareTo(b.score));
    }

    if (egress.isNotEmpty) {
      List<_Way> run(SearchLimits limits) {
        // Many stops near the end give the same rides: the best of each is enough.
        final found = <String, (List<Ride>, double)>{};
        for (final (rides, stop, arr) in _raptor.search(access, egress, start, limits: limits, maxRides: maxRides)) {
          final key = _keyOf(rides), cost = arr + walkSecs(egress[stop]!) * _walkCost, old = found[key];
          if (old == null || cost < old.$2) found[key] = (rides, cost);
        }
        final sorted = found.values.toList()..sort((a, b) => a.$2.compareTo(b.$2));
        return keep(sorted.take(40).map((f) => f.$1));
      }

      keep(_directRides(access, egress, start, 1000, 1000).where((r) => r.single.arr <= start + horizonSecs));
      final wide = run(const SearchLimits());
      run(const SearchLimits(accessM: 500, egressM: 500, footM: 250));
      if (metro != null) {
        run(const SearchLimits(accessM: 900, egressM: 900, metro: false));
        run(const SearchLimits(accessM: 1000, egressM: 1000, maxBusM: 6000));
      }
      // Then without the buses that carried the best ones, for other corridors.
      final banned = Uint8List(data.numbers.length);
      var last = wide;
      for (var i = 0; i < 5; i++) {
        var more = false;
        for (final w in last.take(3)) {
          final main = w.rides.where((r) => r.lane < data.firstMetroLane).fold<Ride?>(
              null, (a, b) => a == null || data.metres(b.from, b.to) > data.metres(a.from, a.to) ? b : a);
          if (main == null || banned[data.numberOf(main.lane)] == 1) continue;
          banned[data.numberOf(main.lane)] = 1;
          more = true;
        }
        if (!more) break;
        last = run(SearchLimits(accessM: 1000, egressM: 1000, footM: 400, banned: banned));
        if (last.isEmpty) break;
      }
    }

    final ways = _choose(best.values.where((w) => w.walkM < straight * walkDetour && w.wait <= maxChangeWaitSecs).toList(), start, max);
    if (ways.isNotEmpty) return [for (final w in ways) _trip(w, null)];
    return _closer(access, to, straight, start, maxRides, math.min(max, 5));
  }

  /// A rupee is worth this many seconds when choosing between rides: 5 rupees a minute.
  static const _rupee = 12, _hailShare = .7, _shortHailM = 3000.0, _hailDueSecs = 5400;

  /// 15 minutes on foot: a bike beside a bus that also stops this near the door only saves that walk.
  static const _easyWalkM = 925.0;

  /// Rupees, about, for choosing only.
  static const _metroFare = 30;

  /// The search takes a bike or auto as a walk that takes as long. Each end is tried with short rides and with long ones.
  /// Only when that finds nothing are bikes tried that merely save an easy walk.
  List<PlannerTrip> withHail(PlannerPoint from, PlannerPoint to, DateTime at, HailKind kind) {
    final good = _withHail(from, to, at, kind, _easyWalkM);
    return good.isNotEmpty ? good : _withHail(from, to, at, kind, 0);
  }

  List<PlannerTrip> _withHail(PlannerPoint from, PlannerPoint to, DateTime at, HailKind kind, double easyM) {
    final start = _begin(at), whole = distanceM(from.lat, from.lon, to.lat, to.lon) * hailDetour;
    double asWalk(int secs) => (secs - .5) * walkPace / (walkDetour * 60);
    final out = <String, PlannerTrip>{};
    void add(_Way way, HailPart part, bool first) {
      final t = _trip(way, null);
      out['$first${way.key}'] ??= PlannerTrip(
          legs: t.legs, arriveAt: t.arriveAt, walkM: t.walkM, hailStart: first ? part : null, hailEnd: first ? null : part);
    }

    for (final first in const [true, false]) {
      final door = first ? from : to, booked = first ? at : at.add(const Duration(minutes: 30));
      final onFoot = first ? data.near(to.lat, to.lon, _nearM) : data.near(from.lat, from.lon, _nearM);
      if (onFoot.isEmpty) continue;
      for (final most in const [_shortHailM, hailMaxM]) {
        final reach = math.min(most, whole * _hailShare);
        if (reach < hailMinM) continue;
        final parts = <int, HailPart>{}, rides = <int, double>{};
        data.near(door.lat, door.lon, reach / hailDetour).forEach((s, m) {
          if (m * hailDetour < hailMinM) return;
          final p = HailPart.over(kind, m, booked, careful: first);
          if (easyM > 0 && p.secs + 180 >= walkSecs(m)) return;
          parts[s] = p;
          rides[s] = asWalk(p.secs);
        });
        if (rides.isEmpty) continue;
        final access = first ? rides : onFoot, egress = first ? onFoot : rides;
        final nearDoor = easyM > 0 ? data.near(door.lat, door.lon, easyM) : const <int, double>{};
        bool walkable(List<Ride> rides) {
          final r = first ? rides.first : rides.last;
          for (var p = first ? 0 : r.j + 1; p < (first ? r.i : data.laneLength(r.lane)); p++) {
            if (nearDoor.containsKey(data.stopAt(r.lane, p))) return true;
          }
          return false;
        }

        int fares(List<Ride> rides) => rides.fold(0, (sum, r) => sum + (r.lane < data.firstMetroLane ? _fare(r).$1 ?? 0 : _metroFare));
        final found = <(List<Ride>, int)>[];
        for (final (r, stop, arr) in _raptor.search(access, egress, start, limits: const SearchLimits(accessM: 1e9, egressM: 1e9))) {
          if ([for (var n = 1; n < r.length; n++) r[n].dep - r[n - 1].arr].any((w) => w > maxChangeWaitSecs)) continue;
          if (walkable(r)) continue;
          found.add((r, arr + (r.length - 1) * _changeCost + (parts[first ? r.first.from : stop]!.fare + fares(r)) * _rupee));
        }
        found.sort((a, b) => a.$2.compareTo(b.$2));
        // Polishing can move the stop back to one near the door: then the next best.
        for (final pick in found.take(6)) {
          final way = _polish(pick.$1, access, egress, start), part = parts[first ? way.rides.first.from : way.rides.last.to];
          if (part == null || way.wait > maxChangeWaitSecs || walkable(way.rides)) continue;
          add(way, part, first);
          break;
        }
        if (most < hailMaxM) continue;
        // The best on paper may not be running. So every bus that goes there without a change, for whichever is live.
        int cost(Ride r) => r.arr + (parts[first ? r.from : r.to]!.fare + fares([r])) * _rupee;
        final direct = [
          for (final [r] in _directRides(access, egress, start, double.infinity, double.infinity))
            if (r.dep <= start + _hailDueSecs && !walkable([r])) r,
        ]..sort((a, b) => cost(a).compareTo(cost(b)));
        for (final r in direct.take(first ? 8 : 3)) {
          final way = _polish([r], access, egress, start), part = parts[first ? way.rides.first.from : way.rides.last.to];
          if (part != null && !walkable(way.rides)) add(way, part, first);
        }
      }
    }
    return out.values.toList();
  }

  List<_Way> _choose(List<_Way> all, int start, int max) {
    if (all.isEmpty) return all;
    all.sort((a, b) => a.score.compareTo(b.score));
    final soonest = all.map((w) => w.arr).reduce(math.min), spare = math.max(1800, (soonest - start) ~/ 2);
    final out = <_Way>[], corridors = <String, int>{}, mains = <int, int>{}, named = <int>{};
    var direct = 0;
    for (final w in all) {
      final n = w.rides.length, train = w.rides.any((r) => r.lane >= data.firstMetroLane);
      // One bus without a change is worth waiting for.
      if (w.arr > soonest + (n == 1 ? math.max(spare, 3600) : spare)) continue;
      // A change has to save time or walking. The metro may take a little longer than a bus: it is never in traffic.
      bool noBetter(_Way o) {
        final late = train && o.rides.every((r) => r.lane < data.firstMetroLane) ? -600 : 240;
        return o.rides.length < n && o.arr <= w.arr + late && o.walkM <= w.walkM + 300;
      }

      if (all.any(noBetter)) continue;
      final main = w.rides.reduce((a, b) => data.metres(b.from, b.to) > data.metres(a.from, a.to) ? b : a);
      final number = data.numberOf(main.lane), metroMain = main.lane >= data.firstMetroLane;
      bool beaten(_Way o) => o.rides.length <= n && o.arr <= w.arr && o.walkM <= w.walkM && o.changes == w.changes;
      if ((n > 1 || metroMain) && out.any(beaten)) continue;
      if (n > 1 && (corridors[w.changes] ?? 0) >= 3) continue;
      if (n > 1 && (mains[number] ?? 0) >= (metroMain ? 8 : 4)) continue;
      if (n == 1 && !metroMain) {
        // Not those already named as alternatives of a listed bus.
        if (direct >= 6 || named.contains(number)) continue;
        named.addAll(_alternativeNumbers(main).keys);
        direct++;
      }
      corridors[w.changes] = (corridors[w.changes] ?? 0) + 1;
      mains[number] = (mains[number] ?? 0) + 1;
      out.add(w);
      if (out.length == max) break;
    }
    return out;
  }

  /// Nothing goes all the way: the rides that end nearest to it.
  List<PlannerTrip> _closer(Map<int, double> access, PlannerPoint to, double straight, int start, int maxRides, int max) {
    double left(int s) => distanceM(data.lat[s], data.lon[s], to.lat, to.lon);
    final found = _raptor.search(access, null, start, maxRides: maxRides).where((f) => left(f.$2) < straight * 0.7).toList()
      ..sort((a, b) => left(a.$2).compareTo(left(b.$2)));
    final seen = <String>{}, out = <PlannerTrip>[];
    for (final (rides, stop, _) in found) {
      if (out.length == max) break;
      if (!seen.add(_keyOf(rides))) continue;
      final way = _polish(rides, access, null, start);
      if (way.wait <= maxChangeWaitSecs) out.add(_trip(way, left(stop).round()));
    }
    return out;
  }

  String _keyOf(List<Ride> rides) => [
        for (final r in rides)
          r.lane >= data.firstMetroLane ? 'M${r.from}>${r.to}' : data.numbers[data.numberOf(r.lane)],
      ].join('|');

  /// Same rides, better places to get on, change and get off: the search takes the first that works.
  _Way _polish(List<Ride> rides, Map<int, double> access, Map<int, double>? egress, int start) {
    final d = data, r = _raptor, bus = [for (final x in rides) x.lane < d.firstMetroLane];
    bool ok(Ride x, int i, int j) =>
        i < j && plausible(d.metres(d.stopAt(x.lane, i), d.stopAt(x.lane, j)), r.timeAt(x.trip, x.base, j) - r.timeAt(x.trip, x.base, i));
    void set(Ride x, int i, int j) {
      x
        ..i = i
        ..j = j
        ..from = d.stopAt(x.lane, i)
        ..to = d.stopAt(x.lane, j)
        ..dep = r.timeAt(x.trip, x.base, i)
        ..arr = r.timeAt(x.trip, x.base, j);
    }

    for (var n = 0; n + 1 < rides.length; n++) {
      final a = rides[n], b = rides[n + 1];
      var best = d.metres(a.to, b.from) * walkDetour - math.min(b.dep - a.arr, 600) * 0.1, bestJ = a.j, bestI = b.i;
      final lat0 = a.from;
      for (var j = bus[n] ? a.i + 1 : a.j; j < (bus[n] ? d.laneLength(a.lane) : a.j + 1); j++) {
        final off = bus[n] ? d.stopAt(a.lane, j) : a.to, arr = bus[n] ? r.timeAt(a.trip, a.base, j) : a.arr;
        if (arr + changeSecs > b.arr) break;
        if (bus[n] && !ok(a, a.i, j)) continue;
        for (var i = bus[n + 1] ? 0 : b.i; i < (bus[n + 1] ? b.j : b.i + 1); i++) {
          final on = bus[n + 1] ? d.stopAt(b.lane, i) : b.from;
          final dy = (d.lat[on] - d.lat[off]).abs() * 111320;
          if (dy > maxFootM) continue;
          final m = d.metres(off, on), dep = bus[n + 1] ? r.timeAt(b.trip, b.base, i) : b.dep;
          final there = arr + walkSecs(m);
          if (m > maxFootM || dep - there < (bus[n + 1] ? changeSecsAt(there) : changeSecs) || on == lat0) continue;
          final cost = m * walkDetour - math.min(dep - arr, 600) * 0.1;
          if (cost < best - 1 && (!bus[n + 1] || ok(b, i, b.j))) {
            best = cost;
            bestJ = j;
            bestI = i;
          }
        }
      }
      if (bus[n]) set(a, a.i, bestJ);
      if (bus[n + 1]) set(b, bestI, b.j);
    }

    // Leave as late as still catches the rest: less waiting on the way.
    for (var n = rides.length - 2; n >= 0; n--) {
      if (!bus[n]) continue;
      final x = rides[n], next = rides[n + 1];
      final ready = n == 0
          ? start + walkSecs(access[x.from] ?? _nearM)
          : _changed(rides[n - 1].arr + walkSecs(d.metres(rides[n - 1].to, x.from)));
      final spare = bus[n + 1] ? changeSecsAt(next.dep) : changeSecs;
      final later = r.latest(x.lane, x.i, x.j, ready, next.dep - spare - walkSecs(d.metres(x.to, next.from)));
      if (later == null || r.timeAt(later.$1, later.$2, x.i) <= x.dep) continue;
      final (trip, base) = later;
      if (!plausible(d.metres(x.from, x.to), r.timeAt(trip, base, x.j) - r.timeAt(trip, base, x.i))) continue;
      x
        ..trip = trip
        ..base = base;
      set(x, x.i, x.j);
    }

    if (bus.first) {
      final x = rides.first;
      var best = double.infinity, bestI = x.i;
      for (var i = 0; i < x.j; i++) {
        final m = access[d.stopAt(x.lane, i)];
        if (m == null) continue;
        final dep = r.timeAt(x.trip, x.base, i), cost = walkSecs(m) + (x.arr - dep) * 0.1;
        if (cost < best && start + walkSecs(m) <= dep && ok(x, i, x.j)) {
          best = cost;
          bestI = i;
        }
      }
      set(x, bestI, x.j);
    }
    if (bus.last && egress != null) {
      final x = rides.last;
      var best = double.infinity, bestJ = x.j;
      for (var j = x.i + 1; j < d.laneLength(x.lane); j++) {
        final m = egress[d.stopAt(x.lane, j)];
        if (m == null) continue;
        final cost = r.timeAt(x.trip, x.base, j) + walkSecs(m) * 1.5;
        if (cost < best && ok(x, x.i, j)) {
          best = cost;
          bestJ = j;
        }
      }
      set(x, x.i, bestJ);
    }

    var straight = access[rides.first.from] ?? 0.0;
    for (var n = 0; n + 1 < rides.length; n++) {
      straight += d.metres(rides[n].to, rides[n + 1].from);
    }
    final out = egress?[rides.last.to] ?? 0.0, arr = rides.last.arr + walkSecs(out);
    straight += out;
    String cell(int s) => '${(d.lat[s] * 200).round()},${(d.lon[s] * 200).round()}';
    return _Way(
      rides,
      key: _keyOf(rides),
      changes: [for (var n = 0; n + 1 < rides.length; n++) '${bus[n]}${cell(rides[n].to)}', '${bus.last}'].join('|'),
      arr: arr,
      walkM: (straight * walkDetour).round(),
      score: arr + (rides.length - 1) * _changeCost + walkSecs(straight) * _walkCost,
    );
  }

  static int _changed(int there) => there + changeSecsAt(there);

  /// Per bus number, the lane places nearest both ends, and its first trip from [start] on.
  List<List<Ride>> _directRides(Map<int, double> access, Map<int, double> egress, int start, double boardM, double alightM) {
    final d = data, r = _raptor, best = <int, (Ride, double)>{};
    final on = _places(access, boardM), off = _places(egress, alightM);
    on.forEach((lane, boards) {
      final alights = off[lane];
      if (alights == null) return;
      Ride? pick;
      var pickCost = double.infinity;
      for (final (i, mi) in boards) {
        for (final (j, mj) in alights) {
          if (j <= i || mi + mj >= pickCost) continue;
          final trip = r.earliest(lane, i, start + walkSecs(mi));
          if (trip == null) continue;
          final from = d.stopAt(lane, i), to = d.stopAt(lane, j);
          final dep = r.timeAt(trip.$1, trip.$2, i), arr = r.timeAt(trip.$1, trip.$2, j);
          if (!plausible(d.metres(from, to), arr - dep)) continue;
          pickCost = mi + mj;
          pick = Ride(lane, trip.$1, trip.$2, i, j, from, to, dep, arr);
        }
      }
      if (pick == null) return;
      final cost = pick.arr + pickCost, no = d.numberOf(lane);
      if (best[no] == null || cost < best[no]!.$2) best[no] = (pick, cost);
    });
    return [for (final (ride, _) in best.values) [ride]];
  }

  /// Bus lanes calling at [near] within [radius], each with its places there and how far they are.
  Map<int, List<(int, double)>> _places(Map<int, double> near, double radius) {
    final out = <int, List<(int, double)>>{};
    near.forEach((s, m) {
      if (m > radius) return;
      for (var x = data.atStopAt[s]; x < data.atStopAt[s + 1]; x++) {
        (out[data.atStopLane[x]] ??= []).add((data.atStopPos[x], m));
      }
    });
    return out;
  }

  List<PlannerBus> direct(PlannerPoint from, PlannerPoint to, DateTime at) {
    final start = _begin(at);
    final rides = _directRides(data.near(from.lat, from.lon, 800), data.near(to.lat, to.lon, 1200), start, 800, 1200);
    return [for (final [r] in rides) _bus(r)]..sort((a, b) => a.dep.compareTo(b.dep));
  }

  PlannerStop _stop(int s) => PlannerStop(s, data.stopNames[s], data.lat[s], data.lon[s]);

  /// BMTC's price on this route, else what others of its class mostly charge between the same stops, else a guess.
  (int?, bool) _fare(Ride r) {
    final d = data;
    if (d.fareOn(r.lane, r.i, r.j) case final own?) return (own, false);
    final sameRoute = <int, int>{}, sameClass = <int, int>{};
    for (var x = d.atStopAt[r.from]; x < d.atStopAt[r.from + 1]; x++) {
      final lane = d.atStopLane[x], i = d.atStopPos[x];
      if (d.laneFares[lane] < 0 || d.laneClass[lane] != d.laneClass[r.lane]) continue;
      for (var j = i + 1; j < d.laneLength(lane); j++) {
        if (d.stopAt(lane, j) != r.to) continue;
        if (d.fareOn(lane, i, j) case final fare?) {
          sameClass[fare] = (sameClass[fare] ?? 0) + 1;
          if (d.laneRoute[lane] == d.laneRoute[r.lane]) sameRoute[fare] = (sameRoute[fare] ?? 0) + 1;
        }
        break;
      }
    }
    final known = sameRoute.isNotEmpty ? sameRoute : sameClass;
    if (known.isNotEmpty) return (known.entries.reduce((a, b) => b.value > a.value ? b : a).key, false);
    final perKm = d.perKm[d.laneClass[r.lane]];
    if (perKm == null || perKm.isEmpty) return (null, false);
    var m = 0.0;
    for (var k = r.i; k < r.j; k++) {
      m += d.metres(d.stopAt(r.lane, k), d.stopAt(r.lane, k + 1));
    }
    return (perKm[((m / 1000).ceil() - 1).clamp(0, perKm.length - 1)], true);
  }

  PlannerBus _bus(Ride r) {
    final (fare, about) = _fare(r);
    return PlannerBus(
        route: data.routes[data.laneRoute[r.lane]],
        headsign: data.headsigns[data.laneHead[r.lane]],
        board: _stop(r.from),
        alight: _stop(r.to),
        stops: r.j - r.i,
        alternatives: _alternatives(r),
        fare: fare,
        fareAbout: about,
        dep: _time(r.dep),
        arr: _time(r.arr),
      );
  }

  /// Other numbers between the same places that take about as long, most trips a day first.
  List<String> _alternatives(Ride r) => [for (final route in _alternativeNumbers(r).values) data.routes[route]];

  /// By number, the busiest route name of it.
  Map<int, int> _alternativeNumbers(Ride r) {
    final d = data, off = _places(d.near(d.lat[r.to], d.lon[r.to], _samePlaceM), _samePlaceM);
    final trips = <int, int>{}, name = <int, (int, int)>{};
    _places(d.near(d.lat[r.from], d.lon[r.from], _samePlaceM), _samePlaceM).forEach((lane, boards) {
      final alights = off[lane], no = d.numberOf(lane);
      if (alights == null || no == d.numberOf(r.lane)) return;
      final trip = d.laneTripsAt[lane], count = d.laneTripsAt[lane + 1] - trip;
      final fits = boards.any((b) => alights.any((a) {
            if (a.$1 <= b.$1) return false;
            final secs = _raptor.timeAt(trip, 0, a.$1) - _raptor.timeAt(trip, 0, b.$1);
            return secs <= (r.arr - r.dep) * 1.4 + 300 && plausible(d.metres(r.from, r.to), secs);
          }));
      if (!fits) return;
      trips[no] = (trips[no] ?? 0) + count;
      if (count > (name[no]?.$1 ?? 0)) name[no] = (count, d.laneRoute[lane]);
    });
    final order = trips.keys.toList()..sort((a, b) => trips[b]!.compareTo(trips[a]!));
    return {for (final no in order) no: name[no]!.$2};
  }

  PlannerTrip _trip(_Way w, int? remainingM) => PlannerTrip(
        legs: [
          for (final r in w.rides)
            r.lane < data.firstMetroLane
                ? _bus(r)
                : PlannerMetro(
                    from: data.stations[r.from - data.busStops],
                    to: data.stations[r.to - data.busStops],
                    dep: _time(r.dep),
                    arr: _time(r.arr)),
        ],
        arriveAt: _time(w.arr),
        walkM: w.walkM,
        remainingM: remainingM,
      );
}

/// A finished candidate. [key] names its rides, [changes] where it changes; [score] is in seconds, less is better.
class _Way {
  final List<Ride> rides;
  final String key, changes;
  final int arr, walkM;
  final double score;

  /// The longest gap between two rides.
  int get wait => [0, for (var n = 1; n < rides.length; n++) rides[n].dep - rides[n - 1].arr].reduce(math.max);
  const _Way(this.rides, {required this.key, required this.changes, required this.arr, required this.walkM, required this.score});
}
