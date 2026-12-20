import '../../core/geo.dart';
import '../../core/ist.dart';
import '../entities/entities.dart';
import '../entities/timetable.dart';

/// Minutes into the service day, which runs from 03:00 so that trips past midnight come last.
int serviceDay(int minute) => (minute % 1440 - 180 + 1440) % 1440;

int minuteNow(DateTime now) {
  final d = toIst(now);
  return d.hour * 60 + d.minute;
}

/// Once each, in service day order.
List<int> sortTimes(Iterable<int> times) =>
    {for (final t in times) t % 1440}.toList()..sort((a, b) => serviceDay(a).compareTo(serviceDay(b)));

/// Index of the next of [sorted], or -1 when the service day's buses are done.
int nextTime(List<int> sorted, DateTime now) {
  final n = serviceDay(minuteNow(now));
  return sorted.indexWhere((t) => serviceDay(t) >= n);
}

/// The next [n]: after the last bus, the first ones of the next day.
List<int> upcoming(List<int> sorted, DateTime now, int n) {
  final i = nextTime(sorted, now), start = i < 0 ? 0 : i;
  return [...sorted.skip(start), ...sorted.take(start)].take(n).toList();
}

const _commonWords = {'bus', 'stop', 'station', 'stand'};

List<String> _words(String s, bool common) => [
      for (final w in s.toLowerCase().split(RegExp('[^a-z0-9]+')))
        if (w.length > 2 && (common || !_commonWords.contains(w))) w,
    ];

/// Share of the words of [a] found in [b]. Spellings differ ("Hebbal", "Hebbala Bridge"), so a shared start will do.
double _alike(String a, String b, bool common) {
  final x = _words(a, common), y = _words(b, common);
  if (x.isEmpty) return 0;
  bool same(String p, String q) => p == q || (p.length > 3 && q.length > 3 && (p.startsWith(q) || q.startsWith(p)));
  return x.where((w) => y.any((v) => same(w, v))).length / x.length;
}

/// The service of exactly this route number if there is one, towards [to], then the one with most trips.
TimetableService? pickService(List<TimetableService> all, String no, String to) {
  final same = all.where((s) => s.name.toUpperCase() == no.toUpperCase());
  final from = (same.isEmpty ? all : same).toList();
  double score(TimetableService s, bool common) => _alike(to, s.to, common) - _alike(to, s.from, common);
  from.sort((a, b) {
    // "Bus Station" only counts when the rest ties: Kempegowda Bus Station and Kempegowda International Airport.
    for (final common in [false, true]) {
      final by = score(b, common).compareTo(score(a, common));
      if (by != 0) return by;
    }
    return b.trips.compareTo(a.trips);
  });
  return from.firstOrNull;
}

/// The timetable's stop nearest [stop] within 1.5 km, else the first.
int stopIndex(TimetableDay d, Stop? stop) {
  var best = 0, metres = 1500.0;
  if (stop == null) return best;
  for (final (i, s) in d.stops.indexed) {
    final m = distanceM(stop.lat, stop.lon, s.lat, s.lon);
    if (m < metres) (best, metres) = (i, m);
  }
  return best;
}

/// One row per route number and boarding stop, whichever variants run it.
List<BetweenBus> betweenBuses(List<BetweenService> services, DateTime now) {
  final groups = <(String, String), List<BetweenService>>{};
  for (final s in services) {
    (groups[(routeNo(s.name), s.boardStop)] ??= []).add(s);
  }
  return [
    for (final MapEntry(:key, value: list) in groups.entries)
      () {
        final times = sortTimes([for (final s in list) for (final (t, _) in s.trips) t]);
        final rides = [for (final s in list) for (final (_, r) in s.trips) r]..sort();
        return BetweenBus(
          routeNo: key.$1,
          to: list.reduce((a, b) => b.trips.length > a.trips.length ? b : a).alightStop,
          boardStop: key.$2,
          rideMins: rides.isEmpty ? 0 : rides[rides.length ~/ 2],
          next: upcoming(times, now, 4).map(minutesClock).toList(),
          count: times.length,
        );
      }(),
  ];
}
