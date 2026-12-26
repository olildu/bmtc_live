import '../../core/geo.dart';
import '../entities/entities.dart';
import '../entities/hail.dart';
import '../entities/metro.dart';
import '../entities/trip.dart';

abstract class JourneyRepository {
  Future<List<Place>> searchPlaces(String q);

  /// Every way the trip planner knows, setting off at [at] (null is now).
  Future<FoundTrips> trips(Place from, Place to, {DateTime? at});

  /// Single buses between the stops around both ends, whatever the time of day. The planner misses some of them.
  Future<List<Ride>> directRides(Place from, Place to);

  /// Direct buses to stops beside up to 3 metro stations. [Ride.walkEnd] is the walk into the station.
  Future<List<StationRide>> ridesToStations(Place from, List<MetroStation> stations);
}

/// Trips with a bike taxi or auto at one end.
abstract class HailRepository {
  Future<List<TripPlan>> hailTrips(Place from, Place to, HailKind kind, {DateTime? at});
}

/// What the ride costs right now, or null when nobody says.
abstract class HailPrices {
  Future<HailPrice?> now(HailKind kind, LatLon from, LatLon to);
}

typedef StationRide = ({Ride ride, String stationId});
