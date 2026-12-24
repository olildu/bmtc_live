import 'dart:math' as math;

import '../../core/geo.dart';
import '../../core/ist.dart';

/// What can do the first or last part of a trip instead of walking, booked in another app.
enum HailKind {
  off(''),
  bike('Bike'),
  auto('Auto');

  final String label;
  const HailKind(this.label);
}

/// Roads are this much longer than the straight line, further than on foot.
const hailDetour = 1.35;

/// Getting on and off, in seconds.
const hailDropSecs = 60;

/// The shortest and longest such part, in metres by road.
const hailMinM = 900.0, hailMaxM = 8000.0;

/// Kilometres an hour door to door, and minutes until the rider is there: usually, and on a bad day. Nobody publishes
/// these by the hour, so they are estimates.
(double, int, int) _usual(DateTime at) => switch (toIst(at).hour) {
      >= 7 && <= 10 => (17, 5, 9),
      >= 11 && <= 16 => (22, 4, 7),
      >= 17 && <= 20 => (15, 6, 11),
      21 || 22 => (24, 5, 9),
      23 => (28, 7, 12),
      6 => (28, 5, 9),
      _ => (32, 9, 15),
    };

/// What an app asks, in rupees.
typedef HailPrice = ({int low, int high});

/// Rapido's booking page with both places filled in. It takes "12.97830,77.63860" as well as a name.
String rapidoLink(LatLon from, LatLon to) {
  String at(LatLon p) => '${p.lat.toStringAsFixed(4)},${p.lon.toStringAsFixed(4)}';
  return 'https://m.rapido.bike/unup-home/seo/${at(from)}/${at(to)}?version=v3';
}

/// What the apps really asked, as a share of the usual fare worked out here, newest last. Set from what is saved.
Map<HailKind, List<double>> hailSeen = const {};
const maxHailSeen = 10;

/// How far off the usual fare is for this person's trips. Two made-up exact ones keep a single odd price from deciding.
double _learned(HailKind k) {
  final seen = hailSeen[k] ?? const [];
  return seen.isEmpty ? 1 : ((2 + seen.reduce((a, b) => a + b)) / (2 + seen.length)).clamp(.6, 1.8);
}

/// A ride by bike taxi or auto. The fare is a line through the prices Rapido's site gave for 16 trips of 3 to 20 km on
/// 25 December 2026 at 3 in the morning, which also passes the ones papers reported by day, with a tenth more for a bike in
/// the rush. There is no night rate. Prices seen since then correct it.
class HailPart {
  final HailKind kind; final double km; final int waitSecs; final int rideSecs; final bool rush;
  const HailPart({required this.kind, required this.km, required this.waitSecs, required this.rideSecs, this.rush = false});

  /// [straightM] metres apart, booked at [at]. With a bus to catch after it ([careful]) the longer wait counts.
  factory HailPart.over(HailKind kind, double straightM, DateTime at, {bool careful = false}) {
    final (kmh, wait, slow) = _usual(at);
    final km = straightM * hailDetour / 1000, t = toIst(at), hour = t.hour;
    return HailPart(
        kind: kind,
        km: km,
        waitSecs: (careful ? slow : wait) * 60,
        rideSecs: (km / (kind == HailKind.auto ? kmh * .9 : kmh) * 3600).round(),
        rush: t.weekday != DateTime.sunday && (hour >= 8 && hour <= 10 || hour >= 17 && hour <= 20));
  }

  int get secs => waitSecs + rideSecs + hailDropSecs;

  static int _five(double v) => (v / 5).round() * 5;
  double get _usualFare => kind == HailKind.auto ? 26 + 21.5 * km : math.max(40, 28 + 8.5 * km) * (rush ? 1.1 : 1);
  double get _fare => _usualFare * _learned(kind);
  bool get _known => (hailSeen[kind]?.length ?? 0) >= 3;

  int get fare => _five(_fare);
  int get low => _five(_fare * (_known ? .88 : .8));
  int get high => _five(_fare * (_known ? 1.15 : 1.3));

  /// What [price] says about the usual fare, or null when it can't be the price of this ride.
  double? shareOf(num price) {
    final share = price / _usualFare;
    return share < .3 || share > 4 ? null : share.clamp(.5, 2.5).toDouble();
  }

  String get kmText => '${km.toStringAsFixed(1)} km';
  String get fareText => 'about ₹$fare (₹$low to ₹$high)';

  Map<String, Object> toJson() => {'kind': kind.name, 'km': km, 'wait': waitSecs, 'ride': rideSecs, 'rush': rush};
  static HailPart? fromJson(Object? j) => j is! Map
      ? null
      : HailPart(
          kind: HailKind.values.asNameMap()[j['kind']] ?? HailKind.bike,
          km: (j['km'] as num).toDouble(),
          waitSecs: j['wait'] as int,
          rideSecs: j['ride'] as int,
          rush: j['rush'] == true);
}

/// A ride to book now, and between which places.
class HailOffer {
  final HailPart part; final String fromName; final String toName; final LatLon from; final LatLon to;
  const HailOffer({required this.part, required this.fromName, required this.toName, required this.from, required this.to});
}
