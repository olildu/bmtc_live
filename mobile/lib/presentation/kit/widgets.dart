import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/di.dart';
import '../../core/ist.dart';
import '../../core/theme.dart';
import '../map/map_scene.dart';
import '../shell/nav.dart';
import 'icons.dart';
import 'motion.dart';

abstract final class T {
  static const large = TextStyle(fontSize: 31, fontWeight: FontWeight.w700, letterSpacing: -.9, height: 1.1);
  static const title = TextStyle(fontSize: 21, fontWeight: FontWeight.w600, fontVariations: [FontVariation('wght', 640)], letterSpacing: -.4, height: 1.2);
  static const item = TextStyle(fontSize: 17, fontWeight: FontWeight.w500, fontVariations: [FontVariation('wght', 540)], height: 1.25);
  static const section = TextStyle(fontSize: 15, fontWeight: FontWeight.w600);
  static const soft = TextStyle(fontSize: 15, color: AppColors.soft, height: 1.35);
  static const meta = TextStyle(fontSize: 14, color: AppColors.muted, height: 1.3);
  /// The unit after a big number.
  static const unit = TextStyle(fontSize: 14, fontWeight: FontWeight.w500, color: AppColors.muted, height: 1);
  static TextStyle num(double size, Color c) => TextStyle(
      fontFamily: 'GeistMono', fontSize: size, fontWeight: FontWeight.w600, color: c, letterSpacing: -size * .05, height: 1);
}

int minsOf(int secs) => secs < 90 ? 1 : (secs / 60).round();
String clock(DateTime t) => istClock(t);

/// Presses fade slightly, like the system's own rows.
class Tap extends StatefulWidget {
  const Tap({super.key, required this.onTap, required this.child, this.label, this.selected, this.squeeze = .985});

  /// How far it shrinks while held.
  final double squeeze;
  final VoidCallback? onTap;
  final Widget child;
  final String? label;
  final bool? selected;
  @override
  State<Tap> createState() => _TapState();
}

class _TapState extends State<Tap> {
  bool _down = false;
  void _set(bool v) => setState(() => _down = v && widget.onTap != null);
  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        enabled: widget.onTap != null,
        label: widget.label,
        selected: widget.selected,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          onTapDown: (_) => _set(true),
          onTapUp: (_) => _set(false),
          onTapCancel: () => _set(false),
          child: AnimatedScale(
            scale: _down ? widget.squeeze : 1,
            duration: Duration(milliseconds: _down ? 90 : 320),
            curve: _down ? Curves.easeOut : spring,
            child: AnimatedOpacity(opacity: _down ? .7 : 1, duration: Duration(milliseconds: _down ? 0 : 180), child: widget.child),
          ),
        ),
      );
}

class RouteTag extends StatelessWidget {
  const RouteTag(this.text, this.color, {super.key, this.small = false});
  RouteTag.bus(String no, {super.key, List<String> tags = const [], this.small = false})
      : text = no,
        color = tagColor(serviceTag(no, tags));
  RouteTag.metro(String line, {super.key, this.small = false})
      : text = line,
        color = metroColor(line);
  final String text;
  final Color color;
  final bool small;
  @override
  Widget build(BuildContext context) => Container(
        height: 28,
        constraints: BoxConstraints(minWidth: small ? 58 : 68, maxWidth: 104),
        padding: const EdgeInsets.symmetric(horizontal: 6),
        decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(7)),
        child: Center(
          widthFactor: 1,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(text,
                maxLines: 1, style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w600, height: 1)),
          ),
        ),
      );
}

class EtaText extends StatelessWidget {
  const EtaText(this.secs, {super.key, this.color = AppColors.live, this.size = 29, this.unit = true});
  final int? secs;
  final Color color;
  final double size;
  final bool unit;
  @override
  Widget build(BuildContext context) {
    final s = secs;
    if (s == null) return const Text('No bus', style: T.meta);
    if (s < 45) return Text('Now', style: T.num(size, color));
    final h = minsOf(s) >= 100;
    return Row(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
      Roll(h ? '${minsOf(s) ~/ 60}:${'${minsOf(s) % 60}'.padLeft(2, '0')}' : '${minsOf(s)}', style: T.num(size, color)),
      if (unit)
        Text(h ? ' h' : ' min', style: T.unit),
    ]);
  }
}

class LiveDot extends StatefulWidget {
  const LiveDot({super.key, this.live = true, this.color = AppColors.warn});
  final bool live;

  /// When it is not live.
  final Color color;
  @override
  State<LiveDot> createState() => _LiveDotState();
}

class _LiveDotState extends State<LiveDot> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 900));
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    MediaQuery.disableAnimationsOf(context) ? _c.stop() : _c.repeat(reverse: true);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dot = Container(
        width: 8,
        height: 8,
        margin: const EdgeInsets.only(right: 7),
        decoration: BoxDecoration(color: widget.live ? AppColors.live : widget.color, shape: BoxShape.circle));
    return widget.live ? FadeTransition(opacity: Tween(begin: 1.0, end: .3).animate(_c), child: dot) : dot;
  }
}

class Chips extends StatelessWidget {
  const Chips({super.key, required this.children});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        clipBehavior: Clip.none,
        child: Row(spacing: 7, children: children),
      );
}

class AppChip extends StatelessWidget {
  const AppChip(this.text, {super.key, this.on = false, this.onTap, this.icon, this.floating = false, this.leading});
  final String text;
  final bool on, floating;
  final VoidCallback? onTap;
  final String? icon;
  final Widget? leading;
  @override
  Widget build(BuildContext context) {
    final c = on ? const Color(0xFF111111) : AppColors.soft;
    return Tap(
      squeeze: .93,
      onTap: onTap,
      selected: on,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          height: 36,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            color: on ? AppColors.text : (floating ? AppColors.panel : AppColors.panel2),
            borderRadius: BorderRadius.circular(18),
            boxShadow: floating ? const [BoxShadow(color: Color(0x77000000), blurRadius: 12, offset: Offset(0, 4))] : null,
          ),
          child: Row(mainAxisSize: MainAxisSize.min, spacing: 6, children: [
            ?leading,
            if (icon != null) AppIcon(icon!, size: 18, color: c),
            Text(text, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500, color: c, height: 1.1)),
          ]),
        ),
      ),
    );
  }
}

class Segments<V> extends StatelessWidget {
  const Segments({super.key, required this.items, required this.value, required this.onChanged});
  final Map<V, String> items;
  final V value;
  final ValueChanged<V> onChanged;
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(color: AppColors.panel2, borderRadius: BorderRadius.circular(11)),
        child: Stack(children: [
          Positioned.fill(
            child: AnimatedAlign(
              duration: Duration(milliseconds: isStill(context) ? 0 : 340),
              curve: glide,
              alignment: Alignment(items.length < 2 ? 0 : items.keys.toList().indexOf(value) * 2 / (items.length - 1) - 1, 0),
              child: FractionallySizedBox(
                widthFactor: 1 / items.length,
                child: DecoratedBox(decoration: BoxDecoration(color: const Color(0xFF4B4B4B), borderRadius: BorderRadius.circular(8))),
              ),
            ),
          ),
          Row(children: [
            for (final e in items.entries)
              Expanded(
                child: Tap(
                  onTap: () {
                    HapticFeedback.selectionClick();
                    onChanged(e.key);
                  },
                  selected: e.key == value,
                  child: SizedBox(
                    height: 38,
                    child: Center(
                      child: AnimatedDefaultTextStyle(
                        duration: const Duration(milliseconds: 200),
                        style: TextStyle(fontFamily: 'Geist', fontSize: 14, fontWeight: FontWeight.w500, color: e.key == value ? Colors.white : AppColors.soft),
                        child: Text(e.value),
                      ),
                    ),
                  ),
                ),
              ),
          ]),
        ]),
      );
}

class BigButton extends StatelessWidget {
  const BigButton(this.text, {super.key, this.onTap, this.leading, this.quiet = false, this.small = false});
  final String text;
  final VoidCallback? onTap;
  final Widget? leading;
  final bool quiet, small;
  @override
  Widget build(BuildContext context) {
    final c = quiet ? AppColors.text : const Color(0xFF111111);
    return Tap(
      squeeze: .95,
      onTap: onTap,
      child: Opacity(
        opacity: onTap == null ? .45 : 1,
        child: Container(
          constraints: BoxConstraints(minHeight: small ? 44 : 52),
          padding: const EdgeInsets.symmetric(horizontal: 18),
          decoration: BoxDecoration(color: quiet ? AppColors.panel2 : AppColors.text, borderRadius: BorderRadius.circular(26)),
          child: Row(mainAxisSize: small ? MainAxisSize.min : MainAxisSize.max, mainAxisAlignment: MainAxisAlignment.center, spacing: 10, children: [
            ?leading,
            Flexible(
                child: Text(text,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: small ? 15 : 17, fontWeight: FontWeight.w600, color: c))),
          ]),
        ),
      ),
    );
  }
}

class IconTap extends StatefulWidget {
  const IconTap(this.icon,
      {super.key, required this.label, this.onTap, this.color = AppColors.text, this.filled = false, this.width = 44, this.spin = false});
  final String icon, label;
  final VoidCallback? onTap;
  final Color color;
  final bool filled, spin;
  final double width;
  @override
  State<IconTap> createState() => _IconTapState();
}

class _IconTapState extends State<IconTap> {
  double _turns = 0;
  @override
  Widget build(BuildContext context) => Tap(
        squeeze: .82,
        onTap: widget.onTap == null
            ? null
            : () {
                if (widget.spin && !isStill(context)) setState(() => _turns += .5);
                widget.onTap!();
              },
        label: widget.label,
        child: SizedBox(
          width: widget.width,
          height: 48,
          child: Center(
            child: PixelBurst(
              on: widget.filled,
              child: AnimatedRotation(
                  turns: _turns, duration: const Duration(milliseconds: 420), curve: spring, child: AppIcon(widget.icon, color: widget.color, filled: widget.filled)),
            ),
          ),
        ),
      );
}

/// A list row: leading, two lines, trailing, with a hairline above.
class AppRow extends StatelessWidget {
  const AppRow({super.key, required this.leading, required this.title, this.sub, this.subColor, this.trailing, this.onTap, this.first = false, this.titleLines = 1});
  final Widget leading;
  final String title;
  final int titleLines;
  final String? sub;
  final Color? subColor;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool first;
  @override
  Widget build(BuildContext context) {
    final body = Container(
      constraints: const BoxConstraints(minHeight: 66),
      padding: const EdgeInsets.symmetric(vertical: 11),
      decoration: BoxDecoration(border: first ? null : const Border(top: BorderSide(color: AppColors.line))),
      child: Row(children: [
        leading,
        const SizedBox(width: 11),
        Expanded(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, maxLines: titleLines, overflow: TextOverflow.ellipsis, style: T.item),
            if (sub != null && sub!.isNotEmpty)
              Text(sub!, maxLines: 1, overflow: TextOverflow.ellipsis, style: subColor == null ? T.meta : T.meta.copyWith(color: subColor)),
          ]),
        ),
        if (trailing != null) ...[const SizedBox(width: 10), trailing!],
      ]),
    );
    return onTap == null ? body : Tap(onTap: onTap, child: body);
  }
}

/// A panel in a list of them, such as one tracked bus.
class AppCard extends StatelessWidget {
  const AppCard({super.key, required this.children});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(bottom: 14),
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(color: AppColors.panel, borderRadius: BorderRadius.circular(22)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
      );
}

class Empty extends StatelessWidget {
  const Empty(this.title, this.body, {super.key, this.actions = const []});
  final String title, body;
  final List<Widget> actions;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 30, horizontal: 12),
        child: Column(children: [
          Text(title, style: T.title, textAlign: TextAlign.center),
          const SizedBox(height: 8),
          Text(body, style: T.soft, textAlign: TextAlign.center),
          for (final a in actions) Padding(padding: const EdgeInsets.only(top: 12), child: a),
        ]),
      );
}

class Loading extends StatelessWidget {
  const Loading({super.key, this.rows = 5});
  final int rows;
  @override
  Widget build(BuildContext context) => Semantics(
        label: 'Loading',
        child: Column(children: [
          const RoadLoader(),
          for (var i = 1; i < rows; i++)
            Container(
                height: 44,
                margin: const EdgeInsets.symmetric(vertical: 11),
                decoration: BoxDecoration(color: AppColors.panel, borderRadius: BorderRadius.circular(10))),
        ]),
      );
}

class Section extends StatelessWidget {
  const Section(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) => Padding(padding: const EdgeInsets.only(top: 22, bottom: 4), child: Text(text, style: T.section));
}

/// The floating bar at the top of the map.
class TopBar extends StatelessWidget {
  const TopBar({super.key, required this.children, this.onTap, this.padding = const EdgeInsets.symmetric(horizontal: 16)});
  final List<Widget> children;
  final VoidCallback? onTap;
  final EdgeInsets padding;

  static Widget back(BuildContext context, {required List<Widget> children}) => TopBar(
      padding: const EdgeInsets.only(left: 2, right: 6),
      children: [IconTap('back', label: 'Back', width: 40, onTap: sl<Nav>().back), ...children]);

  @override
  Widget build(BuildContext context) {
    final bar = Container(
      height: 50,
      padding: padding,
      decoration: BoxDecoration(
          color: AppColors.panel,
          borderRadius: BorderRadius.circular(25),
          boxShadow: const [BoxShadow(color: Color(0x88000000), blurRadius: 18, offset: Offset(0, 6))]),
      child: Row(spacing: 8, children: children),
    );
    return onTap == null ? bar : Tap(onTap: onTap, child: bar);
  }
}

void toast(BuildContext context, String text) {
  final o = Overlay.of(context, rootOverlay: true);
  late final OverlayEntry e;
  e = OverlayEntry(
    builder: (context) => Positioned(
      left: 24,
      right: 24,
      bottom: MediaQuery.viewPaddingOf(context).bottom + 72,
      child: IgnorePointer(
        child: Center(
          child: TweenAnimationBuilder(
            tween: Tween(begin: 0.0, end: 1.0),
            duration: const Duration(milliseconds: 260),
            curve: Curves.easeOutQuart,
            builder: (_, v, child) => Opacity(opacity: v, child: Transform.translate(offset: Offset(0, 16 * (1 - v)), child: child)),
            child: Material(
              color: AppColors.text,
              borderRadius: BorderRadius.circular(22),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
                child: Text(text,
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Color(0xFF111111), fontSize: 15, fontWeight: FontWeight.w500)),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  o.insert(e);
  Future.delayed(const Duration(milliseconds: 2600), e.remove);
}

class LocateButton extends StatelessWidget {
  const LocateButton({super.key, required this.onTap});
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Tap(
        label: 'My location',
        onTap: onTap,
        child: Container(
          width: 46,
          height: 46,
          decoration: const BoxDecoration(
              color: AppColors.panel, shape: BoxShape.circle, boxShadow: [BoxShadow(color: Color(0x77000000), blurRadius: 12, offset: Offset(0, 4))]),
          child: const Center(child: AppIcon('loc')),
        ),
      );
}

/// A screen over the map: floating controls on top and a sheet with three stops.
class MapView extends StatelessWidget {
  const MapView({super.key, required this.scene, required this.top, required this.header, required this.children, this.cta, this.onRefresh, this.locate = true});
  final MapScene scene;

  /// Whether to float the location button under [top]; Nearby has its own.
  final bool locate;
  final Widget top;
  final Widget header;
  final List<Widget> children;
  final Widget? cta;
  final Future<void> Function()? onRefresh;

  static const minSize = .17, midSize = .48, maxSize = .88;

  @override
  Widget build(BuildContext context) {
    final pad = MediaQuery.viewPaddingOf(context);
    return SceneBinder(
      host: sl<Nav>().map,
      scene: scene,
      child: Column(children: [
        Expanded(
          child: Stack(children: [
            Positioned(top: pad.top - 1, left: 14, right: 14, child: Enter(
                    from: const Offset(0, -16),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                      top,
                      if (locate) ...[const SizedBox(height: 10), LocateButton(onTap: () => sl<Nav>().map.locate?.call())],
                    ]))),
            Enter(from: const Offset(0, 70), ms: 460, child: DraggableScrollableSheet(
              initialChildSize: midSize,
              minChildSize: minSize,
              maxChildSize: maxSize,
              snap: true,
              snapSizes: const [midSize],
              builder: (context, scroll) => DecoratedBox(
                decoration: const BoxDecoration(
                  color: AppColors.bg,
                  borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
                  boxShadow: [BoxShadow(color: Color(0xAA000000), blurRadius: 28, offset: Offset(0, -8))],
                ),
                child: ClipRRect(
                  borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
                  child: CustomScrollView(
                    controller: scroll,
                    physics: const ClampingScrollPhysics(),
                    slivers: [
                      PinnedHeaderSliver(
                        child: ColoredBox(
                          color: AppColors.bg,
                          child: Column(mainAxisSize: MainAxisSize.min, children: [
                            Container(
                                width: 37,
                                height: 5,
                                margin: const EdgeInsets.only(top: 8, bottom: 11),
                                decoration: BoxDecoration(color: const Color(0xFF4D4D4D), borderRadius: BorderRadius.circular(3))),
                            Padding(
                                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                                child: SizedBox(width: double.infinity, child: header)),
                          ]),
                        ),
                      ),
                      SliverPadding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 20), sliver: SliverList.list(children: children)),
                    ],
                  ),
                ),
              ),
            )),
          ]),
        ),
        if (cta != null)
          Container(
            decoration: const BoxDecoration(color: AppColors.bg, border: Border(top: BorderSide(color: AppColors.line))),
            padding: EdgeInsets.fromLTRB(16, 10, 16, pad.bottom),
            child: cta,
          ),
      ]),
    );
  }
}
