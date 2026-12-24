import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/di.dart';
import '../../core/failure.dart';
import '../../core/theme.dart';
import '../../core/walking.dart';
import '../../domain/entities/entities.dart';
import '../../domain/entities/metro.dart';
import '../../domain/logic/live_logic.dart';
import '../../domain/logic/nearby_logic.dart';
import '../../domain/usecases/usecases.dart';
import '../access.dart';
import '../kit/icons.dart';
import '../kit/motion.dart';
import '../kit/problem.dart';
import '../kit/widgets.dart';
import '../map/map_scene.dart';
import '../metro/metro_host.dart';
import '../search/place_search_page.dart';
import '../shell/nav.dart';
import 'nearby_cubit.dart';

SceneBus sceneBus(LiveBus b, String no, {List<String> tags = const [], bool label = true, bool faded = false, bool selected = false}) => SceneBus(
    key: b.key, lat: b.lat, lon: b.lon, bearing: b.bearing, tag: serviceTag(no, tags), label: label ? no : '', faded: faded, selected: selected);

void openRow(NearbyRow r, [Arrival? a]) => sl<Nav>().push(RouteRef(a?.routeId ?? r.arrivals.firstOrNull?.routeId ?? r.routeIds.first,
    busKey: a?.vehicleKey, stopId: r.boardStop.id, no: r.routeNo, to: r.headsign));

class NearbyPage extends StatefulWidget {
  const NearbyPage({super.key});
  @override
  State<NearbyPage> createState() => _NearbyPageState();
}

class _NearbyPageState extends State<NearbyPage> {
  static final _shapes = <String, List<List<double>>>{};

  /// The road line of the first two buses, loaded once each.
  List<SceneLine> _lines(Iterable<NearbyRow> rows) => [
        for (final r in rows)
          if (r.arrivals.first.routeId case final id)
            if (_shapes[id] case final s?)
              SceneLine(s, tagColor(serviceTag(r.routeNo, r.tags)), opacity: .85)
            else
              ...() {
                _shapes[id] = const [];
                sl<GetRoute>()(id).then((x) {
                  _shapes[id] = x.shape;
                  if (mounted) setState(() {});
                }).catchError((_) {
                  _shapes.remove(id);
                });
                return const <SceneLine>[];
              }(),
      ];

  static int _radius = 1000;
  static bool _metro = true;

  Widget _in(int i, NearbyRow r, bool live) =>
      Enter(key: ValueKey('${r.routeNo}${r.headsign}${r.boardStop.id}'), id: 'row${r.routeNo}${r.headsign}${r.boardStop.id}', index: i, child: RouteRow(r, first: i == 0, live: live));

  @override
  Widget build(BuildContext context) {
    final nav = sl<Nav>(), cubit = context.read<NearbyCubit>();
    return BlocBuilder<NearbyCubit, NearbyState>(
      builder: (context, s) => MetroHost(
        builder: (context, net, now) {
          final at = s.center;
          final rows = [for (final r in s.rows) if (r.walkSecs <= walkTime(_radius.toDouble())) r];
          final live = [for (final r in rows) if (r.arrivals.isNotEmpty) r], quiet = rows.length - live.length;
          final shown = {for (final r in live) for (final a in r.arrivals.take(2)) a.vehicleKey: r};
          final stops = {for (final r in rows) r.boardStop.id: r.boardStop};
          final off = s.noLocation && !s.isArea;
          final stations = !_metro || at == null || net == null ? const <({MetroStation station, double metres})>[] : net.near(at.lat, at.lon).take(2).toList();
          final trains = [
            for (final st in stations)
              for (final d in net!.departures(st.station.id, now.add(Duration(seconds: walkTime(st.metres))), n: 1))
                if (d.times.isNotEmpty) _TrainRow(st, d, now),
          ].take(3);
          final close = [for (final r in live.take(2)) ?r.arrivals.first.bus];
          return MapView(
            locate: false,
            scene: MapScene(
              key: 'near$at$_radius${close.isEmpty}',
              fit: [
                ?at,
                if (at != null)
                  for (final b in close)
                    if (distanceM(at.lat, at.lon, b.lat, b.lon) < 1500) (lat: b.lat, lon: b.lon),
              ],
              metro: _metro,
              lines: _lines(live.take(2)),
              stops: [for (final p in stops.values) (id: p.id, lat: p.lat, lon: p.lon)],
              buses: [
                for (final b in s.buses)
                  if (shown[b.bus.key] case final r?) sceneBus(b.bus, b.routeNo, tags: r.tags),
              ],
              onBus: (k) {
                final r = shown[k];
                if (r != null) openRow(r, r.arrivals.where((a) => a.vehicleKey == k).firstOrNull);
              },
              onStop: (id) => nav.push(StopRef(stops[id]!)),
            ),
            top: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              TopBar(
                onTap: () => goWhereTo(context),
                children: const [
                  _Find(),
                  Text('Where to?', style: TextStyle(fontSize: 17, color: AppColors.soft)),
                ],
              ),
              const SizedBox(height: 6),
              Chips(children: [
                for (final (m, t) in const [(500, '500 m'), (1000, '1 km'), (2000, '2 km')])
                  AppChip(t, on: _radius == m, floating: true, onTap: () => setState(() => _radius = m)),
                AppChip('Metro', on: _metro, floating: true, onTap: () => setState(() => _metro = !_metro)),
              ]),
              ValueListenableBuilder(
                valueListenable: nav.map.movedTo,
                builder: (context, moved, _) => Row(children: [
                  const SizedBox(width: 46),
                  Expanded(
                    child: Center(
                      child: moved == null
                          ? null
                          : Enter(
                              from: const Offset(0, -10),
                              child: AppChip('Search this area',
                                  on: true, icon: 'find', floating: true, onTap: () => cubit.loadAround(moved.lat, moved.lon))),
                    ),
                  ),
                  LocateButton(onTap: () => s.isArea || s.here == null ? cubit.load() : nav.map.refit()),
                ]),
              ),
            ]),
            header: off || s.error != null && live.isEmpty
                ? const SizedBox.shrink()
                : Row(children: [
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(s.stopName == null ? (s.loading ? 'Finding buses near you' : 'Near you') : (s.isArea ? 'Around ${s.stopName}' : s.stopName!),
                            maxLines: 1, overflow: TextOverflow.ellipsis, style: T.title),
                        Row(children: [
                          LiveDot(live: s.error == null && !liveDown),
                          Flexible(
                              child: Text(
                                  s.error != null || liveDown
                                      ? 'Not live right now'
                                      : s.isArea
                                      ? 'Live in the area you picked'
                                      : rows.isEmpty
                                          ? 'Live'
                                          : 'Live, ${minsOf(rows.map((r) => r.walkSecs).reduce((a, b) => a < b ? a : b))} min walk',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: T.meta)),
                        ]),
                      ]),
                    ),
                    if (s.isArea)
                      AppChip('Back to me', onTap: cubit.load)
                    else if (stops.isNotEmpty && at != null)
                      AppChip('All at this stop', onTap: () => nav.push(StopRef(nearestStop(stops.values, at)!))),
                  ]),
            children: [
              if (off)
                Problem(s.error ?? const Failure.of(FailureKind.locationOff),
                    body: s.error?.fix == Fix.retry
                        ? 'Try again near a window, or move the map and search an area.'
                        : '${s.error?.kind == FailureKind.locationDenied ? 'Allow it' : 'Turn on Location Services'} in Settings to see the buses near you, or move the map and search an area.',
                    onRetry: cubit.load)
              else if (s.error != null && live.isEmpty)
                Problem(s.error!, what: 'Could not load buses', onRetry: cubit.retry)
              else if (s.loading && live.isEmpty)
                const Loading()
              else ...[
                if (s.error != null) Notice(s.error!, what: 'Could not load buses', body: 'These are the buses from before.', onRetry: cubit.retry),
                if (live.isEmpty && liveDown)
                  Problem(const Failure.of(FailureKind.liveDown), onRetry: cubit.retry)
                else if (live.isEmpty)
                  Empty('No buses nearby', 'Nothing is running within ${_radius < 1000 ? '$_radius m' : '${_radius ~/ 1000} km'} right now.',
                      actions: [if (_radius < 2000) BigButton('Look within 2 km', onTap: () => setState(() => _radius = 2000))]),
                for (final (i, r) in live.take(3).indexed) _in(i, r, s.error == null && !liveDown),
                for (final (i, t) in trains.indexed) Enter(id: 'train$i', index: 3 + i, child: t),
                for (final (i, r) in live.skip(3).indexed) _in(i + 6, r, s.error == null && !liveDown),
                if (quiet > 0 && !liveDown)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Text('$quiet more ${quiet == 1 ? 'route' : 'routes'} here with no live bus right now.', style: T.meta),
                  ),
              ],
            ],
          );
        },
      ),
    );
  }
}

class _Find extends StatelessWidget {
  const _Find();
  @override
  Widget build(BuildContext context) => const AppIcon('find', size: 18, color: AppColors.soft);
}

class _TrainRow extends StatelessWidget {
  const _TrainRow(this.at, this.d, this.now);
  final ({MetroStation station, double metres}) at;
  final MetroDeparture d;
  final DateTime now;
  @override
  Widget build(BuildContext context) => AppRow(
        leading: RouteTag.metro(d.lineName),
        title: d.to,
        sub: '${at.station.name} metro, ${minsOf(walkTime(at.metres))} min walk',
        trailing: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
          EtaText(d.times.first.difference(now).inSeconds, color: AppColors.text),
          const Text('scheduled', style: T.meta),
        ]),
        onTap: () => sl<Nav>().push(StationRef(at.station.id)),
      );
}

/// One route at one stop: the first bus you can catch, when to leave, and the one after.
class RouteRow extends StatelessWidget {
  const RouteRow(this.r, {super.key, this.first = false, this.live = true});
  final NearbyRow r;

  /// Without [live], these are the minutes from before the connection went.
  final bool first, live;

  @override
  Widget build(BuildContext context) {
    final a = r.catchable ?? r.arrivals.firstOrNull, ok = r.catchable != null;
    final i = a == null ? -1 : r.arrivals.indexOf(a);
    final then = i >= 0 && i + 1 < r.arrivals.length ? r.arrivals[i + 1] : null;
    final leave = a == null ? 0 : ((a.eta - r.walkSecs) / 60).round();
    final far = r.walkSecs > 360 ? ', from ${r.boardStop.name}' : '';
    return AppRow(
      first: first,
      leading: RouteTag.bus(r.routeNo, tags: r.tags),
      title: r.headsign,
      sub: a == null
          ? 'No live bus right now'
          : !ok
              ? 'Too close to catch, ${minsOf(r.walkSecs)} min walk'
              : leave <= 0
                  ? 'Leave now$far'
                  : 'Leave in $leave min$far',
      subColor: ok && leave <= 1 ? AppColors.warn : null,
      trailing: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
        EtaText(a?.eta, color: ok && live ? AppColors.live : AppColors.muted),
        if (then != null) Text('then ${minsOf(then.eta)}', style: T.meta),
      ]),
      onTap: () => openRow(r, a),
    );
  }
}
