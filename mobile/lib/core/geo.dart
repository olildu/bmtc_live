import 'dart:math' as math;

typedef LatLon = ({double lat, double lon});

double distanceM(double lat1, double lon1, double lat2, double lon2) {
  const k = 111320.0;
  final dx = (lon2 - lon1) * k * math.cos(lat1 * math.pi / 180);
  final dy = (lat2 - lat1) * k;
  return math.sqrt(dx * dx + dy * dy);
}

/// Route number without the variant: `500-D HBLB-BTM` is `500-D`.
String routeNo(String name) => name.trim().split(' ').first;
