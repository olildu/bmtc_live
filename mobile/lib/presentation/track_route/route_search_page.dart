import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/di.dart';
import '../../core/theme.dart';
import '../../domain/entities/entities.dart';
import '../../domain/entities/saved.dart';
import '../../domain/usecases/usecases.dart';
import '../kit/icons.dart';
import '../kit/widgets.dart';
import '../map/map_scene.dart';
import '../nearby/nearby_cubit.dart';
import '../nearby/nearby_page.dart';
import '../saved_cubit.dart';
import '../search/place_search_page.dart';
import '../settings/settings_page.dart';
import '../shell/nav.dart';
import '../timetable/timetable_pages.dart';
import 'route_cubit.dart';
import 'route_search_cubit.dart';

class RouteResult extends StatelessWidget {
  const RouteResult(this.r, {super.key, required this.onTap, this.first = false});
  final RouteSummary r;
  final VoidCallback onTap;
  final bool first;
  @override
  Widget build(BuildContext context) => AppRow(
      first: first,
      leading: RouteTag.bus(routeNo(r.name)),
      title: r.to,
      sub: 'From ${r.from}',
      trailing: const AppIcon('go', size: 18, color: AppColors.muted),
      onTap: onTap);
}

/// The Routes tab: search, saved routes, routes near you and timetables.
class RoutesPage extends StatelessWidget {
  const RoutesPage({super.key});

  void _push(BuildContext context, Widget page) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

  @override
  Widget build(BuildContext context) => SceneBinder(
        host: sl<Nav>().map,
        scene: const MapScene(hidden: true),
        child: ColoredBox(
          color: AppColors.bg,
          child: SafeArea(
            bottom: false,
            child: BlocBuilder<SavedCubit, Saved>(
            builder: (context, saved) => BlocBuilder<NearbyCubit, NearbyState>(
              builder: (context, near) => ListView(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                children: [
                  Row(children: [
                    const Expanded(child: Text('Routes', style: T.large)),
                    IconTap('gear', label: 'Settings', onTap: () => _push(context, const SettingsPage())),
                  ]),
                  const SizedBox(height: 10),
                  Tap(
                    onTap: () => _push(context, const RouteSearchPage()),
                    child: Container(
                      height: 50,
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      decoration: BoxDecoration(color: AppColors.panel2, borderRadius: BorderRadius.circular(14)),
                      child: const Row(spacing: 10, children: [
                        AppIcon('find', size: 18, color: AppColors.soft),
                        Text('Route number, like 500-D', style: TextStyle(fontSize: 17, color: AppColors.muted)),
                      ]),
                    ),
                  ),
                  const Section('Saved'),
                  if (saved.routes.isEmpty) const Padding(padding: EdgeInsets.symmetric(vertical: 10), child: Text('Tap the star on a route to save it.', style: T.meta)),
                  for (final no in saved.routes) _SavedRoute(no, key: ValueKey(no)),
                  const Section('Near you'),
                  if (near.rows.isEmpty) Padding(padding: const EdgeInsets.symmetric(vertical: 10), child: Text(near.loading ? 'Finding routes near you' : 'No routes found near you.', style: T.meta)),
                  for (final r in near.rows.where((r) => r.arrivals.isNotEmpty && r.walkSecs <= 1000 && !saved.routes.contains(r.routeNo)).take(5)) RouteRow(r),
                  const Section('Timetables'),
                  AppRow(
                      leading: const AppIcon('clock'),
                      title: 'Between two places',
                      sub: 'Every direct bus, all day',
                      trailing: const AppIcon('go', size: 18, color: AppColors.muted),
                      onTap: () => _push(context, const BetweenPage())),
                  AppRow(
                      leading: const AppIcon('moon'),
                      title: 'Night buses',
                      sub: 'Leaving between 23:00 and 04:00',
                      trailing: const AppIcon('go', size: 18, color: AppColors.muted),
                      onTap: () => _push(context, const NightPage())),
                ],
              ),
            ),
          ),
          ),
        ),
      );
}

/// Both directions of a saved route number.
class _SavedRoute extends StatefulWidget {
  const _SavedRoute(this.no, {super.key});
  final String no;
  @override
  State<_SavedRoute> createState() => _SavedRouteState();
}

class _SavedRouteState extends State<_SavedRoute> {
  late final Future<List<RouteSummary>> _f = sl<SearchRoutes>()(widget.no).then((l) => l.where((r) => r.name == widget.no).take(2).toList());
  @override
  Widget build(BuildContext context) => FutureBuilder(
        future: _f,
        builder: (context, s) => Column(children: [
          if (!s.hasData || s.data!.isEmpty)
            AppRow(leading: RouteTag.bus(widget.no), title: s.connectionState == ConnectionState.done ? 'Could not load' : 'Loading')
          else
            for (final r in s.data!) _LiveResult(r, onTap: () => sl<Nav>().push(RouteRef(r.id, no: widget.no, to: r.to))),
        ]),
      );
}

/// A saved route with how many buses are running on it now.
class _LiveResult extends StatefulWidget {
  const _LiveResult(this.r, {required this.onTap});
  final RouteSummary r;
  final VoidCallback onTap;
  @override
  State<_LiveResult> createState() => _LiveResultState();
}

class _LiveResultState extends State<_LiveResult> {
  late final _c = RouteCubit(widget.r.id)..load();

  @override
  void dispose() {
    _c.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => BlocBuilder<RouteCubit, RouteState>(
        bloc: _c,
        builder: (context, s) {
          final n = s.buses.where((b) => !b.stale).length;
          return AppRow(
            leading: RouteTag.bus(routeNo(widget.r.name)),
            title: widget.r.to,
            sub: 'From ${widget.r.from}',
            trailing: s.loading
                ? null
                : Row(mainAxisSize: MainAxisSize.min, children: [
                    if (n > 0) const LiveDot(),
                    Text(n > 0 ? '$n live' : 'No bus', style: T.meta),
                  ]),
            onTap: widget.onTap,
          );
        },
      );
}

class RouteSearchPage extends StatelessWidget {
  const RouteSearchPage({super.key});

  @override
  Widget build(BuildContext context) => BlocProvider(
        create: (_) => RouteSearchCubit(),
        child: BlocBuilder<RouteSearchCubit, RouteSearchState>(
          builder: (context, s) => PageFrame(
            title: SearchField(hint: 'Route number', caps: true, onChanged: context.read<RouteSearchCubit>().changed),
            children: [
              if (s.query.isEmpty)
                const Empty('Search a route number', 'See every live bus on it, its stops and its timetable.')
              else if (s.error != null)
                Empty('Search failed', s.error!)
              else if (s.loading && s.results.isEmpty)
                const Loading()
              else if (s.results.isEmpty)
                Empty('No route ${s.query}', 'Check the number. Letters matter: 500-D and 500-DC are different routes.'),
              for (final (i, r) in s.results.indexed)
                RouteResult(r, first: i == 0, onTap: () {
                  Navigator.of(context).pop();
                  sl<Nav>().push(RouteRef(r.id, no: routeNo(r.name), to: r.to));
                }),
            ],
          ),
        ),
      );
}
