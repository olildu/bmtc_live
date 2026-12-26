import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme.dart';
import '../kit/problem.dart';
import '../kit/widgets.dart';
import 'timetable_cubits.dart';

/// First, last and next buses, then the whole day by hour.
class TimetableGrid extends StatelessWidget {
  const TimetableGrid({super.key});

  @override
  Widget build(BuildContext context) => BlocBuilder<TimetableCubit, TimetableState>(builder: (context, s) {
        if (s.loading) return const Loading(rows: 4);
        if (s.error != null) return Problem(s.error!, what: 'Could not load the timetable', onRetry: context.read<TimetableCubit>().load);
        if (s.times.isEmpty) return const Empty('No published times', 'BMTC lists no times for this route at your stop.');
        final hours = <String, List<int>>{};
        for (final (i, t) in s.times.indexed) {
          (hours[t.split(':').first] ??= []).add(i);
        }
        Widget fact(String k, String v, [Color c = AppColors.text]) =>
            Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 3, children: [Text(k, style: T.meta), Text(v, style: T.num(18, c))]);
        final next = s.nextIndex < 0 ? const <String>[] : s.times.skip(s.nextIndex).take(3);
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const SizedBox(height: 6),
          Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
            fact('First', s.times.first),
            fact('Last', s.times.last),
            fact(next.length == 3 ? 'Next three' : 'Next', next.isEmpty ? 'Tomorrow' : next.join(' '), AppColors.live),
          ]),
          const SizedBox(height: 14),
          if (s.stopName != null) Text('Times at ${s.stopName}', style: T.meta),
          const SizedBox(height: 10),
          for (final h in hours.entries)
            Padding(
              padding: const EdgeInsets.only(bottom: 9),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                SizedBox(width: 48, child: Text(h.key, style: T.num(16, AppColors.muted))),
                Expanded(
                  child: Wrap(spacing: 12, runSpacing: 7, children: [
                    for (final i in h.value)
                      Text(s.times[i].split(':').last,
                          style: T.num(16, i == s.nextIndex ? AppColors.live : s.nextIndex < 0 || i < s.nextIndex ? AppColors.faint : AppColors.text)),
                  ]),
                ),
              ]),
            ),
          const SizedBox(height: 8),
          const Text('Some routes list fewer trips than actually run.', style: T.meta),
        ]);
      });
}
