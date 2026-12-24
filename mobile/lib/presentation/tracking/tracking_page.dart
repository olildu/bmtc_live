import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/di.dart';
import '../../core/failure.dart';
import '../../core/theme.dart';
import '../../domain/entities/entities.dart';
import '../../domain/entities/live_trip.dart';
import '../../domain/logic/live_logic.dart';
import '../../domain/usecases/usecases.dart';
import '../access.dart';
import '../kit/icons.dart';
import '../kit/motion.dart';
import '../kit/problem.dart';
import '../kit/street.dart';
import '../kit/widgets.dart';
import '../map/map_scene.dart';
import '../nearby/nearby_cubit.dart';
import '../settings/settings_page.dart';
import '../shell/nav.dart';
import '../trip/live_trip_card.dart';
import '../trip/live_trip_cubit.dart';
import 'tracking_cubit.dart';

class TrackingPage extends StatefulWidget {
  const TrackingPage({super.key});
  @override
  State<TrackingPage> createState() => _TrackingPageState();
}

class _TrackingPageState extends State<TrackingPage> {
  /// Each bus keeps its street while it is tracked; a new one takes the first free street.
  static final _streets = <String, Street>{};

  static Street _streetOf(TrackedBus b, List<TrackedBus> all) {
    _streets.removeWhere((id, _) => !all.any((o) => o.id == id));
    return _streets[b.id] ??= Street.values.firstWhere((s) => !_streets.containsValue(s), orElse: () => Street.values.first);
  }

  final _trip = sl.isRegistered<WatchTrip>() ? LiveTripCubit() : null;
  late final Timer _tick = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));

  /// Looked at again when the user comes back, perhaps from Settings.
  late final _life = AppLifecycleListener(onResume: _look);
  Set<FailureKind> _off = const {};

  /// The user has read that the last trip ran too long.
  static bool _readEnd = false;

  Future<void> _look() async {
    final off = await missingAccess();
    if (mounted) setState(() => _off = off);
  }

  @override
  void initState() {
    super.initState();
    _tick;
    _life;
    _look();
  }

  /// The one thing switched off that matters most here.
  Widget? _notice({required bool trip}) {
    final (kind, body) = _off.contains(FailureKind.locationOff) || _off.contains(FailureKind.locationDenied)
        ? (
            _off.contains(FailureKind.locationOff) ? FailureKind.locationOff : FailureKind.locationDenied,
            trip ? 'Turn on location so the trip can follow you.' : 'Turn it on so tracking keeps going while your phone is locked.',
          )
        : _off.contains(FailureKind.notificationsOff)
        ? (
            FailureKind.notificationsOff,
            trip ? 'Turn them on in Settings to be told when to leave and get off.' : 'Turn them on in Settings to be told when your bus is close.',
          )
        : _off.contains(FailureKind.liveCardOff)
        ? (
            FailureKind.liveCardOff,
            '${trip ? 'Your trip still runs here.' : 'Tracking still works here.'} To see it on your lock screen, turn on Live Activities in Settings.',
          )
        : (null, '');
    return kind == null ? null : Notice(Failure.of(kind), body: body);
  }

  @override
  void dispose() {
    _tick.cancel();
    _life.dispose();
    _trip?.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => switch (_trip) {
    null => _page(null),
    final c => BlocProvider.value(
      value: c,
      child: BlocBuilder<LiveTripCubit, LiveTrip?>(builder: (_, trip) => _page(trip)),
    ),
  };

  Widget _page(LiveTrip? trip) {
    if (trip != null) _readEnd = false;
    final ended = trip == null && !_readEnd && (_trip?.timedOut ?? false);
    return SceneBinder(
    host: sl<Nav>().map,
    scene: const MapScene(hidden: true),
    child: ColoredBox(
      color: AppColors.bg,
      child: SafeArea(
        bottom: false,
        child: BlocBuilder<TrackingCubit, List<TrackedBus>>(
          builder: (context, list) => ListView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
            children: [
              Row(
                children: [
                  const Expanded(child: Text('Tracking', style: T.large)),
                  IconTap(
                    'gear',
                    label: 'Settings',
                    onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const SettingsPage())),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              if (trip != null) LiveTripCard(trip, key: ObjectKey(_trip?.trip)),
              if (ended)
                Notice(
                  const Failure.of(FailureKind.notNow, title: 'Your trip ended', message: 'Trips stop after 4 hours. Plan it again if you are still on your way.'),
                  actions: [
                    BigButton('Plan a trip', quiet: true, small: true, onTap: () => sl<Nav>().go(AppTab.plan)),
                    BigButton('OK', quiet: true, small: true, onTap: () => setState(() => _readEnd = true)),
                  ],
                ),
              if (trip != null || list.isNotEmpty) ?_notice(trip: trip != null),
              if (list.isEmpty && trip == null)
                AppCard(
                  children: [
                    const StreetScene(height: 80, clouds: 14),
                    Padding(
                      padding: const EdgeInsets.all(18),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('No buses tracked yet', style: T.title),
                          const SizedBox(height: 8),
                          const Text(
                            'Pick a bus and tap Track. It drives into this street as it gets closer, and shows on your lock screen.',
                            style: T.soft,
                          ),
                          const SizedBox(height: 16),
                          RideButton(
                            'Find a bus near me',
                            onRide: () async =>
                                () => sl<Nav>().go(AppTab.nearby),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              for (final b in list.reversed) _TrackedCard(b, _streetOf(b, list), key: ValueKey(b.id)),
              if (list.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: Text(
                    '${list.length} of $maxTracked.${_off.contains(FailureKind.liveCardOff) ? '' : ' Each bus also shows on your lock screen while the app runs in the background.'}',
                    textAlign: TextAlign.center,
                    style: T.meta,
                  ),
                ),
            ],
          ),
        ),
      ),
    ),
    );
  }
}

class _TrackedCard extends StatefulWidget {
  const _TrackedCard(this.b, this.street, {super.key});
  final Street street;
  final TrackedBus b;
  @override
  State<_TrackedCard> createState() => _TrackedCardState();
}

class _TrackedCardState extends State<_TrackedCard> with TickerProviderStateMixin {
  static final _arrived = <String>{};
  late final _in = AnimationController(vsync: this, duration: const Duration(milliseconds: 1300), value: 1);
  late final _out = AnimationController(vsync: this, duration: const Duration(milliseconds: 620));
  late final _fold = AnimationController(vsync: this, duration: const Duration(milliseconds: 320), value: 1);
  bool _first = true;
  int? _lastEta;
  TrackedBus get b => widget.b;

  /// The bus rolls in the first time its card is shown.
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_first) return;
    _first = false;
    if (b.state.status == BusStatus.departed) _out.value = 1;
    if (_arrived.add(b.id) && !isStill(context)) _in.forward(from: 0);
  }

  /// And drives past the stop when it leaves.
  @override
  void didUpdateWidget(_TrackedCard old) {
    super.didUpdateWidget(old);
    if (b.state.status == BusStatus.departed && _out.value == 0) isStill(context) ? _out.value = 1 : _out.forward();
  }

  @override
  void dispose() {
    _in.dispose();
    _out.dispose();
    _fold.dispose();
    super.dispose();
  }

  Future<void> _stop() async {
    final cubit = context.read<TrackingCubit>();
    HapticFeedback.mediumImpact();
    toast(context, 'Stopped tracking ${b.routeNo}');
    if (!isStill(context)) {
      try {
        await _out.forward().orCancel;
        await _fold.reverse().orCancel;
      } catch (_) {}
    }
    await cubit.stop(b.id);
  }

  void _alert(BuildContext context) => showModalBottomSheet<void>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, set) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 16,
            children: [
              Text('Alert me before ${b.routeNo} arrives', style: T.title),
              Segments(
                items: const {2: '2 min', 5: '5 min', 10: '10 min'},
                value: b.alertMins,
                onChanged: (m) async {
                  await sl<SetTrackAlert>()(b.id, m);
                  set(() {});
                },
              ),
              BigButton('Done', onTap: () => Navigator.of(ctx).pop()),
            ],
          ),
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final s = b.state, now = DateTime.now();
    final eta = s.eta?.difference(now).inSeconds.clamp(0, 1 << 20);
    final age = now.difference(s.updatedAt).inSeconds;
    final gone = s.status == BusStatus.departed, none = s.status == BusStatus.noBus;
    final old = !gone && !none && eta != null && age > staleAfter.inSeconds;
    final here = context.select<NearbyCubit, dynamic>((c) => c.state.here);
    final walk = here == null ? null : walkSecs(here.lat as double, here.lon as double, b.boardStop.lat, b.boardStop.lon);
    final leave = eta == null || walk == null || walk > 2700 ? null : ((eta - walk) / 60).round();
    final n = s.stopsAway;
    final line = gone
        ? 'Left ${b.boardStop.name}'
        : none
        ? 'No live bus to ${b.boardStop.name} right now'
        : eta == null
        ? 'Looking for the bus'
        : old
        ? 'Not live, last seen ${minsOf(age)} min ago'
        : s.status == BusStatus.arriving
        ? 'At ${b.boardStop.name}'
        : [if (n != null) n < 1 ? 'Next stop is yours' : '$n ${n == 1 ? 'stop' : 'stops'} away', ?s.vehicleReg].join(', ');
    _lastEta = eta ?? _lastEta;
    return SizeTransition(
      sizeFactor: CurvedAnimation(parent: _fold, curve: Curves.easeInOutCubic),
      child: FadeTransition(
        opacity: _fold,
        child: AppCard(children: [
          Tap(
            squeeze: 1,
            label: 'Open ${b.routeNo} on the map',
            onTap: () =>
                sl<Nav>().push(RouteRef(b.routeIds.first, busKey: b.vehicleKey, stopId: b.boardStop.id, no: b.routeNo, to: b.headsign)),
            child: AnimatedBuilder(
              animation: Listenable.merge([_in, _out]),
              builder: (_, _) => StreetScene(
                street: widget.street,
                livery: none || _out.value == 1 ? null : b.serviceTag,
                eta: gone ? 0 : eta ?? _lastEta,
                shift: 130 * (1 - glide.transform(_in.value)) - 175 * Curves.easeInCubic.transform(_out.value),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 13, 16, 15),
            child: Column(
              children: [
                Row(
                  children: [
                    RouteTag(b.routeNo, tagColor(b.serviceTag)),
                    const SizedBox(width: 11),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(b.headsign, maxLines: 1, overflow: TextOverflow.ellipsis, style: T.item),
                          Row(
                            children: [
                              LiveDot(live: !old && !none && !gone),
                              Expanded(
                                child: Text(line, maxLines: 1, overflow: TextOverflow.ellipsis, style: T.meta),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    if (gone)
                      const Text('Gone', style: T.meta)
                    else if (!none && eta != null)
                      EtaText(eta, color: old ? AppColors.muted : AppColors.live),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  spacing: 10,
                  children: [
                    Expanded(
                      child: Text(
                        gone || none || old || leave == null ? '' : (leave < 1 ? 'Leave now' : 'Leave in $leave min'),
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          height: 1.2,
                          color: (leave ?? 9) < 1 ? AppColors.warn : AppColors.live,
                        ),
                      ),
                    ),
                    BigButton(
                      '${b.alertMins} min',
                      quiet: true,
                      small: true,
                      leading: const AppIcon('bell', size: 18, color: AppColors.text),
                      onTap: () => _alert(context),
                    ),
                    BigButton('Stop', quiet: true, small: true, onTap: _out.isAnimating ? null : _stop),
                  ],
                ),
              ],
            ),
          ),
        ]),
      ),
    );
  }
}
