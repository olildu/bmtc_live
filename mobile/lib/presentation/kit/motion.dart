import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme.dart';
import 'sprites.dart';

/// Settles past its target and back, like a spring.
const spring = Cubic(.34, 1.56, .64, 1);
const glide = Cubic(.22, 1, .36, 1);

/// The phone's Reduce Motion setting.
bool isStill(BuildContext context) => MediaQuery.disableAnimationsOf(context);

/// Fades and slides its child in once. With an [id], only the first time that id is seen, so rows do not replay when
/// they scroll back into view.
class Enter extends StatefulWidget {
  const Enter({super.key, this.id, this.index = 0, this.from = const Offset(0, 14), this.ms = 380, required this.child});
  final String? id;
  final int index, ms;
  final Offset from;
  final Widget child;
  static final _seen = <String>{};
  @override
  State<Enter> createState() => _EnterState();
}

class _EnterState extends State<Enter> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: Duration(milliseconds: widget.ms), value: 1);
  late final _t = CurvedAnimation(parent: _c, curve: glide);
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    final id = widget.id;
    if (isStill(context) || (id != null && !Enter._seen.add(id))) return;
    _c.value = 0;
    Future.delayed(Duration(milliseconds: math.min(widget.index, 8) * 38), () {
      if (mounted) _c.forward();
    });
  }

  @override
  void dispose() {
    _t.dispose();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _t,
        child: widget.child,
        builder: (_, child) => Opacity(opacity: _t.value, child: Transform.translate(offset: widget.from * (1 - _t.value), child: child)),
      );
}

/// Uncovers its child from the left, like a route being drawn.
class Unroll extends StatelessWidget {
  const Unroll({super.key, required this.child, this.index = 0});
  final Widget child;
  final int index;
  @override
  Widget build(BuildContext context) => isStill(context)
      ? child
      : TweenAnimationBuilder(
          tween: Tween(begin: 0.0, end: 1.0),
          duration: Duration(milliseconds: 620 + math.min(index, 5) * 90),
          curve: Interval(math.min(index, 5) * .09, 1, curve: glide),
          builder: (_, v, child) => ClipRect(clipper: _LeftClip(v), child: child),
          child: child,
        );
}

class _LeftClip extends CustomClipper<Rect> {
  const _LeftClip(this.v);
  final double v;
  @override
  Rect getClip(Size s) => Rect.fromLTWH(0, 0, s.width * v, s.height);
  @override
  bool shouldReclip(_LeftClip o) => o.v != v;
}

/// Text that rolls up to its new value, like a departure board.
class Roll extends StatelessWidget {
  const Roll(this.text, {super.key, required this.style});
  final String text;
  final TextStyle style;
  @override
  Widget build(BuildContext context) => ClipRect(
        child: AnimatedSwitcher(
          duration: Duration(milliseconds: isStill(context) ? 0 : 420),
          switchInCurve: glide,
          switchOutCurve: Curves.easeInCubic,
          transitionBuilder: (child, a) {
            final incoming = child.key == ValueKey(text);
            return SlideTransition(position: Tween(begin: Offset(0, incoming ? 1 : -1), end: Offset.zero).animate(a), child: child);
          },
          layoutBuilder: (now, before) => Stack(alignment: Alignment.centerRight, children: [...before, ?now]),
          child: Text(text, key: ValueKey(text), maxLines: 1, style: style),
        ),
      );
}

/// The dashed road, scrolling left by [offset] points.
class RoadPainter extends CustomPainter {
  const RoadPainter({this.offset = 0, this.opacity = 1, this.y = .5});
  final double offset, opacity, y;
  @override
  void paint(Canvas c, Size s) {
    final p = Paint()..color = const Color(0xFFF0C93A).withValues(alpha: opacity);
    for (var x = -(offset % 28); x < s.width; x += 28) {
      c.drawRect(Rect.fromLTWH(x, (s.height * y).roundToDouble() - 1, 14, 2), p);
    }
  }

  @override
  bool shouldRepaint(RoadPainter o) => o.offset != offset || o.opacity != opacity;
}

/// A vehicle driving along a short road while something loads.
class RoadLoader extends StatefulWidget {
  const RoadLoader({super.key, this.livery = 'Non-AC', this.kind = 'bus'});
  final String livery, kind;
  @override
  State<RoadLoader> createState() => _RoadLoaderState();
}

class _RoadLoaderState extends State<RoadLoader> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1900));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    isStill(context) ? _c.value = .5 : _c.repeat();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox(
        height: 44,
        child: LayoutBuilder(
          builder: (_, box) => AnimatedBuilder(
            animation: _c,
            builder: (_, _) {
              // Eases to a near stop in the middle, as at a bus stop, then pulls away.
              final t = _c.value, e = .5 + 4 * math.pow(t - .5, 3);
              return ClipRect(
                child: Stack(clipBehavior: Clip.none, children: [
                  const Positioned(left: 0, right: 0, bottom: 4, height: 6, child: CustomPaint(painter: RoadPainter())),
                  Positioned(left: -60 + (box.maxWidth + 120) * e - 20, bottom: 10 + ((t * 24).floor().isOdd ? 1 : 0), child: Vehicle(widget.livery, kind: widget.kind, scale: 1.5)),
                ]),
              );
            },
          ),
        ),
      );
}

/// What to do when the vehicle has left the button, or null to stay on this screen.
typedef RideAction = Future<VoidCallback?> Function();

/// A button that turns into a road: the vehicle drives in, pushes the label off, waits for [onRide] to finish, then
/// drives out and the next screen opens.
class RideButton extends StatefulWidget {
  const RideButton(this.text, {super.key, required this.onRide, this.livery = 'Non-AC', this.kind = 'bus'});
  final String text, livery, kind;
  final RideAction? onRide;
  @override
  State<RideButton> createState() => _RideButtonState();
}

class _RideButtonState extends State<RideButton> with TickerProviderStateMixin {
  late final _in = AnimationController(vsync: this, duration: const Duration(milliseconds: 460));
  late final _out = AnimationController(vsync: this, duration: const Duration(milliseconds: 360));
  late final _road = AnimationController(vsync: this, duration: const Duration(milliseconds: 700));
  bool _down = false, _riding = false;

  @override
  void dispose() {
    _in.dispose();
    _out.dispose();
    _road.dispose();
    super.dispose();
  }

  Future<void> _go() async {
    final act = widget.onRide;
    if (act == null || _riding) return;
    HapticFeedback.mediumImpact();
    if (isStill(context)) {
      (await act())?.call();
      return;
    }
    setState(() => _riding = true);
    _road.repeat();
    VoidCallback? then;
    try {
      (then, _) = await (act(), _in.forward().orCancel).wait;
      if (!mounted) return;
      HapticFeedback.lightImpact();
      await _out.forward().orCancel;
    } catch (_) {
      // Torn down mid-ride: nothing left to show.
    }
    if (!mounted) return;
    _road.stop();
    then?.call();
    if (!mounted) return;
    setState(() => _riding = false);
    _in.value = _out.value = 0;
  }

  @override
  Widget build(BuildContext context) {
    final on = widget.onRide != null;
    return Semantics(
      button: true,
      enabled: on,
      label: widget.text,
      excludeSemantics: true,
      onTap: on ? _go : null,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: on ? _go : null,
        onTapDown: on ? (_) => setState(() => _down = true) : null,
        onTapUp: (_) => setState(() => _down = false),
        onTapCancel: () => setState(() => _down = false),
        child: AnimatedScale(
          scale: _down ? .96 : 1,
          duration: Duration(milliseconds: _down ? 90 : 320),
          curve: _down ? Curves.easeOut : spring,
          child: Opacity(
            opacity: on ? 1 : .45,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(26),
              child: SizedBox(
                height: 52,
                child: LayoutBuilder(
                  builder: (_, box) => AnimatedBuilder(
                    animation: Listenable.merge([_in, _out, _road]),
                    builder: (_, _) {
                      final w = box.maxWidth, i = Curves.easeOutCubic.transform(_in.value), o = Curves.easeInCubic.transform(_out.value);
                      const scale = 2.1, busW = 28 * scale;
                      final x = -busW - 8 + (w / 2 + busW / 2 + 8) * i + (w / 2 + busW) * o;
                      // The bus's nose pushes the label ahead of it.
                      final push = math.max(0.0, x + busW - w * .18) * 1.15;
                      final bob = _riding && (_road.value * 6).floor().isOdd ? 1.0 : 0.0;
                      return ColoredBox(
                        color: Color.lerp(AppColors.text, const Color(0xFF1B1C21), i)!,
                        child: Stack(alignment: Alignment.center, children: [
                          if (_riding)
                            Positioned(left: 0, right: 0, bottom: 5, height: 4, child: CustomPaint(painter: RoadPainter(offset: _road.value * 84, opacity: i))),
                          Transform.translate(
                            offset: Offset(push, 0),
                            child: Opacity(
                              opacity: (1 - _in.value * 1.15).clamp(0.0, 1.0),
                              child: Row(mainAxisAlignment: MainAxisAlignment.center, spacing: 10, children: [
                                if (!_riding) Vehicle(widget.livery, kind: widget.kind, scale: 1),
                                Flexible(
                                  child: Padding(
                                    padding: const EdgeInsets.only(right: 12),
                                    child: Text(widget.text,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: Color(0xFF111111))),
                                  ),
                                ),
                              ]),
                            ),
                          ),
                          if (_riding) Positioned(left: x, bottom: 9 + bob, child: Vehicle(widget.livery, kind: widget.kind, scale: scale)),
                        ]),
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Throws out a ring of pixels each time [on] turns true.
class PixelBurst extends StatefulWidget {
  const PixelBurst({super.key, required this.on, required this.child, this.color = const Color(0xFFF0C93A)});
  final bool on;
  final Widget child;
  final Color color;
  @override
  State<PixelBurst> createState() => _PixelBurstState();
}

class _PixelBurstState extends State<PixelBurst> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 560), value: 1);

  @override
  void didUpdateWidget(PixelBurst old) {
    super.didUpdateWidget(old);
    if (widget.on && !old.on && !isStill(context)) _c.forward(from: 0);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _c,
        child: widget.child,
        builder: (_, child) => CustomPaint(
          foregroundPainter: _c.isAnimating ? _Burst(_c.value, widget.color) : null,
          child: Transform.scale(scale: _c.isAnimating ? .5 + .5 * spring.transform(math.min(1, _c.value * 1.5)) : 1, child: child),
        ),
      );
}

class _Burst extends CustomPainter {
  const _Burst(this.t, this.color);
  final double t;
  final Color color;
  @override
  void paint(Canvas c, Size s) {
    final r = 9 + 20 * Curves.easeOutCubic.transform(t), side = 4.5 * (1 - t);
    for (var i = 0; i < 10; i++) {
      final a = i * math.pi / 5 + .2, d = i.isEven ? r : r * .72;
      c.drawRect(Rect.fromCenter(center: s.center(Offset(math.cos(a) * d, math.sin(a) * d)), width: side, height: side),
          Paint()..color = i.isEven ? color : AppColors.accent);
    }
  }

  @override
  bool shouldRepaint(_Burst o) => o.t != t;
}
