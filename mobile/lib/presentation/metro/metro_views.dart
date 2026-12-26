import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/di.dart';
import '../../core/failure.dart';
import '../../core/theme.dart';
import '../../domain/entities/entities.dart';
import '../../domain/logic/live_logic.dart';
import '../kit/icons.dart';
import '../kit/problem.dart';
import '../kit/sprites.dart';
import '../kit/widgets.dart';
import '../map/map_scene.dart';
import '../plan/plan_cubit.dart';
import '../shell/nav.dart';
import '../track_route/rail.dart';
import 'metro_host.dart';
import 'remind.dart';

Widget _metroProblem(BuildContext context, Failure f, VoidCallback retry) => MapView(
      scene: const MapScene(metro: true),
      top: TopBar.back(context, children: const [Text('Metro', style: TextStyle(fontSize: 17))]),
      header: const SizedBox.shrink(),
      children: [Problem(f, what: 'Could not load metro times', onRetry: retry)],
    );

class StationView extends StatelessWidget {
  const StationView(this.id, {super.key, this.here});
  final String id;
  final LatLon? here;

  @override
  Widget build(BuildContext context) => MetroHost(problem: (f, retry) => _metroProblem(context, f, retry), builder: (context, net, now) {
        final st = net?.stations.where((s) => s.id == id).firstOrNull, me = here;
        if (net == null || st == null) {
          return MapView(scene: const MapScene(metro: true), top: TopBar.back(context, children: const []), header: const SizedBox.shrink(), children: [
            if (net == null)
              const Loading()
            else
              Empty('Station not listed', 'It is not in the metro timetable.', actions: [BigButton('Back', onTap: sl<Nav>().back)]),
          ]);
        }
        final d = net.departures(id, now);
        return MapView(
          scene: MapScene(key: 'stn$id', fit: [(lat: st.lat, lon: st.lon), ?me], metro: true, metroOpacity: .95),
          top: TopBar.back(context, children: [
            Expanded(child: Text('${st.name} metro', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 17)))
          ]),
          header: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(st.name, style: T.title),
            Text(
                '${me == null ? '' : '${minsOf(walkSecs(me.lat, me.lon, st.lat, st.lon))} min walk. '}'
                'Times are scheduled, not live.',
                style: T.meta),
          ]),
          children: [
            for (final (i, x) in d.indexed)
              AppRow(
                first: i == 0,
                leading: RouteTag.metro(x.lineName),
                title: x.to,
                sub: x.times.isEmpty ? 'No more trains today' : x.times.map(clock).join(', '),
                trailing: x.times.isEmpty ? null : EtaText(x.times.first.difference(now).inSeconds, color: AppColors.text),
              ),
            const SizedBox(height: 12),
            () {
              final walk = me == null ? 0 : walkSecs(me.lat, me.lon, st.lat, st.lon);
              // The first train there is still time to walk to and be reminded about.
              final next = [for (final x in net.departures(id, now.add(Duration(seconds: walk + 240)), n: 1)) ...x.times]..sort();
              return BigButton('Remind me for the next train',
                  quiet: true,
                  leading: const AppIcon('bell', size: 18, color: AppColors.text),
                  onTap: next.isEmpty ? null : () async => (await remindMetro(context, st.name, next.first, walk))?.call());
            }(),
            const SizedBox(height: 8),
            BigButton('Plan a trip here', onTap: () {
              context.read<PlanCubit>().setTo(Place(name: '${st.name} metro', detail: 'Namma Metro', lat: st.lat, lon: st.lon));
              sl<Nav>().go(AppTab.plan);
            }),
          ],
        );
      });
}

class TrainView extends StatelessWidget {
  const TrainView(this.id, {super.key, this.here});
  final String id;
  final LatLon? here;

  @override
  Widget build(BuildContext context) => MetroHost(
        every: const Duration(seconds: 5),
        problem: (f, retry) => _metroProblem(context, f, retry),
        builder: (context, net, now) {
          final t = net?.train(id, now), me = here;
          if (t == null) {
            return MapView(
              scene: const MapScene(key: 'train-none', metro: true),
              top: TopBar.back(context, children: const [Text('Metro', style: TextStyle(fontSize: 17))]),
              header: const SizedBox.shrink(),
              children: [
                if (net == null)
                  const Loading()
                else
                  Empty('This train has finished', 'It reached the end of the line.', actions: [BigButton('Back', onTap: sl<Nav>().back)])
              ],
            );
          }
          final color = metroColor(t.lineName);
          final near = me == null
              ? null
              : t.stops.map((s) => s.station).reduce((a, b) => distanceM(me.lat, me.lon, a.lat, a.lon) <= distanceM(me.lat, me.lon, b.lat, b.lon) ? a : b).id;
          final from = (t.nextIndex - 1).clamp(0, t.stops.length - 1);
          return MapView(
            scene: MapScene(key: 'train$id', fit: [(lat: t.lat, lon: t.lon), ?me], metro: true, metroLines: {t.lineName}, trainId: id),
            top: TopBar.back(context, children: [
              RouteTag.metro(t.lineName, small: true),
              Expanded(child: Text(t.to, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16))),
            ]),
            header: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Next stop ${t.stops[t.nextIndex].station.name}', style: T.title),
              const Text('Placed by the timetable, not live', style: T.meta),
            ]),
            children: [
              for (var i = from; i < t.stops.length; i++)
                RailStop(
                  name: t.stops[i].station.name,
                  note: t.stops[i].station.id == near ? 'Nearest to you' : null,
                  mine: t.stops[i].station.id == near,
                  passed: i < t.nextIndex,
                  color: i < t.nextIndex ? AppColors.line2 : color,
                  first: i == from,
                  last: i == t.stops.length - 1,
                  vehicle: i == t.nextIndex ? Vehicle(t.lineName, kind: 'metro', dir: 's', scale: 1) : null,
                  trailing: Text(i < t.nextIndex ? '' : clock(t.stops[i].at), style: T.num(18, t.stops[i].station.id == near ? AppColors.live : AppColors.text)),
                  onTap: () => sl<Nav>().push(StationRef(t.stops[i].station.id)),
                ),
            ],
          );
        },
      );
}
