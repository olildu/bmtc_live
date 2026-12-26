class Stop { final String id; final String name; final double lat; final double lon;
  const Stop({required this.id, required this.name, required this.lat, required this.lon}); }

class RouteSummary { final String id; final String name; final String from; final String to;
  const RouteSummary({required this.id, required this.name, required this.from, required this.to}); }

class RouteInfo { final String id; final String name; final String from; final String to;
  final List<String> tags; final List<List<double>> shape; final List<Stop> stops;
  const RouteInfo({required this.id, required this.name, required this.from, required this.to,
    required this.tags, required this.shape, required this.stops}); }

class NearbyRoute { final String routeId; final String name; final String headsign; final List<String> tags; final Stop boardStop;
  const NearbyRoute({required this.routeId, required this.name, required this.headsign, this.tags = const [], required this.boardStop}); }

class LiveBus { final String key; final String routeId; final String vNo; final double lat; final double lon;
  final double? bearing; final bool halted; final String? nextStopId; final DateTime ts;
  const LiveBus({required this.key, required this.routeId, required this.vNo, required this.lat, required this.lon,
    this.bearing, required this.halted, this.nextStopId, required this.ts}); }

enum BusStatus { approaching, arriving, departed, noBus }

class BusState { final BusStatus status; final DateTime? eta; final int? stopsAway; final String? vehicleReg; final DateTime updatedAt;
  const BusState({required this.status, this.eta, this.stopsAway, this.vehicleReg, required this.updatedAt}); }

class TrackedBus { final String id; final String routeNo; final String headsign; final List<String> routeIds;
  final Stop boardStop; final String? vehicleKey; final String serviceTag; int alertMins;
  BusState state; String? activityId;
  TrackedBus({required this.id, required this.routeNo, required this.headsign, required this.routeIds,
    required this.boardStop, this.vehicleKey, required this.serviceTag, this.alertMins = 5, required this.state, this.activityId}); }

class TrackRequest { final String routeNo; final String headsign; final List<String> routeIds; final Stop boardStop;
  final String? vehicleKey; final String serviceTag; final int alertMins;
  const TrackRequest({required this.routeNo, required this.headsign, required this.routeIds, required this.boardStop,
    this.vehicleKey, required this.serviceTag, this.alertMins = 5}); }

/// An ETA in seconds, and when the vehicle last reported it.
class EtaReading { final int seconds; final DateTime ts;
  const EtaReading(this.seconds, this.ts);

  /// Seconds left at [now]. Chalo computes the ETA when the vehicle reports, so a reading that is a minute old is a
  /// minute too long. -1 (already passed) stays as it is.
  int at(DateTime now) {
    if (seconds < 0) return seconds;
    final age = now.difference(ts).inSeconds;
    final left = seconds - (age > 0 ? age : 0);
    return left > 0 ? left : 0;
  }
}

/// Chalo keeps serving vehicles that stopped reporting, some for weeks, so every reading carries its age.
enum Freshness { live, stale, gone }

const staleAfter = Duration(seconds: 90);
const goneAfter = Duration(minutes: 10);

Freshness freshness(DateTime ts, DateTime now) {
  final age = now.difference(ts);
  if (age > goneAfter) return Freshness.gone;
  return age > staleAfter ? Freshness.stale : Freshness.live;
}

class Place { final String name; final String detail; final double lat; final double lon;
  const Place({required this.name, this.detail = '', required this.lat, required this.lon}); }

/// One direct bus between two places, with every route ID that runs it.
class Ride { final String routeId; final String routeNo; final List<String> routeIds; final List<String> tags;
  final Stop board; final Stop alight; final int walkStart; final int walkEnd; final int rideSecs;
  /// Rupees; with [fareAbout] only a guess.
  final num? fare; final bool fareAbout;
  const Ride({required this.routeId, required this.routeNo, required this.routeIds, required this.tags, required this.board,
    required this.alight, required this.walkStart, required this.walkEnd, required this.rideSecs, this.fare, this.fareAbout = false});
  Ride copyWith({List<String>? routeIds, int? walkStart, int? walkEnd, num? fare}) => Ride(routeId: routeId, routeNo: routeNo,
      routeIds: routeIds ?? this.routeIds, tags: tags, board: board, alight: alight, walkStart: walkStart ?? this.walkStart,
      walkEnd: walkEnd ?? this.walkEnd, rideSecs: rideSecs, fare: fare ?? this.fare, fareAbout: fare == null && fareAbout); }
