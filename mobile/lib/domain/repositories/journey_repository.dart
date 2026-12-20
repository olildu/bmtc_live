import '../entities/entities.dart';
import '../entities/metro.dart';

abstract class JourneyRepository {
  Future<List<Place>> searchPlaces(String q);
  Future<List<Ride>> directRides(Place from, Place to);

  /// Direct buses to stops beside up to 3 metro stations. [Ride.walkEnd] is the walk into the station.
  Future<List<StationRide>> ridesToStations(Place from, List<MetroStation> stations);
}

typedef StationRide = ({Ride ride, String stationId});
