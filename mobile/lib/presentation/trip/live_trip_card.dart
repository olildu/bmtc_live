import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/di.dart';
import '../../core/theme.dart';
import '../../domain/entities/live_trip.dart';
import '../kit/hail.dart';
import '../kit/motion.dart';
import '../kit/widgets.dart';
import '../plan/plan_cubit.dart';
import '../shell/nav.dart';
import 'live_trip_cubit.dart';
import 'trip_street.dart';

Color toneColor(TripTone t) => switch (t) { TripTone.live => AppColors.live, TripTone.scheduled => AppColors.text, TripTone.act => AppColors.warn };

const _riding = {TripPhase.onBus, TripPhase.getReady, TripPhase.getOffNext, TripPhase.missTrain, TripPhase.onMetro};

/// The route of the current bus, or the station of the current train. Null when there is nothing to show on the map.
AppView? tripMapView(LiveTrip t, TripStart? s) {
  if (s == null || t.legIndex < 0 || t.legIndex >= s.legs.length) return null;
  if (const {TripPhase.lastWalk, TripPhase.arrived}.contains(t.phase)) return null;
  final riding = _riding.contains(t.phase);
  switch (s.legs[t.legIndex]) {
    case TripMetroLeg(:final leg):
      return StationRef(riding ? leg.to.id : leg.from.id);
    case TripBusLeg leg:
      final bus = t.options.where((o) => o.chosen).firstOrNull;
      final no = bus?.routeNo ?? (t.badgeKind == TripPartKind.bus ? t.badge : '');
      final ride = leg.options.where((r) => r.routeNo == no).firstOrNull ?? leg.planned;
      return RouteRef(ride.routeId, busKey: bus?.vehicleKey, stopId: riding ? ride.alight.id : ride.board.id, no: ride.routeNo);
  }
}

/// The running trip: what to do next, how long you have, and how far you are.
class LiveTripCard extends StatefulWidget {
  const LiveTripCard(this.trip, {super.key});
  final LiveTrip trip;
  @override
  State<LiveTripCard> createState() => _LiveTripCardState();
}

class _LiveTripCardState extends State<LiveTripCard> with TickerProviderStateMixin {
  late final _out = AnimationController(vsync: this, duration: const Duration(milliseconds: 620));
  late final _fold = AnimationController(vsync: this, duration: const Duration(milliseconds: 320), value: 1);
  bool _ending = false;
  LiveTrip get t => widget.trip;

  @override
  void dispose() {
    _out.dispose();
    _fold.dispose();
    super.dispose();
  }

  Future<void> _end() async {
    if (_ending) return;
    setState(() => _ending = true);
    final cubit = context.read<LiveTripCubit>();
    HapticFeedback.mediumImpact();
    if (!isStill(context)) {
      try {
        await _out.forward().orCancel;
        await _fold.reverse().orCancel;
      } catch (_) {}
    }
    try {
      await cubit.end();
      if (mounted && t.phase != TripPhase.arrived) toast(context, 'Trip ended');
    } catch (_) {
      if (!mounted) return;
      toast(context, 'Could not end the trip. Try again.');
      _out.value = 0;
      _fold.value = 1;
      setState(() => _ending = false);
    }
  }

  void _answer(bool yes) {
    HapticFeedback.selectionClick();
    context.read<LiveTripCubit>().answer(yes);
  }

  void _findNew() {
    final to = context.read<LiveTripCubit>().trip?.to, plan = context.read<PlanCubit>();
    if (to != null) {
      plan.setWhen(null);
      if (plan.state.from != null) plan.setFrom(null);
      plan.setTo(to);
    }
    sl<Nav>().go(AppTab.plan);
  }

  @override
  Widget build(BuildContext context) {
    final view = tripMapView(t, context.read<LiveTripCubit>().trip);
    final off = t.phase == TripPhase.offRoute, there = t.phase == TripPhase.arrived;
    final stacked = MediaQuery.sizeOf(context).width < 354 || MediaQuery.textScalerOf(context).scale(10) > 13;
    final said = [
      if (t.badgeKind != TripPartKind.walk) t.badge,
      t.title,
      t.subtitle,
      [t.big, t.bigCaption].where((s) => s.isNotEmpty).join(' '),
      t.foot,
      t.arrival,
      if (view != null) 'Opens the map',
    ].where((s) => s.isNotEmpty).join(', ');
    // On the bus, options holds only the one you are on.
    final catching = t.options.isNotEmpty && t.phase.catching;
    final next = ExcludeSemantics(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (t.parts.isNotEmpty) AnimatedBuilder(animation: _out, builder: (_, _) => TripStreet(t, leaving: Curves.easeInCubic.transform(_out.value))),
        Padding(
          padding: EdgeInsets.fromLTRB(16, t.parts.isEmpty ? 16 : 13, 16, catching ? 0 : 12),
          child: LayoutBuilder(builder: (context, box) {
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (stacked) ...[
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                TripBadge(t),
                const SizedBox(width: 11),
                Expanded(child: Align(alignment: Alignment.topRight, child: _Big(t))),
              ]),
              const SizedBox(height: 10),
              _words(),
            ] else
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                TripBadge(t),
                const SizedBox(width: 11),
                Expanded(child: _words()),
                if (t.big.isNotEmpty) ...[
                  const SizedBox(width: 10),
                  ConstrainedBox(constraints: const BoxConstraints(maxWidth: 120), child: _Big(t)),
                ],
              ]),
            if (t.parts.isNotEmpty && !off && !t.asks) ...[const SizedBox(height: 12), _bottom(stacked, box.maxWidth)],
          ]);
          }),
        ),
      ]),
    );
    return SizeTransition(
      sizeFactor: CurvedAnimation(parent: _fold, curve: Curves.easeInOutCubic),
      child: FadeTransition(
        opacity: _fold,
        child: AppCard(children: [
          if (view == null) Semantics(label: said, child: next) else Tap(squeeze: 1, label: said, onTap: () => sl<Nav>().push(view), child: next),
          if (catching) _Options(t.options),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 15),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 10, children: [
              if (t.asks || off)
                MediaQuery.withClampedTextScaling(
                  maxScaleFactor: 1.35,
                  child: off
                      ? BigButton('Find a new trip', onTap: _findNew)
                      : Flex(direction: stacked ? Axis.vertical : Axis.horizontal, mainAxisSize: MainAxisSize.min, spacing: 10, children: [
                          for (final b in [
                            BigButton("Yes, I'm on", onTap: () => _answer(true)),
                            BigButton('No', quiet: true, onTap: () => _answer(false)),
                          ])
                            stacked ? b : Expanded(child: b),
                        ]),
                ),
              if (t.offer case final o?) HailButtons(o),
              Align(
                alignment: Alignment.centerRight,
                child: BigButton(there ? 'Done' : 'End trip', quiet: true, small: true, onTap: _ending ? null : _end),
              ),
            ]),
          ),
        ]),
      ),
    );
  }

  Widget _words() => Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 2, children: [
        Text(t.title, style: T.title),
        if (t.subtitle.isNotEmpty) Text(t.subtitle, style: T.meta),
      ]);

  Widget _bottom(bool stacked, double width) {
    // The buses are listed below when there are any to choose from.
    final also = !(t.options.isNotEmpty && t.phase.catching) && t.also.isNotEmpty, tone = also ? null : t.footTone;
    final foot = Row(children: [
      if (tone != null) LiveDot(live: tone == TripTone.live, color: toneColor(tone)),
      Expanded(child: Text(also ? t.also : t.foot, maxLines: 2, overflow: TextOverflow.ellipsis, style: T.meta)),
    ]);
    // A long place name gives way to the time after it.
    final cut = t.arrival.lastIndexOf(' ');
    final style = T.meta.copyWith(color: AppColors.text, fontWeight: FontWeight.w600);
    final arrival = Row(mainAxisSize: MainAxisSize.min, children: [
      if (cut > 0) Flexible(child: Text(t.arrival.substring(0, cut), maxLines: 1, overflow: TextOverflow.ellipsis, style: style)),
      Text(t.arrival.substring(cut < 0 ? 0 : cut), style: style),
    ]);
    if (stacked) return Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 4, children: [if (also || t.foot.isNotEmpty) foot, arrival]);
    return Row(spacing: 10, children: [Expanded(child: foot), ConstrainedBox(constraints: BoxConstraints(maxWidth: width * .45), child: arrival)]);
  }
}

/// The one number that matters now.
class _Big extends StatelessWidget {
  const _Big(this.t);
  final LiveTrip t;
  @override
  Widget build(BuildContext context) {
    if (t.big.isEmpty) return const SizedBox.shrink();
    final cut = t.big.indexOf(' '), number = cut > 0 && t.big.startsWith(RegExp(r'[~+\d]'));
    final style = T.num(29, toneColor(t.tone));
    return Column(crossAxisAlignment: CrossAxisAlignment.end, spacing: 3, children: [
      FittedBox(
        fit: BoxFit.scaleDown,
        child: number
            ? Row(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
                Roll(t.big.substring(0, cut), style: style),
                Text(t.big.substring(cut), style: T.unit),
              ])
            : Text(t.big, maxLines: 1, style: t.big.length > 4 ? T.title.copyWith(color: toneColor(t.tone)) : style),
      ),
      if (t.bigCaption.isNotEmpty) Text(t.bigCaption, textAlign: TextAlign.end, style: T.meta),
    ]);
  }
}

/// The buses that do this leg. Tapping one follows it.
class _Options extends StatelessWidget {
  const _Options(this.options);
  final List<TripOption> options;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: MediaQuery.withClampedTextScaling(
        maxScaleFactor: 1.35,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Section('Buses you can catch'),
          for (final o in options) _row(context, o, o.eta.difference(now).inSeconds.clamp(0, 1 << 20)),
        ]),
      ),
    );
  }

  Widget _row(BuildContext context, TripOption o, int eta) {
    final n = o.stopsAway, reg = o.vehicleReg ?? '';
    final away = n == null ? 'On the way' : n < 1 ? 'Next stop is yours' : '$n ${n == 1 ? 'stop' : 'stops'} away';
    final note = o.chosen ? 'Your bus' : o.catchable ? reg : 'Too soon';
    final can = o.catchable && !o.chosen;
    final row = ExcludeSemantics(
      child: AppRow(
        leading: RouteTag(o.routeNo, tagColor(o.serviceTag)),
        title: away,
        titleLines: 2,
        sub: note,
        subColor: o.chosen ? AppColors.live : null,
        trailing: EtaText(eta, size: 22, color: o.catchable ? AppColors.live : AppColors.muted),
      ),
    );
    return Tap(
      key: ValueKey(o.vehicleKey),
      selected: o.chosen,
      label: [o.routeNo, eta < 45 ? 'now' : '${minsOf(eta)} min', away, if (note.isNotEmpty) note].join(', '),
      onTap: can
          ? () {
              HapticFeedback.selectionClick();
              context.read<LiveTripCubit>().choose(o.vehicleKey);
            }
          : null,
      child: row,
    );
  }
}

extension on TripPhase {
  /// Still waiting for a bus, so another one can be picked.
  bool get catching => switch (this) {
        TripPhase.leaveSoon || TripPhase.leaveNow || TripPhase.walkToStop || TripPhase.waitBus || TripPhase.getOn || TripPhase.change ||
        TripPhase.missedBus || TripPhase.noLiveBus => true,
        _ => false,
      };
}
