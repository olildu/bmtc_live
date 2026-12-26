import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/di.dart';
import '../../core/theme.dart';
import '../../domain/entities/entities.dart';
import '../../domain/entities/saved.dart';
import '../kit/icons.dart';
import '../kit/problem.dart';
import '../kit/widgets.dart';
import '../nearby/nearby_cubit.dart';
import '../plan/plan_cubit.dart';
import '../saved_cubit.dart';
import '../shell/nav.dart';
import '../track_route/route_search_cubit.dart';
import '../track_route/route_search_page.dart';

typedef PickedPlace = ({Place? place});

/// Null when the user backs out; `place: null` is "my location".
Future<PickedPlace?> pickPlace(BuildContext context, String hint, {bool allowMe = false, bool routes = false}) =>
    Navigator.of(context).push<PickedPlace>(MaterialPageRoute(builder: (_) => PlaceSearchPage(hint: hint, allowMe: allowMe, routes: routes)));

Future<void> goWhereTo(BuildContext context) async {
  final plan = context.read<PlanCubit>();
  final p = await pickPlace(context, 'Where to?', routes: true);
  if (p?.place == null) return;
  sl<SavedCubit>().addRecent(p!.place!);
  plan.setTo(p.place);
  sl<Nav>().go(AppTab.plan);
}

String placeIcon(Place p) {
  final t = '${p.name} ${p.detail}'.toLowerCase();
  if (t.contains('metro')) return 'metro';
  if (t.contains('park') || t.contains('lake')) return 'tree';
  if (t.contains('mall')) return 'bag';
  if (t.contains('bus st')) return 'stop';
  return 'near';
}

class PageFrame extends StatelessWidget {
  const PageFrame({super.key, required this.title, required this.children, this.below});
  final Widget title;
  final Widget? below;
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => Scaffold(
        body: SafeArea(
          bottom: false,
          child: Column(children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 4, 16, 6),
              child: Row(children: [IconTap('back', label: 'Back', onTap: () => Navigator.of(context).pop()), const SizedBox(width: 4), Expanded(child: title)]),
            ),
            if (below != null) Padding(padding: const EdgeInsets.fromLTRB(16, 4, 16, 8), child: below),
            Expanded(
              child: ListView(
                padding: EdgeInsets.fromLTRB(16, 0, 16, MediaQuery.viewPaddingOf(context).bottom + 24),
                keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                children: children,
              ),
            ),
          ]),
        ),
      );
}

class SearchField extends StatelessWidget {
  const SearchField({super.key, required this.hint, required this.onChanged, this.caps = false});
  final String hint;
  final ValueChanged<String> onChanged;
  final bool caps;
  @override
  Widget build(BuildContext context) => TextField(
        autofocus: true,
        autocorrect: false,
        cursorColor: AppColors.accent,
        textCapitalization: caps ? TextCapitalization.characters : TextCapitalization.words,
        textInputAction: TextInputAction.search,
        onChanged: onChanged,
        style: const TextStyle(fontSize: 17),
        decoration: InputDecoration(
          hintText: hint,
          hintStyle: const TextStyle(color: AppColors.muted, fontSize: 17),
          prefixIcon: const Padding(padding: EdgeInsets.only(left: 14, right: 10), child: AppIcon('find', size: 18, color: AppColors.soft)),
          prefixIconConstraints: const BoxConstraints(),
          focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: AppColors.accent, width: 2)),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
        ),
      );
}

class PlaceSearchPage extends StatefulWidget {
  const PlaceSearchPage({super.key, required this.hint, this.allowMe = false, this.routes = false});
  final String hint;
  final bool allowMe, routes;
  @override
  State<PlaceSearchPage> createState() => _PlaceSearchPageState();
}

class _PlaceSearchPageState extends State<PlaceSearchPage> {
  final _places = PlanCubit(), _routes = RouteSearchCubit();
  String _q = '';

  @override
  void dispose() {
    _places.close();
    _routes.close();
    super.dispose();
  }

  bool get _routeLike => widget.routes && RegExp(r'^(\d|v-|kia|mf|g-|kbs)', caseSensitive: false).hasMatch(_q);

  @override
  Widget build(BuildContext context) {
    final here = context.read<NearbyCubit>().state.here;
    Widget row(Place p, {String? icon, bool first = false}) => AppRow(
          first: first,
          leading: AppIcon(icon ?? placeIcon(p)),
          title: p.name,
          sub: p.detail,
          trailing: here == null ? null : Text('${(distanceM(here.lat, here.lon, p.lat, p.lon) / 1000).toStringAsFixed(1)} km', style: T.meta),
          onTap: () => Navigator.of(context).pop((place: p)),
        );
    return BlocBuilder<SavedCubit, Saved>(
      builder: (context, saved) => BlocBuilder<PlanCubit, PlanState>(
        bloc: _places,
        builder: (context, s) => BlocBuilder<RouteSearchCubit, RouteSearchState>(
          bloc: _routes,
          builder: (context, rs) => PageFrame(
            title: SearchField(
              hint: widget.hint,
              onChanged: (q) {
                setState(() => _q = q.trim());
                _places.search(q);
                _routes.changed(_routeLike ? q : '');
              },
            ),
            children: _q.isEmpty
                ? [
                    if (widget.allowMe)
                      AppRow(first: true, leading: const AppIcon('loc', color: AppColors.accent), title: 'My location', onTap: () => Navigator.of(context).pop((place: null))),
                    if (saved.home case final p?) AppRow(first: !widget.allowMe, leading: const AppIcon('home'), title: 'Home', sub: p.name, onTap: () => Navigator.of(context).pop((place: p))),
                    if (saved.work case final p?) AppRow(leading: const AppIcon('work'), title: 'Work', sub: p.name, onTap: () => Navigator.of(context).pop((place: p))),
                    for (final p in saved.recents) row(p, icon: 'clock'),
                    if (saved.recents.isEmpty && saved.home == null && !widget.allowMe)
                      const Empty('Search for a place', 'An area, a landmark, a metro station or a bus stop. Route numbers work too.'),
                  ]
                : [
                    if (_routeLike && rs.results.isNotEmpty) ...[
                      const Section('Routes'),
                      for (final (i, r) in rs.results.take(5).indexed)
                        RouteResult(r, first: i == 0, onTap: () {
                          Navigator.of(context).pop();
                          sl<Nav>().push(RouteRef(r.id, no: routeNo(r.name), to: r.to));
                        }),
                      const Section('Places'),
                    ],
                    if (s.searchError != null)
                      Problem(s.searchError!, what: 'Could not search', onRetry: () {
                        _places.searchAgain();
                        if (rs.error != null) _routes.retry();
                      })
                    else if (s.places.isEmpty && s.searching)
                      const Loading(rows: 4)
                    else if (s.places.isEmpty && rs.error != null)
                      Problem(rs.error!, what: 'Could not search', onRetry: _routes.retry)
                    else if (s.places.isEmpty)
                      Empty('No places found', rs.results.isNotEmpty ? 'Try a landmark or an area name.' : 'Check the spelling, or try a nearby landmark.')
                    else
                      for (final (i, p) in s.places.indexed) row(p, first: i == 0),
                  ],
          ),
        ),
      ),
    );
  }
}
