import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/di.dart';
import '../../core/failure.dart';
import '../../core/theme.dart';
import '../kit/icons.dart';
import '../kit/motion.dart';
import '../kit/problem.dart';
import '../kit/sprites.dart';
import '../kit/widgets.dart';
import '../map/live_map.dart';
import '../metro/metro_views.dart';
import '../nearby/nearby_cubit.dart';
import '../nearby/nearby_page.dart';
import '../nearby/stop_view.dart';
import '../plan/plan_view.dart';
import '../track_route/route_search_page.dart';
import '../track_route/route_view.dart';
import '../tracking/tracking_cubit.dart';
import '../tracking/tracking_page.dart';
import 'nav.dart';

/// One map, the open screen over it, and the tab bar.
class Shell extends StatelessWidget {
  const Shell({super.key});

  @override
  Widget build(BuildContext context) {
    final nav = sl<Nav>();
    return Scaffold(
      resizeToAvoidBottomInset: false,
      body: ListenableBuilder(
        listenable: nav,
        builder: (context, _) {
          final here = context.select<NearbyCubit, ({double lat, double lon})?>((c) => c.state.here), v = nav.top;
          nav.map.locate = () async {
            if (here == null) {
              final near = context.read<NearbyCubit>();
              toast(context, 'Finding your location');
              await near.load();
              if (context.mounted && near.state.noLocation) showFailure(context, near.state.error ?? const Failure.of(FailureKind.locationUnknown));
            } else {
              nav.map.flyTo.value = here;
            }
          };
          final page = switch (v) {
            RouteRef() => RouteView(v, key: ObjectKey(v)),
            StopRef(:final stop) => StopView(stop, key: ObjectKey(v), here: here),
            StationRef(:final id) => StationView(id, key: ObjectKey(v), here: here),
            TrainRef(:final id) => TrainView(id, key: ObjectKey(v), here: here),
            TripRef(:final key) => TripView(key, key: ObjectKey(v)),
            null => switch (nav.tab) {
                AppTab.nearby => const NearbyPage(key: ValueKey('nearby')),
                AppTab.plan => const PlanPage(key: ValueKey('plan')),
                AppTab.routes => const RoutesPage(key: ValueKey('routes')),
                AppTab.tracking => const TrackingPage(key: ValueKey('tracking')),
              },
          };
          return Column(children: [
            Expanded(
              child: Stack(children: [
                Positioned.fill(
                  child: LiveMap(
                    host: nav.map,
                    located: here != null,
                    onStation: (id) => nav.push(StationRef(id)),
                    onTrain: (id) => nav.push(TrainRef(id)),
                  ),
                ),
                const Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  height: 90,
                  child: IgnorePointer(
                    child: DecoratedBox(
                        decoration: BoxDecoration(
                            gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0xF00E0E0E), Color(0x000E0E0E)]))),
                  ),
                ),
                Positioned.fill(child: page),
                if (v != null) const Positioned(left: 0, top: 130, bottom: 0, width: 18, child: _EdgeBack()),
              ]),
            ),
            if (v is! RouteRef && v is! TripRef) _Tabs(nav.tab),
          ]);
        },
      ),
    );
  }
}

/// These screens share the map, so they are not routes; this keeps the swipe back.
class _EdgeBack extends StatelessWidget {
  const _EdgeBack();
  @override
  Widget build(BuildContext context) => GestureDetector(
        behavior: HitTestBehavior.translucent,
        onHorizontalDragEnd: (d) {
          if ((d.primaryVelocity ?? 0) > 150) sl<Nav>().back();
        },
      );
}

class _Tabs extends StatefulWidget {
  const _Tabs(this.open);
  final AppTab open;
  @override
  State<_Tabs> createState() => _TabsState();
}

/// The open tab is marked by a bus standing on the bar's edge. It drives to the next one.
class _TabsState extends State<_Tabs> with SingleTickerProviderStateMixin {
  static int _parked = 0;
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 520), value: 1);
  late int _from = _parked, _to = _parked;

  @override
  void initState() {
    super.initState();
    _drive();
  }

  @override
  void didUpdateWidget(_Tabs old) {
    super.didUpdateWidget(old);
    _drive();
  }

  void _drive() {
    final to = widget.open.index;
    if (to == _to) return;
    _from = _to;
    _to = _parked = to;
    _c.forward(from: 0);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  Widget _bus(BuildContext context) => LayoutBuilder(
        builder: (context, box) => AnimatedBuilder(
          animation: _c,
          builder: (context, _) {
            final slot = box.maxWidth / AppTab.values.length, t = isStill(context) ? 1.0 : Curves.easeInOutCubic.transform(_c.value);
            final x = slot * (_from + (_to - _from) * t + .5);
            return Stack(clipBehavior: Clip.none, children: [
              Positioned(
                  left: x - 15, top: -14.0 - ((_c.value * 12).floor().isOdd ? 1 : 0), child: Vehicle('Non-AC', dir: _to < _from ? 'w' : 'e', scale: 1.05)),
            ]);
          },
        ),
      );

  @override
  Widget build(BuildContext context) {
    final open = widget.open;
    final nav = sl<Nav>(), n = context.select<TrackingCubit, int>((c) => c.state.length);
    return Stack(clipBehavior: Clip.none, children: [
      _bar(context, nav, open, n),
      Positioned(left: 0, right: 0, top: 0, height: 1, child: IgnorePointer(child: _bus(context))),
    ]);
  }

  Widget _bar(BuildContext context, Nav nav, AppTab open, int n) {
    return Container(
      decoration: const BoxDecoration(color: Color(0xFF141414), border: Border(top: BorderSide(color: AppColors.line))),
      padding: EdgeInsets.only(bottom: MediaQuery.viewPaddingOf(context).bottom),
      height: 52 + MediaQuery.viewPaddingOf(context).bottom,
      child: Row(children: [
        for (final (tab, icon, name) in const [
          (AppTab.nearby, 'near', 'Nearby'),
          (AppTab.plan, 'plan', 'Plan'),
          (AppTab.routes, 'routes', 'Routes'),
          (AppTab.tracking, 'track', 'Tracking'),
        ])
          Expanded(
            child: Tap(
              squeeze: .88,
              selected: open == tab,
              onTap: () {
                HapticFeedback.selectionClick();
                nav.go(tab);
              },
              child: Column(mainAxisAlignment: MainAxisAlignment.center, spacing: 3, children: [
                SizedBox(
                  width: 44,
                  height: 24,
                  child: Stack(alignment: Alignment.center, clipBehavior: Clip.none, children: [
                    AnimatedScale(
                        scale: open == tab ? 1.08 : 1,
                        duration: const Duration(milliseconds: 420),
                        curve: spring,
                        child: AppIcon(icon, color: open == tab ? AppColors.accent : AppColors.muted)),
                    if (tab == AppTab.tracking && n > 0)
                      Positioned(
                        left: 26,
                        top: -5,
                        child: Container(
                          width: 18,
                          height: 18,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                              color: AppColors.live, borderRadius: BorderRadius.circular(5), border: Border.all(color: const Color(0xFF141414), width: 1.5)),
                          child: Text('$n', style: const TextStyle(fontSize: 11, height: 1, fontWeight: FontWeight.w700, color: Color(0xFF052E14))),
                        ),
                      ),
                  ]),
                ),
                Text(name, style: TextStyle(fontSize: 11, height: 1, fontWeight: FontWeight.w500, color: open == tab ? AppColors.accent : AppColors.muted)),
              ]),
            ),
          ),
      ]),
    );
  }
}
