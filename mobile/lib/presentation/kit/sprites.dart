import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import 'art.dart';

const _base = {
  'B': 0xFF3D63E0, 'b': 0xFF2A48B0, 'Y': 0xFFF0C93A, 'W': 0xFFFFE9A3, 'S': 0xFFC9D6FF, 'K': 0xFF050505, //
  'M': 0xFF8A8A8A, 'L': 0xFFFFFBE0, 'O': 0xFF2C2C2C, 'R': 0xFFFF5A5A,
};
Map<String, int> _metro(int body, int dark) => {..._base, 'B': body, 'b': dark, 'S': 0xFFE9ECF5, 'W': 0xFFFFF3C4};

/// Keyed by service tag or metro line name.
final liveries = <String, Map<String, int>>{
  'Non-AC': _base,
  'Feeder': {..._base, 'B': 0xFFD98324, 'b': 0xFFA35D12, 'Y': 0xFFFFF0C9, 'S': 0xFFFFE2BD},
  'AC': {..._base, 'B': 0xFF159A8A, 'b': 0xFF0C6B60, 'S': 0xFFC5F3EC},
  'Airport': {..._base, 'B': 0xFF8F5FE6, 'b': 0xFF6A3FBD, 'S': 0xFFE2D2FF},
  'Purple': _metro(0xFFA56BF0, 0xFF6C3AA8),
  'Green': _metro(0xFF35B055, 0xFF1C6B31),
  'Yellow': _metro(0xFFE8C52B, 0xFF9A7E0C),
  'Pink': _metro(0xFFEC6AA8, 0xFFA53A70),
};

const metroColors = {'Purple', 'Green', 'Yellow', 'Pink'};

/// e, w, s (towards you) or n (away), from a compass bearing.
String headingOf(double bearing) => const ['n', 'e', 's', 'w'][(((bearing % 360) + 45) ~/ 90) % 4];

String headingFromDelta(double dLat, double dLon) =>
    dLon.abs() >= dLat.abs() ? (dLon >= 0 ? 'e' : 'w') : (dLat > 0 ? 'n' : 's');

void paintRows(Canvas c, List<String> rows, Map<String, int> pal, {double dx = 0, double dy = 0, bool flip = false}) {
  final paint = Paint()..isAntiAlias = false;
  final w = rows.first.length;
  for (var y = 0; y < rows.length; y++) {
    for (var x = 0; x < w;) {
      final ch = rows[y][x];
      var n = 1;
      while (x + n < w && rows[y][x + n] == ch) {
        n++;
      }
      final col = pal[ch];
      if (col != null) {
        paint.color = Color(col);
        c.drawRect(Rect.fromLTWH(dx + (flip ? w - x - n : x), dy + y, n.toDouble(), 1), paint);
      }
      x += n;
    }
  }
}

List<String> _outline(List<String> rows) {
  final h = rows.length, w = rows.first.length;
  bool on(int x, int y) => y >= 0 && y < h && x >= 0 && x < w && rows[y][x] != '.';
  return [
    for (var y = -1; y <= h; y++)
      [
        for (var x = -1; x <= w; x++)
          !on(x, y) && (on(x + 1, y) || on(x - 1, y) || on(x, y + 1) || on(x, y - 1)) ? '#' : '.'
      ].join(),
  ];
}

class VehicleArt {
  VehicleArt(this.kind, this.livery, this.dir)
      : rows = vehicleSprites[kind]![dir == 'w' ? 'e' : dir]!,
        flip = dir == 'w';
  final String kind, livery, dir;
  final List<String> rows;
  final bool flip;

  /// In art pixels, with the 1 px dark outline.
  Size get size => Size(rows.first.length + 2, rows.length + 2);

  void paint(Canvas c) {
    paintRows(c, _outline(rows), const {'#': 0xFF0B0B0B}, flip: flip);
    paintRows(c, rows, liveries[livery] ?? _base, dx: 1, dy: 1, flip: flip);
  }

  Future<Uint8List> png(int scale) async {
    final r = ui.PictureRecorder();
    paint(Canvas(r)..scale(scale.toDouble()));
    final img = await r.endRecording().toImage((size.width * scale).round(), (size.height * scale).round());
    return (await img.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
  }
}

class Vehicle extends StatelessWidget {
  const Vehicle(this.livery, {super.key, this.kind = 'bus', this.dir = 'e', this.scale = 1.15, this.opacity = 1});
  final String kind, livery, dir;
  final double scale, opacity;

  @override
  Widget build(BuildContext context) {
    final art = VehicleArt(kind, livery, dir);
    return Opacity(opacity: opacity, child: CustomPaint(size: art.size * scale, painter: _VehiclePainter(art, scale)));
  }
}

class _VehiclePainter extends CustomPainter {
  const _VehiclePainter(this.art, this.scale);
  final VehicleArt art;
  final double scale;
  @override
  void paint(Canvas canvas, Size size) => art.paint(canvas..scale(scale));
  @override
  bool shouldRepaint(_VehiclePainter o) =>
      o.art.kind != art.kind || o.art.livery != art.livery || o.art.dir != art.dir || o.scale != scale;
}
