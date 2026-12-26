import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme.dart';
import '../../domain/entities/entities.dart';
import '../../domain/entities/hail.dart';
import '../../domain/entities/saved.dart';
import '../kit/icons.dart';
import '../kit/widgets.dart';
import '../plan/plan_cubit.dart';
import '../saved_cubit.dart';
import '../search/place_search_page.dart';

class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context) => BlocBuilder<SavedCubit, Saved>(builder: (context, s) {
        final c = context.read<SavedCubit>(), plan = context.read<PlanCubit>();
        Widget place(String icon, String name, Place? p, void Function(Place?) set, {bool first = false}) => AppRow(
              first: first,
              leading: AppIcon(icon),
              title: name,
              sub: p?.name ?? 'Not set',
              trailing: p == null ? null : AppChip('Clear', onTap: () => set(null)),
              onTap: () async {
                final r = await pickPlace(context, 'Where is ${name.toLowerCase()}?');
                if (r?.place != null) set(r!.place);
              },
            );
        return PageFrame(title: const Text('Settings', style: T.title), children: [
          const Section('Alerts'),
          const SizedBox(height: 6),
          Segments(items: const {2: '2 min', 5: '5 min', 10: '10 min'}, value: s.alertMins, onChanged: c.setAlertMins),
          const SizedBox(height: 8),
          const Text('How early to alert you for a newly tracked bus.', style: T.meta),
          const Section('Planning'),
          AppRow(
            first: true,
            leading: const AppIcon('metro'),
            title: 'Include metro',
            sub: 'Scheduled trains in trip results',
            trailing: Switch.adaptive(
              value: s.includeMetro,
              activeTrackColor: AppColors.live,
              onChanged: (v) {
                c.setIncludeMetro(v);
                plan.setIncludeMetro(v);
              },
            ),
          ),
          AppRow(
            leading: const AppIcon('swap'),
            title: 'Trips with 2 buses',
            sub: 'Shown anyway when nothing simpler runs',
            trailing: Switch.adaptive(
              value: s.includeTwoBus,
              activeTrackColor: AppColors.live,
              onChanged: (v) {
                c.setIncludeTwoBus(v);
                plan.setIncludeTwoBus(v);
              },
            ),
          ),
          const SizedBox(height: 6),
          const Text('Longest walk to the first stop', style: T.meta),
          const SizedBox(height: 8),
          Segments(
            items: const {10: '10 min', 15: '15 min', 25: '25 min'},
            value: s.walkMaxMins,
            onChanged: (v) {
              c.setWalkMax(v);
              plan.setWalkMax(v);
            },
          ),
          const SizedBox(height: 14),
          const Text('Walking speed', style: T.meta),
          const SizedBox(height: 8),
          Segments(
            items: const {WalkSpeed.slow: 'Slow', WalkSpeed.normal: 'Normal', WalkSpeed.fast: 'Fast'},
            value: s.walkSpeed,
            onChanged: (v) {
              if (v == s.walkSpeed) return;
              c.setWalkSpeed(v);
              plan.plan();
            },
          ),
          const SizedBox(height: 8),
          const Text('Sets walking times and when to tell you to leave.', style: T.meta),
          const SizedBox(height: 14),
          const Text('Bike or auto for part of a trip', style: T.meta),
          const SizedBox(height: 8),
          Segments(
            items: const {HailKind.off: 'Off', HailKind.bike: 'Bike', HailKind.auto: 'Auto'},
            value: s.hail,
            onChanged: (v) {
              if (v == s.hail) return;
              c.setHail(v);
              plan.setHail(v);
            },
          ),
          const SizedBox(height: 8),
          const Text('Adds one trip with a bike or auto part to your options. Prices are estimates.', style: T.meta),
          const SizedBox(height: 14),
          const Text('Trip planner', style: T.meta),
          const SizedBox(height: 8),
          Segments(
            items: const {TripPlanner.own: 'BMTC timetable', TripPlanner.chalo: 'Chalo'},
            value: s.planner,
            onChanged: (v) {
              if (v == s.planner) return;
              c.setPlanner(v);
              plan.plan();
            },
          ),
          const SizedBox(height: 8),
          Text(
              switch (s.planner) {
                TripPlanner.own => 'Works offline with public timetables. Asks Chalo for a missing fare',
                TripPlanner.chalo => "Uses Chalo's planner",
              },
              style: T.meta),
          const Section('Saved places'),
          place('home', 'Home', s.home, c.setHome, first: true),
          place('work', 'Work', s.work, c.setWork),
          const Section('About'),
          const SizedBox(height: 4),
          const Text(
              'Live buses come from an unofficial feed and can stop without notice. Metro times are scheduled. '
              'Metro timetable: BMRCL via Vonter/bmrcl-gtfs (ODbL). BMTC timetable: Vonter/bmtc-gtfs (ODbL). '
              'Map © OpenFreeMap © OpenStreetMap contributors. Geist font: SIL Open Font License.',
              style: T.meta),
        ]);
      });
}
