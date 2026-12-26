import 'package:material_ui/material_ui.dart';

import 'art.dart';

/// Reads the small path subset the app's icons use: M L H V Z and the relative l h v.
Path parseIconPath(String d) {
  final p = Path();
  var x = 0.0, y = 0.0, sx = 0.0, sy = 0.0;
  for (final m in RegExp(r'([MLHVZlhvm])([^MLHVZlhvm]*)').allMatches(d)) {
    final n = [for (final v in RegExp(r'-?(?:\d+\.?\d*|\.\d+)').allMatches(m[2]!)) double.parse(v[0]!)];
    var cmd = m[1]!;
    if (cmd == 'Z') {
      p.close();
      x = sx;
      y = sy;
      continue;
    }
    for (var i = 0; i < n.length;) {
      switch (cmd) {
        case 'H':
          x = n[i++];
        case 'h':
          x += n[i++];
        case 'V':
          y = n[i++];
        case 'v':
          y += n[i++];
        case 'M' || 'L':
          x = n[i++];
          y = n[i++];
        default:
          x += n[i++];
          y += n[i++];
      }
      if (cmd == 'M' || cmd == 'm') {
        p.moveTo(x, y);
        sx = x;
        sy = y;
        cmd = cmd == 'M' ? 'L' : 'l';
      } else {
        p.lineTo(x, y);
      }
    }
  }
  return p;
}

final _paths = {
  for (final e in iconPaths.entries)
    e.key: (t: parseIconPath(e.value.t), l: parseIconPath(e.value.l), s: parseIconPath(e.value.s)),
};

class AppIcon extends StatelessWidget {
  const AppIcon(this.name, {super.key, this.size = 24, this.color, this.filled = false});

  final String name;
  final double size;
  final Color? color;
  final bool filled;

  @override
  Widget build(BuildContext context) => CustomPaint(
        size: Size.square(size),
        painter: _IconPainter(name, color ?? DefaultTextStyle.of(context).style.color ?? Colors.white, filled, size),
      );
}

class _IconPainter extends CustomPainter {
  const _IconPainter(this.name, this.color, this.filled, this.size);
  final String name;
  final Color color;
  final bool filled;
  final double size;

  @override
  void paint(Canvas canvas, Size s) {
    final p = _paths[name]!;
    canvas.scale(s.width / 24);
    final line = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = size < 21 ? 2 : 1.6
      ..strokeCap = StrokeCap.square
      ..strokeJoin = StrokeJoin.miter;
    canvas
      ..drawPath(p.t, Paint()..color = filled ? color : color.withValues(alpha: color.a * .2))
      ..drawPath(p.t, line)
      ..drawPath(p.l, line)
      ..drawPath(p.s, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_IconPainter o) => o.name != name || o.color != color || o.filled != filled || o.size != size;
}
