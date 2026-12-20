import '../logic/plan_logic.dart';
import 'metro.dart';

/// One ride of a journey. [dep] and [arr] are null while there is no bus to catch.
sealed class JourneySeg {
  /// Seconds on foot before it; on the first one this is the journey's [Journey.walkStart].
  final int walkBefore; final DateTime? dep; final DateTime? arr;
  final String fromName; final String toName; final double fromLat; final double fromLon; final double toLat; final double toLon;
  const JourneySeg({required this.walkBefore, this.dep, this.arr, required this.fromName, required this.toName,
    required this.fromLat, required this.fromLon, required this.toLat, required this.toLon}); }

class BusSeg extends JourneySeg { final RideOption option;
  /// Its times come from the timetable: there is no live bus to track.
  bool get scheduled => option.scheduled;
  BusSeg({required this.option, required super.walkBefore, super.dep, super.arr})
      : super(fromName: option.ride.board.name, toName: option.ride.alight.name, fromLat: option.ride.board.lat,
          fromLon: option.ride.board.lon, toLat: option.ride.alight.lat, toLon: option.ride.alight.lon); }

class MetroSeg extends JourneySeg { final MetroLeg leg;
  MetroSeg({required this.leg, required super.walkBefore})
      : super(dep: leg.dep, arr: leg.arr, fromName: leg.from.name, toName: leg.to.name, fromLat: leg.from.lat,
          fromLon: leg.from.lon, toLat: leg.to.lat, toLon: leg.to.lon); }

class Journey { final String key; final List<JourneySeg> segs; final int walkStart; final int walkEnd;
  /// Seconds until you have to set off. Null, like [arriveAt], when there is no bus to catch.
  final int? leaveIn; final DateTime? arriveAt;
  /// Null when any part of it is unknown.
  final num? fare;
  const Journey({required this.key, required this.segs, required this.walkStart, required this.walkEnd, this.leaveIn,
    this.arriveAt, this.fare});

  int get walkSecs => walkStart + walkEnd + segs.skip(1).fold(0, (sum, s) => sum + s.walkBefore);
  bool get scheduled => segs.any((s) => s is BusSeg && s.scheduled);
  RideOption? get bus => segs.whereType<BusSeg>().firstOrNull?.option;
}
