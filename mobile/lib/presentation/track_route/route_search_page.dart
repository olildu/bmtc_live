import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/di.dart';
import '../../core/failure.dart';
import '../../core/theme.dart';
import '../../domain/entities/entities.dart';
import '../../domain/entities/saved.dart';
import '../../domain/usecases/usecases.dart';
import '../kit/icons.dart';
import '../kit/problem.dart';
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
                        Expanded(
                          child: Text('Route number, like 500-D',
                              maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 17, color: AppColors.muted)),
                        ),
                      ]),
                    ),
                  ),
                  const Section('Saved'),
                  if (saved.routes.isEmpty) const Padding(padding: EdgeInsets.symmetric(vertical: 10), child: Text('Tap the star on a route to save it.', style: T.meta)),
                  for (final no in saved.routes) _SavedRoute(no, key: ValueKey(no)),
                  const Section('Near you'),
                  if (near.error case final f? when near.rows.isEmpty)
                    Notice(f, what: 'Could not load routes', onRetry: context.read<NearbyCubit>().retry)
                  else if (near.rows.isEmpty)
                    Padding(padding: const EdgeInsets.symmetric(vertical: 10), child: Text(near.loading ? 'Finding routes near you' : 'No routes found near you.', style: T.meta)),
                  for (final r in near.rows.where((r) => r.arrivals.isNotEmpty && r.walkSecs <= 1000 && !saved.routes.contains(r.routeNo)).take(5)) RouteRow(r, live: near.error == null),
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

/// A saved route number, one direction at a time. The other one is a tap away, and is remembered.
class _SavedRoute extends StatefulWidget {
  const _SavedRoute(this.no, {super.key});
  final String no;
  @override
  State<_SavedRoute> createState() => _SavedRouteState();
}

class _SavedRouteState extends State<_SavedRoute> {
  /// Both directions are live, so the row can say that the buses run the other way.
  List<(RouteSummary, RouteCubit)>? _ways;
  Failure? _failed;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _failed = null);
    try {
      final all = await sl<SearchRoutes>()(widget.no);
      if (!mounted) return;
      setState(() => _ways = [for (final r in all.where((r) => r.name == widget.no).take(2)) (r, RouteCubit(r.id)..load())]);
    } catch (e) {
      final f = Failure.from(e);
      if (mounted) setState(() => _failed = f);
    }
  }

  @override
  void dispose() {
    for (final (_, c) in _ways ?? const <(RouteSummary, RouteCubit)>[]) {
      c.close();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ways = _ways;
    if (ways == null || ways.isEmpty) {
      if (_failed case final f?) return _again(f, _load);
      if (ways == null) return AppRow(leading: RouteTag.bus(widget.no), title: 'Loading');
      return AppRow(
          leading: RouteTag.bus(widget.no), title: 'Not listed any more', sub: 'Search for it by number',
          onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const RouteSearchPage())));
    }
    final to = context.select((SavedCubit c) => c.state.routeTo[widget.no]);
    final i = ways.length > 1 && ways[1].$1.to == to ? 1 : 0;
    final (r, cubit) = ways[i];
    final other = ways.length > 1 ? ways[1 - i] : null;
    return BlocBuilder<RouteCubit, RouteState>(
      bloc: cubit,
      builder: (context, s) => other == null
          ? _row(r, s)
          : BlocBuilder<RouteCubit, RouteState>(bloc: other.$2, builder: (context, o) => _row(r, s, other: other.$1, otherWay: o)),
    );
  }

  Widget _again(Failure f, VoidCallback retry) => AppRow(
      leading: RouteTag.bus(widget.no), title: f.kind == FailureKind.unknown ? 'Could not load' : f.title, sub: 'Tap to try again', onTap: retry);

  Widget _row(RouteSummary r, RouteState s, {RouteSummary? other, RouteState? otherWay}) {
    if (s.error case final f?) return _again(f, _ways!.firstWhere((w) => w.$1 == r).$2.load);
    int live(RouteState? s) => s?.buses.where((b) => !b.stale).length ?? 0;
    final n = live(s), back = live(otherWay), next = s.arrivals.firstOrNull, then = s.arrivals.elementAtOrNull(1);
    return AppRow(
      leading: RouteTag.bus(widget.no),
      title: r.to,
      titleLines: 2,
      sub: next != null
          ? 'At ${s.yourStop!.name}'
          : !s.loading && n == 0 && back > 0
              ? '$back live the other way'
              : 'From ${r.from}',
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        if (next != null)
          Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            EtaText(next.eta, color: AppColors.live),
            if (then != null) Text('then ${minsOf(then.eta)}', style: T.meta),
          ])
        else if (!s.loading) ...[
          if (n > 0) const LiveDot(),
          Text(n > 0 ? '$n live' : 'No bus', style: T.meta),
        ],
        if (other != null) ...[
          const SizedBox(width: 6),
          IconTap('swap', spin: true, label: 'Show ${widget.no} to ${other.to}', width: 40, color: AppColors.soft,
              onTap: () => context.read<SavedCubit>().setRouteTo(widget.no, other.to)),
        ],
      ]),
      onTap: () => sl<Nav>().push(RouteRef(r.id, no: widget.no, to: r.to)),
    );
  }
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
                Problem(s.error!, what: 'Could not search', onRetry: context.read<RouteSearchCubit>().retry)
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
