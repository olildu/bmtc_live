export '../logic/metro_logic.dart' show MetroNetwork;

class MetroStation { final String id; final String name; final double lat; final double lon;
  /// Line names, like "Purple".
  final List<String> lines;
  const MetroStation({required this.id, required this.name, required this.lat, required this.lon, required this.lines}); }

class MetroLine { final String key; final String name; final List<List<double>> shape; final List<MetroStation> stations;
  const MetroLine({required this.key, required this.name, required this.shape, required this.stations}); }

/// A train placed by the timetable: BMRCL publishes no live positions.
class MetroTrain { final String id; final String lineName; final String to; final double lat; final double lon;
  /// Heading: the change in degrees along the track just around the train. Only its direction means anything.
  final double dLat; final double dLon;
  /// Index into [stops] of the next station.
  final int nextIndex; final List<({MetroStation station, DateTime at})> stops;
  const MetroTrain({required this.id, required this.lineName, required this.to, required this.lat, required this.lon,
    required this.dLat, required this.dLon, required this.nextIndex, required this.stops}); }

class MetroDeparture { final String lineName; final String to; final List<DateTime> times;
  const MetroDeparture({required this.lineName, required this.to, required this.times}); }

class MetroLeg { final String lineName; final String towards; final MetroStation from; final MetroStation to;
  final DateTime dep; final DateTime arr; final int stops;
  /// The ridden part of the line, in travel order.
  final List<List<double>> shape;
  const MetroLeg({required this.lineName, required this.towards, required this.from, required this.to, required this.dep,
    required this.arr, required this.stops, required this.shape}); }

class MetroTrip { final List<MetroLeg> legs; final int? fare;
  const MetroTrip({required this.legs, this.fare}); }
