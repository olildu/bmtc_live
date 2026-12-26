import 'dart:math' as math;

import '../../core/geo.dart';

/// A line on the map measured in metres.
class GeoTrack {
  final List<List<double>> shape;
  final along = <double>[0];

  GeoTrack(this.shape) {
    for (var i = 1; i < shape.length; i++) {
      along.add(along.last + distanceM(shape[i - 1][0], shape[i - 1][1], shape[i][0], shape[i][1]));
    }
  }

  double get length => along.last;

  /// Where the point is along the line, and how far off it. A road can be used twice, so with [near] the pass closest to
  /// that place wins when both fit.
  ({double at, double off}) project(double lat, double lon, {double? near, double from = 0}) {
    var best = double.infinity, at = 0.0, off = double.infinity;
    final kx = math.cos(lat * math.pi / 180);
    for (var i = 1; i < shape.length; i++) {
      if (along[i] < from) continue;
      final a = shape[i - 1], b = shape[i], dx = (b[1] - a[1]) * kx, dy = b[0] - a[0], sq = dx * dx + dy * dy;
      final len = along[i] - along[i - 1];
      final lo = len > 0 ? ((from - along[i - 1]) / len).clamp(0.0, 1.0) : 0.0;
      final t = sq == 0 ? lo : (((lon - a[1]) * kx * dx + (lat - a[0]) * dy) / sq).clamp(lo, 1.0);
      final d = distanceM(lat, lon, a[0] + t * dy, a[1] + t * (b[1] - a[1])), p = along[i - 1] + t * len;
      final cost = d + (near == null ? 0 : 0.02 * (p - near).abs());
      if (cost < best) (best, at, off) = (cost, p, d);
    }
    return (at: at, off: off);
  }
}

/// The stops of a ride in order, with where each one is along the way.
class RidePath {
  final GeoTrack track;
  final List<String> ids;
  final List<String> names;
  final List<double> at;
  RidePath._(this.track, this.ids, this.names, this.at);

  factory RidePath(List<List<double>> shape, List<({String id, String name, double lat, double lon})> stops) {
    final track = GeoTrack(shape.length > 1 ? shape : [for (final s in stops) [s.lat, s.lon]]), at = <double>[];
    for (final s in stops) {
      at.add(track.project(s.lat, s.lon, near: at.lastOrNull ?? 0, from: at.lastOrNull ?? 0).at);
    }
    at.last = track.length;
    return RidePath._(track, [for (final s in stops) s.id], [for (final s in stops) s.name], at);
  }

  int get last => ids.length - 1;

  /// The first stop still ahead of a place along the way. Never the boarding stop.
  int nextAt(double along) {
    for (var k = 1; k < last; k++) {
      if (at[k] + 25 > along) return k;
    }
    return last;
  }
}

/// Metres from a point to the straight line between two others.
double offLineM(double lat, double lon, LatLon a, LatLon b) => GeoTrack([
      [a.lat, a.lon],
      [b.lat, b.lon],
    ]).project(lat, lon).off;
