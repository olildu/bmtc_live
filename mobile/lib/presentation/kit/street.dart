import 'package:material_ui/material_ui.dart';

import 'art.dart';
import 'sprites.dart';

const _w = 131.0;

/// One per bus that can be tracked at once, so no two cards look the same.
enum Street { vidhanaSoudha, lalbagh, palace, techPark, temple }

/// The Tracking street: the bus rolls in from the right and reaches the stop pole as its ETA hits zero.
class StreetScene extends StatefulWidget {
  const StreetScene({super.key, this.height = 56, this.livery, this.eta, this.clouds = 9, this.person = true, this.shift = 0, this.street = Street.vidhanaSoudha});

  /// In art pixels; the width is always 131.
  final int height;
  final String? livery;

  /// Seconds to the stop.
  final int? eta;
  final double clouds;
  final bool person;

  /// Art pixels added to the bus's place: positive is further up the road, negative is past the stop.
  final double shift;
  final Street street;

  @override
  State<StreetScene> createState() => _StreetSceneState();
}

class _StreetSceneState extends State<StreetScene> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(seconds: 26));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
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

  @override
  Widget build(BuildContext context) => AspectRatio(
        aspectRatio: _w / widget.height,
        child: RepaintBoundary(
          child: Stack(fit: StackFit.expand, children: [
            RepaintBoundary(child: CustomPaint(painter: _Backdrop(widget.height, widget.clouds, widget.street))),
            CustomPaint(painter: _Moving(_c, widget)),
          ]),
        ),
      );
}

void _r(Canvas c, double x, double y, double w, double h, int col) =>
    c.drawRect(Rect.fromLTWH(x, y, w, h), Paint()..isAntiAlias = false..color = Color(col));

class _Backdrop extends CustomPainter {
  const _Backdrop(this.h, this.clouds, this.street);
  final Street street;
  final int h;
  final double clouds;

  @override
  void paint(Canvas c, Size size) {
    c.scale(size.width / _w);
    final g = h - 13.0;
    switch (street) {
      case Street.vidhanaSoudha:
        _vidhanaSoudha(c, g);
      case Street.lalbagh:
        _lalbagh(c, g);
      case Street.palace:
        _palace(c, g);
      case Street.techPark:
        _techPark(c, g);
      case Street.temple:
        _temple(c, g);
    }
  }

  void _sky(Canvas c, double g, int sky, int band, int cloud) {
    _r(c, 0, 0, _w, g, sky);
    _r(c, 0, g - 34, _w, 34, band);
    for (final (x, dy, w) in const [(12.0, 0.0, 16.0), (16.0, -2.0, 8.0), (88.0, 7.0, 20.0), (93.0, 5.0, 9.0)]) {
      _r(c, x, clouds + dy, w, 2, cloud);
    }
  }

  /// Plain blocks with a scatter of lit windows.
  void _blocks(Canvas c, double g, List<(int, int, int)> at, int wall, int lit) {
    for (final (x, w, q) in at) {
      _r(c, x.toDouble(), g - q, w.toDouble(), q.toDouble(), wall);
      for (var i = 2; i < w - 2; i += 3) {
        for (var j = 3; j < q - 3; j += 4) {
          if ((x + i * 7 + j * 3) % 5 < 2) _r(c, x + i.toDouble(), g - q + j, 1, 2, lit);
        }
      }
    }
  }

  /// Early morning at the Glass House.
  void _lalbagh(Canvas c, double g) {
    _sky(c, g, 0xFF164049, 0xFF1F5A5C, 0xFF3C7F80);
    _r(c, 101, g - 36, 8, 10, 0xFFFFDF9E);
    _r(c, 100, g - 35, 10, 8, 0xFFFFDF9E);
    for (final (x, w, q) in const [(0.0, 34.0, 8.0), (4.0, 24.0, 12.0), (10.0, 12.0, 15.0), (98.0, 33.0, 7.0), (106.0, 25.0, 11.0)]) {
      _r(c, x, g - q, w, q, 0xFF1A4A44);
    }
    const glass = 0xFF7CC4B4, frame = 0xFFE3F3EC, shade = 0xFF5CA396;
    for (final (x, y, w, hh) in const [
      (31.0, 9.0, 70.0, 9.0), (38.0, 13.0, 56.0, 4.0), (42.0, 16.0, 48.0, 3.0), (48.0, 19.0, 36.0, 3.0), //
      (55.0, 25.0, 22.0, 6.0), (59.0, 28.0, 14.0, 3.0),
    ]) {
      _r(c, x, g - y, w, hh, glass);
      _r(c, x, g - y, w, 1, frame);
    }
    _r(c, 31, g - 4, 70, 4, shade);
    for (var x = 31.0; x <= 101; x += 7) {
      _r(c, x, g - 9, 1, 9, frame);
    }
    for (var x = 45.0; x <= 87; x += 7) {
      _r(c, x, g - 16, 1, 7, frame);
    }
    _r(c, 65, g - 31, 2, 3, frame);
    _r(c, 62, g - 7, 8, 7, 0xFF1A4A44);
  }

  /// Bangalore Palace at sunset.
  void _palace(Canvas c, double g) {
    _sky(c, g, 0xFF3A1E45, 0xFF6B2E52, 0xFF8A4463);
    _r(c, 0, g - 20, _w, 20, 0xFF96414E);
    _r(c, 0, g - 9, _w, 9, 0xFFBC5F45);
    for (final (x, y, w, hh) in const [(96.0, 25.0, 12.0, 20.0), (94.0, 23.0, 16.0, 16.0), (92.0, 20.0, 20.0, 10.0)]) {
      _r(c, x, g - y, w, hh, 0xFFFFB862);
    }
    const wall = 0xFF5B4860, dark = 0xFF473850, lit = 0xFFFFE0A0;
    void tower(double x, double w, double q, int col) {
      _r(c, x, g - q, w, q, col);
      for (var i = 0.0; i < w; i += 2) {
        _r(c, x + i, g - q - 1, 1, 1, col);
      }
    }

    tower(32, 62, 11, wall);
    tower(34, 9, 23, dark);
    tower(83, 9, 23, dark);
    tower(47, 7, 17, dark);
    tower(71, 7, 17, dark);
    tower(57, 11, 29, wall);
    for (final (x, y) in const [(37.0, 19.0), (40.0, 19.0), (37.0, 12.0), (86.0, 19.0), (89.0, 12.0), (50.0, 13.0), (74.0, 13.0), (60.0, 25.0), (64.0, 25.0), (60.0, 18.0), (64.0, 18.0)]) {
      _r(c, x, g - y, 1, 3, lit);
    }
    for (final x in const [45.0, 50.0, 73.0, 78.0]) {
      _r(c, x, g - 7, 2, 3, lit);
    }
    _r(c, 60, g - 8, 5, 8, 0xFF2C2035);
    _r(c, 62, g - 35, 1, 5, dark);
    _r(c, 63, g - 35, 4, 2, 0xFFF0C93A);
  }

  /// An Outer Ring Road tech park in the rain.
  void _techPark(Canvas c, double g) {
    _sky(c, g, 0xFF1B2833, 0xFF243642, 0xFF3A4F5C);
    _blocks(c, g, const [(0, 8, 13), (18, 12, 17), (110, 10, 18), (120, 11, 12)], 0xFF1E2E39, 0xFF6F8B97);
    void glass(double x, double w, double q, int body, int pane) {
      _r(c, x, g - q, w, q, body);
      for (var j = 2.0; j < q - 3; j += 3) {
        for (var i = 1.0; i < w - 2; i += 3) {
          final on = (x * 3 + i * 5 + j * 7) % 11 < 4;
          _r(c, x + i, g - q + j, 2, 2, on ? 0xFFFFE9A3 : pane);
        }
      }
    }

    glass(33, 20, 33, 0xFF2E5666, 0xFF4F8899);
    glass(59, 29, 23, 0xFF2A4B5E, 0xFF477B91);
    glass(93, 14, 39, 0xFF2F5A66, 0xFF569099);
    _r(c, 53, g - 17, 6, 4, 0xFF3E6A7A);
    _r(c, 53, g - 16, 6, 1, 0xFFFFE9A3);
    _r(c, 59, g - 25, 29, 2, 0xFF4F8899);
    _r(c, 99, g - 44, 1, 5, 0xFF6F8B97);
    _r(c, 70, g - 6, 8, 6, 0xFFFFE9A3);
    _r(c, 73, g - 6, 1, 6, 0xFF2A4B5E);
  }

  /// A temple street in the evening.
  void _temple(Canvas c, double g) {
    _sky(c, g, 0xFF2A1A46, 0xFF3D2560, 0xFF54387C);
    _r(c, 104, g - 39, 6, 8, 0xFFFFF1C9);
    _r(c, 103, g - 38, 8, 6, 0xFFFFF1C9);
    for (final (x, w, q) in const [(0.0, 18.0, 11.0), (20.0, 17.0, 9.0), (92.0, 16.0, 10.0), (110.0, 21.0, 12.0)]) {
      _r(c, x, g - q, w, q, 0xFF4A2F5E);
      _r(c, x - 1, g - q - 2, w + 2, 2, 0xFF9C4A35);
      _r(c, x + 1, g - q - 3, w - 2, 1, 0xFF9C4A35);
      for (var i = 3.0; i < w - 3; i += 5) {
        _r(c, x + i, g - q + 3, 2, 3, 0xFFFFD98A);
      }
    }
    _r(c, 45, g - 11, 40, 11, 0xFF8A5F45);
    _r(c, 45, g - 11, 40, 1, 0xFFC99A6B);
    _r(c, 61, g - 8, 8, 8, 0xFF2A1A46);
    _r(c, 63, g - 6, 4, 6, 0xFFFFC75A);
    const tiers = [0xFFD98324, 0xFF2C9C8A, 0xFFC2477F, 0xFF4E74E0, 0xFFD98324];
    for (final (i, col) in tiers.indexed) {
      final w = 34.0 - i * 5, x = 65 - w / 2, y = g - 15 - i * 4;
      _r(c, x.roundToDouble(), y, w, 4, col);
      _r(c, x.roundToDouble(), y, w, 1, 0xFFF0C93A);
      for (var k = 2.0; k < w - 1; k += 4) {
        _r(c, x.roundToDouble() + k, y + 2, 1, 1, 0xFFFFF1C9);
      }
    }
    _r(c, 60, g - 33, 10, 2, 0xFFF0C93A);
    for (final x in const [61.0, 64.0, 68.0]) {
      _r(c, x, g - 35, 1, 2, 0xFFF0C93A);
    }
  }

  void _vidhanaSoudha(Canvas c, double g) {
    _r(c, 0, 0, _w, h.toDouble(), 0xFF1B2550);
    _r(c, 0, g - 34, _w, 34, 0xFF243063);
    for (final (x, dy, w) in const [(12.0, 0.0, 16.0), (16.0, -2.0, 8.0), (88.0, 7.0, 20.0), (93.0, 5.0, 9.0)]) {
      _r(c, x, clouds + dy, w, 2, 0xFF3A4A8A);
    }
    for (final (x, w, q) in const [(0, 9, 18), (10, 7, 26), (18, 11, 14), (96, 9, 24), (106, 8, 16), (115, 16, 30)]) {
      _r(c, x.toDouble(), g - q, w.toDouble(), q.toDouble(), 0xFF1A2450);
      for (var i = 2; i < w - 2; i += 3) {
        for (var j = 3; j < q - 3; j += 4) {
          if ((x + i * 7 + j * 3) % 5 < 2) _r(c, x + i.toDouble(), g - q + j, 1, 2, 0xFFFFE9A3);
        }
      }
    }
    for (final (x, y, w, hh, col) in const [
      (40.0, 13.0, 46.0, 13.0, 0xFF4A568F), (43.0, 17.0, 40.0, 4.0, 0xFF56639F), (57.0, 22.0, 12.0, 5.0, 0xFF56639F), //
      (59.0, 25.0, 8.0, 3.0, 0xFF6673B0), (62.0, 28.0, 2.0, 3.0, 0xFFF0C93A),
    ]) {
      _r(c, x, g - y, w, hh, col);
    }
    for (var i = 42.0; i < 85; i += 5) {
      _r(c, i, g - 12, 2, 12, 0xFF8290C9);
    }
    _r(c, 0, g - 33, _w, 2, 0xFF39477F);
    for (var p = 8.0; p < _w; p += 34) {
      _r(c, p, g - 31, 2, 31, 0xFF2E3B70);
    }
  }

  @override
  bool shouldRepaint(_Backdrop o) => o.h != h || o.clouds != clouds || o.street != street;
}

class _Moving extends CustomPainter {
  _Moving(this.t, this.s) : super(repaint: t);
  final Animation<double> t;
  final StreetScene s;

  @override
  void paint(Canvas c, Size size) {
    c
      ..clipRect(Offset.zero & size)
      ..scale(size.width / _w);
    final g = s.height - 13.0;
    if (s.street == Street.vidhanaSoudha && t.value < .45) {
      final mx = (140 - 370 * t.value / .45).roundToDouble();
      for (var k = 0; k < 2; k++) {
        final x = mx + k * 36;
        _r(c, x, g - 43, 35, 10, 0xFF9B5DE5);
        _r(c, x, g - 35, 35, 2, 0xFF6C3AA8);
        for (var w = 3.0; w < 33; w += 5) {
          _r(c, x + w, g - 41, 3, 3, 0xFFFFE9A3);
        }
      }
    }
    for (final (x, r) in const [(28.0, 9.0), (86.0, 10.0), (124.0, 9.0)]) {
      final (leaf, top) = switch (s.street) {
        Street.lalbagh => (0xFF2C7A45, 0xFF3F9A58),
        Street.palace => (0xFF3B4A36, 0xFF55613F),
        Street.techPark => (0xFF1C4A3C, 0xFF27604C),
        _ => (0xFF1D5A36, 0xFF27704A),
      };
      _r(c, x, g - 8, 2, 8, 0xFF4A3526);
      _r(c, (x - r / 2).roundToDouble(), g - 17, r + 2, 10, leaf);
      _r(c, (x - r / 2 + 2).roundToDouble(), g - 20, r - 2, 4, top);
    }
    _life(c, g);
    _r(c, 0, g, _w, 2, 0xFF5A6078);
    _r(c, 0, g + 2, _w, 11, 0xFF17181C);
    for (var x = 3.0; x < _w; x += 14) {
      _r(c, x, g + 7, 7, 1, 0xFFF0C93A);
    }
    _r(c, 11, g - 19, 1, 19, 0xFFC9CED8);
    _r(c, 6, g - 25, 11, 8, 0xFF4ADE80);
    _r(c, 8, g - 23, 7, 3, 0xFF0E0E0E);
    _r(c, 8, g - 19, 1, 1, 0xFF0E0E0E);
    _r(c, 14, g - 19, 1, 1, 0xFF0E0E0E);
    if (s.person) {
      _r(c, 2, g - 11, 4, 4, 0xFFB07A52);
      _r(c, 2, g - 12, 4, 1, 0xFF1F1F1F);
      _r(c, 1, g - 7, 6, 5, 0xFF7C9BFF);
      _r(c, 2, g - 2, 1, 2, 0xFF34508A);
      _r(c, 5, g - 2, 1, 2, 0xFF34508A);
      if (s.street == Street.techPark) {
        _r(c, 4, g - 15, 1, 9, 0xFFC9CED8);
        _r(c, 0, g - 16, 9, 2, 0xFFE0565B);
        _r(c, 2, g - 17, 5, 1, 0xFFE0565B);
      }
    }
    final livery = s.livery, eta = s.eta;
    if (livery != null && eta != null) {
      final bob = (t.value * 104).floor().isOdd ? 1.0 : 0.0;
      paintRows(c, streetBus, liveries[livery]!,
          dx: (14 + (eta / 900).clamp(0.0, 1.0) * 112 + s.shift).roundToDouble(), dy: g - 5 + bob, flip: true);
    }
  }

  /// What moves in each street besides the bus.
  void _life(Canvas c, double g) {
    final v = t.value;
    switch (s.street) {
      case Street.vidhanaSoudha:
        break;
      case Street.lalbagh || Street.palace:
        final col = s.street == Street.lalbagh ? 0xFFD8EFE6 : 0xFF2C2035;
        for (final (dx, dy) in const [(0.0, 0.0), (9.0, 3.0), (16.0, -1.0)]) {
          final x = (v * 190 - 40 + dx).roundToDouble(), y = g - 36 + dy + ((v * 12 + dx) % 2).floor();
          final up = (v * 90 + dx).floor().isEven ? -1.0 : 1.0;
          _r(c, x, y, 1, 1, col);
          _r(c, x - 1, y + up, 1, 1, col);
          _r(c, x + 1, y + up, 1, 1, col);
        }
      case Street.techPark:
        for (var i = 0; i < 34; i++) {
          final fall = (v * 40 + i * .37) % 1;
          _r(c, ((i * 29) % 131 - fall * 4).roundToDouble(), (fall * (g + 2)).roundToDouble(), 1, 3, 0x886F9BB0);
        }
      case Street.temple:
        const bulbs = [0xFFFFC75A, 0xFFFF7A7A, 0xFF7CE0B0, 0xFF8FB0FF];
        for (var i = 0; i < 19; i++) {
          if (i > 6 && i < 12) continue; // behind the tower
          final sag = [0.0, 1.0, 2.0, 3.0, 2.0, 1.0][i % 6];
          final on = (i + (v * 26).floor()) % 3 != 0;
          _r(c, i * 7.0, g - 25 + sag, 7, 1, 0xFF1C1230);
          _r(c, i * 7.0 + 3, g - 24 + sag, 1, 2, on ? bulbs[i % 4] : 0xFF6A5580);
        }
    }
  }

  @override
  bool shouldRepaint(_Moving o) => o.s != s;
}
