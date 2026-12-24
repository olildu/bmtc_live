import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/failure.dart';
import '../../core/theme.dart';
import '../../domain/entities/entities.dart';
import '../../domain/logic/live_logic.dart';
import '../access.dart';
import '../kit/problem.dart';
import '../kit/widgets.dart';
import '../map/map_scene.dart';
import 'nearby_cubit.dart';
import 'nearby_page.dart';

/// Every bus coming to one stop.
class StopView extends StatelessWidget {
  const StopView(this.stop, {super.key, this.here});
  final Stop stop;
  final LatLon? here;

  @override
  Widget build(BuildContext context) {
    final me = here;
    return BlocProvider(
      create: (_) => NearbyCubit()..loadAround(stop.lat, stop.lon),
      child: BlocBuilder<NearbyCubit, NearbyState>(builder: (context, s) {
        final rows = [for (final r in s.rows) if (r.boardStop.name == stop.name) r];
        final all = [for (final r in rows) for (final a in r.arrivals.take(3)) (r: r, a: a)]..sort((x, y) => x.a.eta.compareTo(y.a.eta));
        final near = all.where((e) => e.a.bus != null).take(8).toList();
        return MapView(
          scene: MapScene(
            key: 'stop${stop.id}${near.isEmpty}',
            fit: [(lat: stop.lat, lon: stop.lon), ?me, for (final e in near.take(2)) (lat: e.a.bus!.lat, lon: e.a.bus!.lon)],
            pin: (lat: stop.lat, lon: stop.lon),
            buses: [for (final e in near) sceneBus(e.a.bus!, e.r.routeNo, tags: e.r.tags)],
            onBus: (k) {
              final e = near.where((e) => e.a.vehicleKey == k).firstOrNull;
              if (e != null) openRow(e.r, e.a);
            },
          ),
          top: TopBar.back(context, children: [
            Expanded(child: Text(stop.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 17)))
          ]),
          header: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(stop.name, style: T.title),
            Row(children: [
              LiveDot(live: s.error == null && !liveDown),
              Expanded(
                child: Text(
                    [
                      if (me != null) '${minsOf(walkSecs(me.lat, me.lon, stop.lat, stop.lon))} min walk',
                      if (rows.isNotEmpty) '${rows.length} ${rows.length == 1 ? 'route stops' : 'routes stop'} here',
                      if (s.error != null || liveDown) 'Not live right now' else if (me == null && rows.isEmpty) 'Live',
                    ].join(', '),
                    style: T.meta),
              ),
            ]),
          ]),
          children: [
            if (s.loading && all.isEmpty)
              const Loading()
            else if (s.error != null && all.isEmpty)
              Problem(s.error!, what: 'Could not load this stop', onRetry: context.read<NearbyCubit>().retry)
            else if (all.isEmpty && liveDown)
              Problem(const Failure.of(FailureKind.liveDown), onRetry: context.read<NearbyCubit>().retry)
            else if (all.isEmpty)
              const Empty('Nothing coming', 'No live bus is heading to this stop right now.'),
            for (final (i, e) in all.indexed)
              AppRow(
                first: i == 0,
                leading: RouteTag.bus(e.r.routeNo, tags: e.r.tags),
                title: e.r.headsign,
                sub: e.a.bus?.vNo,
                trailing: EtaText(e.a.eta, color: s.error == null && !liveDown ? AppColors.live : AppColors.muted),
                onTap: () => openRow(e.r, e.a),
              ),
          ],
        );
      }),
    );
  }
}
