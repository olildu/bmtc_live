import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/di.dart';
import '../../core/failure.dart';
import '../../core/theme.dart';
import '../../domain/entities/entities.dart';
import '../../domain/logic/plan_logic.dart';
import '../../domain/logic/route_logic.dart';
import '../../domain/usecases/usecases.dart';
import '../access.dart';
import '../kit/icons.dart';
import '../kit/motion.dart';
import '../kit/problem.dart';
import '../kit/sprites.dart';
import '../kit/widgets.dart';
import '../map/map_scene.dart';
import '../nearby/nearby_page.dart';
import '../saved_cubit.dart';
import '../shell/nav.dart';
import '../timetable/timetable_cubits.dart';
import '../timetable/timetable_grid.dart';
import '../tracking/tracking_cubit.dart';
import 'rail.dart';
import 'route_cubit.dart';

/// A route: every bus on it, or one bus being followed, against your stop.
class RouteView extends StatefulWidget {
  const RouteView(this.ref, {super.key});
  final RouteRef ref;
  @override
  State<RouteView> createState() => _RouteViewState();
}

class _RouteViewState extends State<RouteView> {
  late final _cubit = RouteCubit(widget.ref.routeId, focusBusKey: widget.ref.busKey, focusStopId: widget.ref.stopId)..load();
  bool _timetable = false, _all = false;

  /// Keeps the button in place while its bus drives through, though the bus is already tracked by then.
  bool _riding = false;

  /// The stop whose coming buses the map has framed. Arrivals load after the buses, and only then can they be framed.
  String? _framed;
  final _opened = DateTime.now();

  @override
  void dispose() {
    _cubit.close();
    super.dispose();
  }

  Future<void> _reverse(RouteInfo r) async {
    try {
      final no = routeNo(r.name), back = otherDirection(r, await sl<SearchRoutes>()(no));
      if (!mounted) return;
      if (back == null) return toast(context, 'No return route listed for $no');
      sl<Nav>().replace(RouteRef(back.id, no: no, to: back.to));
    } catch (e) {
      if (mounted) showFailure(context, Failure.from(e), what: 'Could not find the other direction');
    }
  }

  Future<VoidCallback?> _track(RouteState s, {String? key}) async {
    _riding = true;
    final err = await _cubit.track(vehicleKey: key, alertMins: sl<SavedCubit>().state.alertMins);
    final no = routeNo(s.route!.name), done = err == null ? await trackedText(no) : '';
    if (!mounted) return null;
    return () {
      setState(() => _riding = false);
      if (err != null) return showFailure(context, err, what: 'Could not track $no');
      toast(context, done);
      sl<Nav>().go(AppTab.tracking);
    };
  }

  @override
  Widget build(BuildContext context) => BlocBuilder<RouteCubit, RouteState>(
        bloc: _cubit,
        builder: (context, s) {
          final r = s.route, ref = widget.ref;
          final no = r == null ? ref.no : routeNo(r.name), to = r?.to ?? ref.to;
          final top = TopBar.back(context, children: [
            if (no.isNotEmpty) RouteTag.bus(no, tags: r?.tags ?? const [], small: true),
            Expanded(child: Text(to, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16))),
            if (r != null) ...[
              IconTap('swap', spin: true, label: 'Other direction', width: 34, onTap: () => _reverse(r)),
              BlocBuilder<SavedCubit, dynamic>(
                bloc: sl<SavedCubit>(),
                builder: (context, _) {
                  final on = sl<SavedCubit>().state.routes.contains(no);
                  return IconTap('star',
                      label: on ? 'Remove $no from saved' : 'Save $no',
                      width: 38,
                      filled: on,
                      color: on ? const Color(0xFFF0C93A) : AppColors.text, onTap: () {
                    sl<SavedCubit>().toggleRoute(no, to: r.to);
                    toast(context, on ? '$no removed' : '$no saved');
                  });
                },
              ),
            ],
          ]);
          if (r == null) {
            return MapView(scene: const MapScene(), top: top, header: const SizedBox.shrink(), children: [
              if (s.error != null) Problem(s.error!, what: 'Could not load this route', onRetry: _cubit.load) else const Loading()
            ]);
          }
          return _build(context, s, r, no, top);
        },
      );

  Widget _build(BuildContext context, RouteState s, RouteInfo r, String no, Widget top) {
    final tag = serviceTag(no, r.tags), color = tagColor(tag), stop = s.yourStop, f = s.followed;
    final si = stop == null ? -1 : r.stops.indexWhere((x) => x.id == stop.id);
    final arr = s.arrivals, mine = f == null ? null : arr.where((a) => a.vehicleKey == s.followKey).firstOrNull;
    final passed = f != null && si >= 0 && f.nextIndex > si, stale = f?.stale ?? false, lost = s.followKey != null && f == null;
    final finding = lost && DateTime.now().difference(_opened).inSeconds < 6;
    final etas = {for (final u in s.upcoming) u.stop.id: u.eta};
    final shape = r.shape.length > 1 ? r.shape : [for (final p in r.stops) [p.lat, p.lon]];
    final leg = f != null && stop != null && !passed
        ? sliceShape(shape, Stop(id: '', name: '', lat: f.bus.lat, lon: f.bus.lon), stop)
        : const <List<double>>[];
    final from = _all
        ? 0
        : f != null
            ? (f.nextIndex - 1).clamp(0, r.stops.length)
            : si < 0
                ? 0
                : (si - 9).clamp(0, r.stops.length);
    final at = <int, RouteBus>{for (final b in s.buses.reversed) if (f == null || b.bus.key == f.bus.key) b.nextIndex: b};
    final silent = s.buses.where((b) => b.stale).length;
    // Once a bus is followed, the stops show only that bus.
    final waiting = f == null ? s.waiting : const <WaitingBus>[];
    final tracked = context.watch<TrackingCubit>().state.any((t) => t.boardStop.id == stop?.id && t.routeNo == no && (f == null || t.vehicleKey == f.bus.key));

    final title = f != null
        ? passed
            ? 'This bus has left your stop'
            : stale
                ? 'This bus went silent'
                : mine == null
                    ? 'Following ${f.bus.vNo}'
                    : mine.eta < 45
                        ? 'At ${stop!.name} now'
                        : '${minsOf(mine.eta)} min to ${stop!.name}'
        : finding
            ? 'Finding your bus'
            : lost
            ? 'This bus is out of contact'
            : stop == null
                ? '${s.buses.length - silent} live ${s.buses.length - silent == 1 ? 'bus' : 'buses'} on this route'
                : arr.isEmpty
                    ? 'No live bus to ${stop.name}'
                    : '${arr.length} ${arr.length == 1 ? 'bus' : 'buses'} coming to ${stop.name}';
    final coming = [for (final a in arr.take(2)) if (a.bus case final b?) (lat: b.lat, lon: b.lon)];
    if (stop != null && coming.isNotEmpty) _framed = stop.id;
    final age = f == null ? 0 : DateTime.now().difference(f.bus.ts).inSeconds;

    return MapView(
      scene: MapScene(
        key: 'route${r.id}${stop?.id}${s.followKey}${f == null && s.buses.isEmpty}${_framed == stop?.id}',
        fit: [
          if (stop != null) (lat: stop.lat, lon: stop.lon),
          if (f != null)
            (lat: f.bus.lat, lon: f.bus.lon)
          else if (coming.isNotEmpty)
            ...coming
          // Without a bus on its way to the stop, the whole route, so that its other buses are in view.
          else if (stop == null || s.buses.isNotEmpty)
            for (final p in r.stops) (lat: p.lat, lon: p.lon),
        ],
        lines: [
          SceneLine(shape, color, opacity: f == null ? .75 : .3),
          if (leg.length > 1) SceneLine(leg, color, width: 6),
        ],
        stops: [for (final p in r.stops) (id: p.id, lat: p.lat, lon: p.lon)],
        pin: stop == null ? null : (lat: stop.lat, lon: stop.lon),
        buses: [
          for (final b in s.buses) sceneBus(b.bus, no, tags: r.tags, label: b.bus.key == s.followKey, selected: true, faded: b.stale || (f != null && b.bus.key != s.followKey)),
          for (final w in waiting) sceneBus(w.bus, no, tags: r.tags, label: false, faded: w.quiet),
        ],
        onBus: (k) {
          if (s.waiting.any((w) => w.bus.key == k)) return;
          _cubit.follow(k == s.followKey ? null : k);
        },
        onStop: (id) => _cubit.setYourStop(r.stops.firstWhere((x) => x.id == id)),
      ),
      top: top,
      header: _timetable
          ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('$no timetable', style: T.title),
              const Text('Scheduled, not live', style: T.meta),
              const SizedBox(height: 4),
              AppChip('Back to live buses', leading: Vehicle(tag, dir: 's', scale: .9), onTap: () => setState(() => _timetable = false)),
            ])
          : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, maxLines: 2, overflow: TextOverflow.ellipsis, style: T.title),
              Row(children: [
                if (f != null) LiveDot(live: !stale),
                Expanded(
                  child: Text(
                      f != null
                          ? '${f.bus.vNo}, ${stale ? 'last seen ${minsOf(age)} min ago' : f.bus.halted ? 'stopped' : age < 5 ? 'updated now' : 'updated $age sec ago'}'
                          : 'From ${r.from}. Tap a stop to change yours.',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: T.meta),
                ),
              ]),
              const SizedBox(height: 4),
              Row(children: [
                Expanded(
                  child: ShaderMask(
                    shaderCallback: (b) => const LinearGradient(colors: [Colors.white, Colors.white, Colors.transparent], stops: [0, .92, 1]).createShader(b),
                    child: ClipRect(
                      child: Chips(children: [
                        AppChip('All', on: s.followKey == null, onTap: () => _cubit.follow(null)),
                        for (final a in arr.take(6))
                          AppChip(a.eta < 45 ? 'Now' : '${minsOf(a.eta)} min', on: a.vehicleKey == s.followKey, onTap: () => _cubit.follow(a.vehicleKey)),
                      ]),
                    ),
                  ),
                ),
                Tap(
                  onTap: () => setState(() => _timetable = true),
                  child: const SizedBox(
                    height: 44,
                    child: Row(children: [
                      SizedBox(width: 10),
                      AppIcon('clock', size: 18, color: AppColors.accent),
                      SizedBox(width: 6),
                      Text('Timetable', style: TextStyle(color: AppColors.accent, fontSize: 14, fontWeight: FontWeight.w500)),
                    ]),
                  ),
                ),
              ]),
            ]),
      cta: tracked && !_riding
              ? BigButton('Tracking this bus', quiet: true, onTap: () => sl<Nav>().go(AppTab.tracking))
              : RideButton(
                  stop == null
                      ? 'Pick your stop to track'
                      : f == null || passed || stale
                          ? 'Track the next bus'
                          : 'Track to ${stop.name.length > 19 ? 'your stop' : stop.name}',
                  livery: tag,
                  onRide: stop == null || arr.isEmpty
                      ? null
                      : () => _track(s, key: f == null || passed || stale ? arr.where((a) => a.vehicleKey != s.followKey).firstOrNull?.vehicleKey ?? arr.first.vehicleKey : null),
                ),
      children: _timetable
          ? [
              BlocProvider(
                key: ValueKey(stop?.id),
                create: (_) => TimetableCubit(routeNo: no, to: r.to, stop: stop)..load(),
                child: const TimetableGrid(),
              )
            ]
          : [
              if (liveDown) Notice(const Failure.of(FailureKind.liveDown)),
              if (silent > 0 && f == null)
                Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Text('$silent ${silent == 1 ? 'bus went silent and is' : 'buses went silent and are'} shown faded.', style: T.meta)),
              if (from > 0 && waiting.isNotEmpty)
                Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Text(_waitingAt(waiting, r.stops.first.name), style: T.meta)),
              if (from > 0)
                Tap(
                    onTap: () => setState(() => _all = true),
                    child: SizedBox(
                        height: 44,
                        child: Align(alignment: Alignment.centerLeft, child: Text('Show $from earlier ${from == 1 ? 'stop' : 'stops'}', style: T.meta)))),
              for (var i = from; i < r.stops.length; i++)
                () {
                  final p = r.stops[i], b = at[i], me = i == si, gone = f != null && i < f.nextIndex, wait = i == 0 ? waiting : const <WaitingBus>[];
                  final eta = f == null ? (me ? arr.firstOrNull?.eta : null) : etas[p.id];
                  final busNote = b != null && f == null
                      ? b.stale
                          ? '${b.bus.vNo}, last seen ${minsOf(DateTime.now().difference(b.bus.ts).inSeconds)} min ago'
                          : b.bus.vNo
                      : null;
                  final notes = [if (me) 'Your stop' else ?busNote, if (wait.isNotEmpty) _waitingNote(wait)];
                  return RailStop(
                    name: p.name,
                    note: notes.isEmpty ? null : notes.join(', '),
                    mine: me,
                    passed: gone,
                    first: i == from,
                    last: i == r.stops.length - 1,
                    color: gone || i > si && si >= 0 ? AppColors.line2 : color,
                    vehicle: b != null
                        ? Vehicle(tag, dir: 's', scale: 1.25, opacity: b.stale ? .4 : 1)
                        : wait.isEmpty
                            ? null
                            : Vehicle(tag, dir: 's', scale: 1.25, opacity: wait.every((w) => w.quiet) ? .4 : 1),
                    trailing: gone
                        ? const Text('passed', style: T.meta)
                        : eta == null
                            ? null
                            : EtaText(eta, size: 18, unit: false, color: me ? AppColors.live : AppColors.text),
                    onTap: () => _cubit.setYourStop(p),
                  );
                }(),
            ],
    );
  }
}

/// Buses that went quiet are only counted when no other waits: they may have left.
String _waitingNote(List<WaitingBus> w) {
  final here = w.where((b) => !b.quiet).toList();
  if (here.isNotEmpty) return here.length > 1 ? '${here.length} buses waiting here' : '${here.single.bus.vNo} waiting here';
  if (w.length > 1) return '${w.length} buses last seen here';
  return '${w.single.bus.vNo}, last seen here ${minsOf(DateTime.now().difference(w.single.bus.ts).inSeconds)} min ago';
}

String _waitingAt(List<WaitingBus> w, String stop) {
  final here = w.where((b) => !b.quiet).length, n = here > 0 ? here : w.length;
  return '$n ${n == 1 ? 'bus' : 'buses'} ${here > 0 ? 'waiting' : 'last seen'} at $stop';
}
