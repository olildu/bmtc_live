import '../../core/geo.dart';

/// One direction of one variant of a route number in BMTC's published timetable.
class TimetableService { final String key; final String name; final String from; final String to; final int trips;
  const TimetableService({required this.key, required this.name, required this.from, required this.to, required this.trips}); }

/// Its stops, and per trip the minutes since midnight at each of them (null where the trip doesn't stop).
class TimetableDay { final List<({String name, double lat, double lon})> stops; final List<List<int?>> trips;
  const TimetableDay({required this.stops, required this.trips}); }

/// Direct buses of one route from one stop to another: (minutes since midnight, ride minutes) per trip.
class BetweenService { final String name; final String boardStop; final String alightStop; final List<(int, int)> trips;
  final LatLon boardAt;
  const BetweenService({required this.name, required this.boardStop, required this.boardAt, required this.alightStop,
    required this.trips}); }

class BetweenBus { final String routeNo;
  /// The stop to get off at: the timetable gives no headsign here.
  final String to; final String boardStop; final int rideMins;
  /// The next 4 times as HH:MM; after the last bus, tomorrow's first ones.
  final List<String> next; final int count;
  const BetweenBus({required this.routeNo, required this.to, required this.boardStop, required this.rideMins,
    required this.next, required this.count}); }

class NightBus { final String routeNo; final String from; final String to;
  /// airport, city or depot.
  final String kind; final String first; final String last; final int count;
  const NightBus({required this.routeNo, required this.from, required this.to, required this.kind, required this.first,
    required this.last, required this.count}); }
