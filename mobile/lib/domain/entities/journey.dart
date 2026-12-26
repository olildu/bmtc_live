import '../logic/plan_logic.dart';
import 'hail.dart';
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

  /// No live bus has been seen for it yet, so its times are a guess.
  final bool estimated;
  BusSeg({required this.option, required super.walkBefore, super.dep, super.arr, this.estimated = false})
      : super(fromName: option.ride.board.name, toName: option.ride.alight.name, fromLat: option.ride.board.lat,
          fromLon: option.ride.board.lon, toLat: option.ride.alight.lat, toLon: option.ride.alight.lon); }

class MetroSeg extends JourneySeg { final MetroLeg leg;
  MetroSeg({required this.leg, required super.walkBefore})
      : super(dep: leg.dep, arr: leg.arr, fromName: leg.from.name, toName: leg.to.name, fromLat: leg.from.lat,
          fromLon: leg.from.lon, toLat: leg.to.lat, toLon: leg.to.lon); }

class Journey { final String key; final List<JourneySeg> segs; final int walkStart; final int walkEnd;
  /// Seconds until you have to set off. Null, like [arriveAt], when there is no bus to catch.
  final int? leaveIn; final DateTime? arriveAt;
  /// Null when any part of it is unknown. With [fareAbout] a part of it is a guess.
  final num? fare; final bool fareAbout;

  /// Metres still to go at the end, if this only gets you closer.
  final int? remainingM;

  /// Booked instead of the walk at either end, which then takes as long as this.
  final HailPart? hailStart; final HailPart? hailEnd;
  const Journey({required this.key, required this.segs, required this.walkStart, required this.walkEnd, this.leaveIn,
    this.arriveAt, this.fare, this.fareAbout = false, this.remainingM, this.hailStart, this.hailEnd});

  int get walkSecs => (hailStart == null ? walkStart : 0) + (hailEnd == null ? walkEnd : 0) + segs.skip(1).fold(0, (sum, s) => sum + s.walkBefore);
  String? get fareText => fare == null ? null : '${fareAbout ? 'about ' : ''}₹$fare';
  bool get scheduled => segs.any((s) => s is BusSeg && s.scheduled);
  RideOption? get bus => segs.whereType<BusSeg>().firstOrNull?.option;

  /// The first bus of it that can be tracked now.
  RideOption? get liveBus => segs.whereType<BusSeg>().map((s) => s.option).where((o) => o.bus != null).firstOrNull;

  /// The one to offer to track: a bus you can catch, else a live one that comes too soon.
  RideOption? get trackable => liveBus ?? segs.whereType<BusSeg>().map((s) => s.option).where((o) => o.missed != null).firstOrNull;
  bool get estimated => segs.any((s) => s is BusSeg && s.estimated);
  bool get byMetro => segs.any((s) => s is MetroSeg);
}
