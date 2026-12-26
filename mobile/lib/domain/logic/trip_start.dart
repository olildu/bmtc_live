import '../../core/geo.dart';
import '../entities/entities.dart';
import '../entities/journey.dart';
import '../entities/live_trip.dart';

const _sameStopMetres = 200.0;

bool _sameStop(Stop a, Stop b) => distanceM(a.lat, a.lon, b.lat, b.lon) <= _sameStopMetres;

/// What to follow when [j] is started. [others] are the other ways that were found: their buses between the same two
/// stops can do the leg as well. Null when there is nothing to ride.
TripStart? tripStartOf(Journey j, Place from, Place to, {List<Journey> others = const []}) {
  if (j.segs.isEmpty) return null;
  final rides = [
    for (final o in others)
      for (final g in o.segs)
        if (g is BusSeg) g.option.ride,
  ];
  List<Ride> options(Ride planned) {
    final seen = {planned.routeNo};
    return [
      planned,
      for (final r in rides)
        if (_sameStop(r.board, planned.board) && _sameStop(r.alight, planned.alight) && seen.add(r.routeNo)) r,
    ];
  }

  return TripStart(
    from: from,
    to: to,
    legs: [
      for (final g in j.segs)
        switch (g) {
          BusSeg(:final option) => TripBusLeg(
              options: options(option.ride), dep: g.dep, arr: g.arr, vehicleKey: option.bus?.vehicleKey, walkBefore: g.walkBefore),
          MetroSeg(:final leg) => TripMetroLeg(leg, walkBefore: g.walkBefore),
        },
    ],
    walkEnd: j.walkEnd,
    arriveAt: j.arriveAt,
    remainingM: j.remainingM,
    hailStart: j.hailStart,
    hailEnd: j.hailEnd,
  );
}
