import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/theme.dart';
import '../../domain/entities/live_trip.dart';
import '../kit/icons.dart';
import '../kit/motion.dart';
import '../kit/sprites.dart';
import '../kit/widgets.dart';

/// In art pixels. [_road] is the ground's depth, [_deck] how high the metro runs above it, [_home] the house at the end.
const _w = 180.0, _h = 48.0, _road = 8.0, _g = _h - _road, _deck = 9.0, _home = 19.0;

/// The whole trip as one pixel street: pavement to walk, road for the bus, a raised track for the metro, a pole at
/// every stop and a house with a flag at the end. `TripLiveActivity.swift` draws the same street.
class TripStreet extends StatefulWidget {
  const TripStreet(this.trip, {super.key, this.leaving = 0});
  final LiveTrip trip;

  /// 0 to 1: how far the vehicle has driven off the end.
  final double leaving;

  @override
  State<TripStreet> createState() => _TripStreetState();
}

class _TripStreetState extends State<TripStreet> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(seconds: 26));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (isStill(context)) {
      _c.stop();
    } else if (!_c.isAnimating) {
      _c.repeat();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  /// Every part stays wide enough to see; the rest of the width is shared by weight.
  static List<(double, double)> _spans(List<TripPart> parts) {
    const width = _w - _home;
    final least = math.min(13.0, width / parts.length / 2), total = parts.fold(0.0, (s, p) => s + math.max(0, p.weight));
    final rest = width - least * parts.length;
    var x = 0.0;
    return [
      for (final p in parts)
        () {
          final w = least + rest * (total <= 0 ? 1 / parts.length : math.max(0, p.weight) / total), at = x;
          x += w;
          return (at.roundToDouble(), x.roundToDouble() - at.roundToDouble());
        }(),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final trip = widget.trip, spans = _spans(trip.parts);
    final i = trip.position.floor().clamp(0, spans.length - 1), part = (trip.position - i).clamp(0.0, 1.0);
    final there = trip.phase == TripPhase.arrived;
    return AspectRatio(
      aspectRatio: _w / _h,
      child: TweenAnimationBuilder(
        tween: Tween<double>(end: there ? _w - _home : spans[i].$1 + spans[i].$2 * part),
        duration: Duration(milliseconds: isStill(context) ? 0 : 600),
        curve: glide,
        builder: (_, x, _) => RepaintBoundary(
          child: Stack(fit: StackFit.expand, children: [
            const RepaintBoundary(child: CustomPaint(painter: _Skyline())),
            CustomPaint(painter: _Street(_c, trip, spans, x, widget.leaving)),
          ]),
        ),
      ),
    );
  }
}

void _r(Canvas c, double x, double y, double w, double h, int col) =>
    c.drawRect(Rect.fromLTWH(x, y, w, h), Paint()..isAntiAlias = false..color = Color(col));

/// The night over Vidhana Soudha, as on the first tracked bus.
class _Skyline extends CustomPainter {
  const _Skyline();

  @override
  void paint(Canvas c, Size size) {
    c.scale(size.width / _w);
    _r(c, 0, 0, _w, _h, 0xFF1B2550);
    _r(c, 0, _g - 30, _w, 30, 0xFF243063);
    for (final (x, y, w) in const [(14.0, 7.0, 16.0), (18.0, 5.0, 8.0), (112.0, 11.0, 20.0), (117.0, 9.0, 9.0), (158.0, 5.0, 12.0)]) {
      _r(c, x, y, w, 2, 0xFF3A4A8A);
    }
    for (final (x, w, q) in const [
      (0, 9, 18), (10, 7, 26), (18, 11, 14), (30, 8, 21), (39, 12, 12), (112, 9, 24), (122, 8, 16), (131, 14, 28), (146, 9, 17), (156, 11, 23), (168, 12, 15), //
    ]) {
      _r(c, x.toDouble(), _g - q, w.toDouble(), q.toDouble(), 0xFF1A2450);
      for (var i = 2; i < w - 2; i += 3) {
        for (var j = 3; j < q - 3; j += 4) {
          if ((x + i * 7 + j * 3) % 5 < 2) _r(c, x + i.toDouble(), _g - q + j, 1, 2, 0xFFFFE9A3);
        }
      }
    }
    for (final (x, y, w, h, col) in const [
      (58.0, 13.0, 46.0, 13.0, 0xFF4A568F), (61.0, 17.0, 40.0, 4.0, 0xFF56639F), (75.0, 22.0, 12.0, 5.0, 0xFF56639F), //
      (77.0, 25.0, 8.0, 3.0, 0xFF6673B0), (80.0, 28.0, 2.0, 3.0, 0xFFF0C93A),
    ]) {
      _r(c, x, _g - y, w, h, col);
    }
    for (var i = 60.0; i < 103; i += 5) {
      _r(c, i, _g - 12, 2, 12, 0xFF8290C9);
    }
  }

  @override
  bool shouldRepaint(_Skyline o) => false;
}

const _walkers = [
  ['..hhhh..', '..ffff..', '..ffff..', '..ffff..', '.cccccc.', '.cccccc.', '.cccccc.', '.cccccc.', '..pppp..', '..p..p..', '.pp..pp.'],
  ['..hhhh..', '..ffff..', '..ffff..', '..ffff..', '.cccccc.', '.cccccc.', '.cccccc.', '.cccccc.', '..pppp..', '...pp...', '...pp...'],
];
const _you = {'h': 0xFF1F1F1F, 'f': 0xFFB07A52, 'c': 0xFF7C9BFF, 'p': 0xFF34508A};
/// You on the back of a bike taxi.
const _bike = [
  '..hh.yyy....', '..ff.yyy....', '..ff.ff.....', '.ccc.bbb.k..', '.cccbbbbkk..', '.pppbb..kk..', '..pppprrrr..', '.kkkkkrrkkk.', 'k.kk..rk.kk.',
  'k..k...k..k.', '.kk.....kk..',
];
const _bikeLook = {..._you, 'y': 0xFFF0C93A, 'b': 0xFF3A7D4F, 'r': 0xFFE0563B, 'k': 0xFFC9CED8};
const _done = 0xFF5A6078;
const _grey = ColorFilter.matrix([
  .3, .59, .11, 0, 0, //
  .3, .59, .11, 0, 0,
  .3, .59, .11, 0, 0,
  0, 0, 0, 1, 0,
]);

/// As bright as the vehicle that runs there.
int _colour(TripPart p) =>
    liveries[p.tag]?['B'] ?? (p.kind == TripPartKind.metro ? metroColor(p.tag) : tagColor(p.tag)).toARGB32();

extension on TripPhase {
  bool get standing => switch (this) {
        TripPhase.leaveSoon || TripPhase.leaveNow || TripPhase.waitBus || TripPhase.waitTrain || TripPhase.missedBus || TripPhase.missTrain ||
        TripPhase.noLiveBus || TripPhase.askOnBus => true,
        _ => false,
      };

  /// You are drawn until the bus or train is there.
  bool get onFoot => standing || this == TripPhase.walkToStop || this == TripPhase.change || this == TripPhase.lastWalk;
}

class _Street extends CustomPainter {
  _Street(this.t, this.trip, this.spans, this.at, this.leaving) : super(repaint: t);
  final Animation<double> t;
  final LiveTrip trip;
  final List<(double, double)> spans;
  final double at, leaving;

  @override
  void paint(Canvas c, Size size) {
    c
      ..clipRect(Offset.zero & size)
      ..scale(size.width / _w);
    // The road runs on under the raised track and past the house.
    _r(c, 0, _g, _w, _road, 0xFF17181C);
    for (final (i, p) in trip.parts.indexed) {
      final (x, w) = spans[i];
      switch (p.kind) {
        case TripPartKind.walk:
          _pavement(c, x, w);
        case TripPartKind.hail:
          for (var d = x + 3; d + 4 <= x + w; d += 8) {
            _r(c, d, _g + 5, 4, 1, d < at ? _done : 0xFFC9CED8);
          }
          _edge(c, x, w, _g, 0xFFF0C93A);
        case TripPartKind.bus:
          for (var d = x + 3; d + 7 <= x + w; d += 14) {
            _r(c, d, _g + 5, 7, 1, d < at ? _done : 0xFFF0C93A);
          }
          _edge(c, x, w, _g, _colour(p));
        case TripPartKind.metro:
          for (var d = x + 4; d < x + w - 2; d += 16) {
            _r(c, d, _g - _deck + 4, 3, _deck - 4, 0xFF56639F);
          }
          _r(c, x, _g - _deck + 2, w, 2, 0xFF56639F);
          _r(c, x, _g, w, 2, 0xFF2E313B);
          _edge(c, x, w, _g - _deck, _colour(p));
      }
    }
    for (final (i, p) in trip.parts.indexed) {
      if (p.kind != TripPartKind.walk && p.kind != TripPartKind.hail) _stop(c, spans[i].$1, p);
    }
    _pavement(c, _w - _home, _home, reached: false);
    _house(c, _w - _home + 3);
    if (trip.phase != TripPhase.arrived) _vehicle(c);
  }

  void _pavement(Canvas c, double x, double w, {bool reached = true}) {
    _r(c, x, _g, w, _road, 0xFF2E313B);
    for (var d = x + 5; d < x + w; d += 6) {
      _r(c, d, _g + 2, 1, _road - 2, 0xFF23252D);
    }
    _edge(c, x, w, _g, 0xFFC9CED8, reached: reached);
  }

  /// The two pixels you travel on: coloured ahead, grey behind.
  void _edge(Canvas c, double x, double w, double y, int col, {bool reached = true}) {
    final done = reached ? (at.roundToDouble() - x).clamp(0.0, w) : 0.0;
    _r(c, x, y, done, 2, _done);
    _r(c, x + done, y, w - done, 2, col);
  }

  void _stop(Canvas c, double x, TripPart p) {
    final metro = p.kind == TripPartKind.metro, y = metro ? _g - _deck : _g, col = metro ? _colour(p) : 0xFF4ADE80;
    _r(c, x + 3, y - 10, 1, 10, 0xFFC9CED8);
    _r(c, x, y - 16, 7, 7, col);
    if (metro) {
      for (final (dx, dy, h) in const [(1.0, 1.0, 5.0), (5.0, 1.0, 5.0), (2.0, 2.0, 1.0), (4.0, 2.0, 1.0), (3.0, 3.0, 1.0)]) {
        _r(c, x + dx, y - 16 + dy, 1, h, 0xFFFFFFFF);
      }
    } else {
      _r(c, x + 1, y - 14, 5, 2, 0xFF0E0E0E);
      _r(c, x + 1, y - 11, 1, 1, 0xFF0E0E0E);
      _r(c, x + 5, y - 11, 1, 1, 0xFF0E0E0E);
    }
  }

  void _house(Canvas c, double x) {
    _r(c, x, _g - 9, 13, 9, 0xFF8A5F45);
    _r(c, x - 1, _g - 11, 15, 2, 0xFF9C4A35);
    _r(c, x + 1, _g - 13, 11, 2, 0xFF9C4A35);
    _r(c, x + 2, _g - 7, 3, 3, 0xFFFFE9A3);
    _r(c, x + 8, _g - 6, 3, 6, 0xFFFFC75A);
    _r(c, x + 6, _g - 25, 1, 12, 0xFFC9CED8);
    final wave = (t.value * 40).floor().isOdd ? 1.0 : 0.0;
    _r(c, x + 7, _g - 25, 4, 5, 0xFF4ADE80);
    _r(c, x + 11, _g - 25 + wave, 3, 5, 0xFF4ADE80);
  }

  void _vehicle(Canvas c) {
    final x = at + leaving * (_w + 40 - at), still = trip.phase.standing;
    final hail = trip.vehicle == TripPartKind.hail && !still;
    final walk = !hail && (trip.phase.onFoot || trip.vehicle == TripPartKind.walk), metro = trip.vehicle == TripPartKind.metro;
    final i = trip.position.floor().clamp(0, trip.parts.length - 1);
    double from(double w) => (leaving > 0 ? x - w / 2 : (x - w / 2).clamp(0.0, math.max(0.0, _w - _home - w + 4))).roundToDouble();
    // A train is never live, so only you and a bus lose colour.
    final grey = !trip.vehicleLive && !metro && !still;
    if (grey) c.saveLayer(const Rect.fromLTWH(0, 0, _w, _h), Paint()..colorFilter = _grey);
    if (hail) {
      paintRows(c, _bike, _bikeLook, dx: from(12), dy: _g - 11);
    } else if (walk) {
      final kind = trip.parts[i].kind;
      // At a stop, next to its pole and not in front of it.
      paintRows(c, _walkers[still ? 1 : (t.value * 78).floor() % 2], _you,
          dx: from(8) + (kind == TripPartKind.walk || kind == TripPartKind.hail ? 0 : 13), dy: (kind == TripPartKind.metro ? _g - _deck : _g) - 11);
    } else {
      final on = trip.parts[i].kind == trip.vehicle ? trip.parts[i] : trip.parts.skip(i).where((p) => p.kind == trip.vehicle).firstOrNull;
      final art = VehicleArt(metro ? 'metro' : 'bus', on?.tag ?? trip.badgeTag, 'e');
      final bob = !metro && trip.vehicleLive && (t.value * 104).floor().isOdd ? 1.0 : 0.0;
      c
        ..save()
        ..translate(from(art.size.width), (metro ? _g - _deck + 1 : _g + 3 + bob) - art.size.height);
      art.paint(c);
      c.restore();
    }
    if (grey) c.restore();
  }

  @override
  bool shouldRepaint(_Street o) => o.at != at || o.leaving != leaving || o.trip != trip;
}

/// The route, the line, or the walking man and the flag.
class TripBadge extends StatelessWidget {
  const TripBadge(this.trip, {super.key});
  final LiveTrip trip;
  @override
  Widget build(BuildContext context) {
    if (trip.badge.isNotEmpty && trip.badgeKind != TripPartKind.walk) {
      return trip.badgeKind == TripPartKind.metro
          ? RouteTag(trip.badge, metroColor(trip.badgeTag.isEmpty ? trip.badge : trip.badgeTag))
          : RouteTag(trip.badge, tagColor(trip.badgeTag));
    }
    final there = trip.phase == TripPhase.arrived;
    // As tall as a tag.
    return SizedBox(height: 28, child: AppIcon(there ? 'flag' : 'walk', color: there ? AppColors.live : AppColors.text));
  }
}
