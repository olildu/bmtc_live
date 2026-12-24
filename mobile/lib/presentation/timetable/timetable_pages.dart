import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/failure.dart';
import '../../core/theme.dart';
import '../../domain/entities/entities.dart';
import '../kit/icons.dart';
import '../kit/problem.dart';
import '../kit/widgets.dart';
import '../search/place_search_page.dart';
import 'timetable_cubits.dart';

class NightPage extends StatelessWidget {
  const NightPage({super.key});
  @override
  Widget build(BuildContext context) => BlocProvider(
        create: (_) => NightCubit()..load(),
        child: BlocBuilder<NightCubit, NightState>(
          builder: (context, s) => PageFrame(
            title: const Text('Night buses', style: T.title),
            below: const Align(
                alignment: Alignment.centerLeft,
                child: Text("Scheduled between 23:00 and 04:00. Late city buses are listed but often don't run.", style: T.meta)),
            children: [
              if (s.loading) const Loading(),
              if (s.error != null) Problem(s.error!, what: 'Could not load night buses', onRetry: context.read<NightCubit>().load),
              if (!s.loading && s.error == null && s.buses.isEmpty) const Empty('No night buses listed', 'BMTC lists none right now.'),
              for (final (kind, name) in const [('airport', 'Airport, all night'), ('city', 'City'), ('depot', 'Depot runs')])
                if (s.buses.any((b) => b.kind == kind)) ...[
                  Section(name),
                  for (final (i, b) in s.buses.where((b) => b.kind == kind).indexed)
                    AppRow(
                      first: i == 0,
                      leading: RouteTag.bus(b.routeNo),
                      title: b.to,
                      sub: 'From ${b.from}',
                      trailing: Column(crossAxisAlignment: CrossAxisAlignment.end, spacing: 3, children: [
                        Text(b.first, style: T.num(18, AppColors.text)),
                        if (b.count > 1) Text('to ${b.last}', style: T.meta),
                      ]),
                    ),
                ],
            ],
          ),
        ),
      );
}

class BetweenPage extends StatelessWidget {
  const BetweenPage({super.key});
  @override
  Widget build(BuildContext context) => BlocProvider(
        create: (_) => BetweenCubit(),
        child: BlocBuilder<BetweenCubit, BetweenState>(builder: (context, s) {
          final c = context.read<BetweenCubit>();
          Widget field(String t, bool end, void Function(Place?) set) => Tap(
                onTap: () async {
                  final p = await pickPlace(context, end ? 'To where?' : 'From where?', allowMe: !end);
                  if (p != null) set(p.place);
                },
                child: SizedBox(
                  height: 46,
                  child: Row(spacing: 11, children: [
                    AppIcon(end ? 'flag' : 'near', size: 18, color: end ? AppColors.live : AppColors.accent),
                    Expanded(child: Text(t, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16))),
                  ]),
                ),
              );
          return PageFrame(
            title: const Text('Between two places', style: T.title),
            below: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 3),
              decoration: BoxDecoration(color: AppColors.panel, borderRadius: BorderRadius.circular(18)),
              child: Column(children: [
                field(s.from?.name ?? 'My location', false, c.setFrom),
                const Divider(height: 1, color: AppColors.line),
                field(s.to?.name ?? 'To where?', true, (p) => p == null ? null : c.setTo(p)),
              ]),
            ),
            children: [
              if (s.to == null)
                const Empty('Pick a destination', 'You will see every direct bus through the day.')
              else if (s.loading)
                const Loading()
              else if (s.error != null)
                Problem(s.error!,
                    what: 'Could not load times',
                    body: s.error!.fix == Fix.settings ? 'Turn it on in Settings, or choose where you are starting from.' : null,
                    more: [
                      if (s.from == null && (s.error!.fix == Fix.settings || s.error!.kind == FailureKind.locationUnknown))
                        BigButton('Choose a start', quiet: s.error!.fix == Fix.settings, onTap: () async {
                          final p = await pickPlace(context, 'From where?');
                          if (p != null) c.setFrom(p.place);
                        }),
                    ],
                    onRetry: () => c.setTo(s.to!))
              else if (s.buses.isEmpty)
                const Empty('No direct bus', 'No single bus links these two places.'),
              if (!s.loading)
                for (final (i, b) in s.buses.indexed)
                  AppRow(
                    first: i == 0,
                    leading: RouteTag.bus(b.routeNo),
                    title: b.next.isEmpty ? 'No more today' : b.next.join('  '),
                    sub: 'From ${b.boardStop}',
                    trailing: Text('${b.rideMins} min', style: T.meta),
                  ),
            ],
          );
        }),
      );
}
