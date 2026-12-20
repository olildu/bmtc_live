import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme.dart';
import '../../domain/entities/entities.dart';
import '../widgets/route_badge.dart';
import 'bus_sheet_cubit.dart';

class BusSheet extends StatelessWidget {
  const BusSheet({super.key, required this.route, required this.bus, this.user});

  final RouteInfo route;
  final LiveBus bus;
  final ({double lat, double lon})? user;

  @override
  Widget build(BuildContext context) {
    return BlocProvider(
      create: (_) => BusSheetCubit(route: route, bus: bus, user: user),
      child: DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.62,
        maxChildSize: 0.92,
        builder: (context, scroll) => BlocBuilder<BusSheetCubit, BusSheetState>(
          builder: (context, s) {
            final cubit = context.read<BusSheetCubit>();
            final tag = serviceTagFromTags(route.tags);
            final sel = s.selected;
            return Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                  child: Row(children: [
                    RouteBadge(routeNo: routeNo(route.name), serviceTag: tag, large: true),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text('→ ${route.to}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: AppColors.text, fontSize: 17, fontWeight: FontWeight.w600)),
                        const SizedBox(height: 2),
                        Row(children: [
                          Text(bus.vNo, style: const TextStyle(color: AppColors.muted, fontSize: 13)),
                          const SizedBox(width: 8),
                          TagChip(tag),
                          if (bus.halted) ...[
                            const SizedBox(width: 8),
                            const Text('halted', style: TextStyle(color: AppColors.warn, fontSize: 12)),
                          ],
                        ]),
                      ]),
                    ),
                  ]),
                ),
                const Padding(
                  padding: EdgeInsets.fromLTRB(20, 0, 20, 6),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text('Tap your stop', style: TextStyle(color: AppColors.faint, fontSize: 12)),
                  ),
                ),
                Expanded(
                  child: s.upcoming.isEmpty
                      ? const EmptyState(icon: Icons.more_horiz, title: 'No upcoming stops')
                      : ListView.builder(
                          controller: scroll,
                          itemCount: s.upcoming.length,
                          itemBuilder: (_, i) {
                            final st = s.upcoming[i];
                            final chosen = st.id == sel?.id;
                            final eta = s.etas[st.id];
                            return ListTile(
                              dense: true,
                              selected: chosen,
                              selectedTileColor: AppColors.accent.withValues(alpha: 0.12),
                              leading: Icon(chosen ? Icons.radio_button_checked : Icons.radio_button_unchecked,
                                  size: 20, color: chosen ? AppColors.accent : AppColors.faint),
                              title: Text(st.name,
                                  style: TextStyle(
                                      color: AppColors.text, fontWeight: chosen ? FontWeight.w700 : FontWeight.w400)),
                              trailing: Text(eta == null ? '' : (eta < 0 ? 'passed' : fmtEta(eta)),
                                  style: TextStyle(
                                      color: chosen ? AppColors.accent : AppColors.muted, fontWeight: FontWeight.w600)),
                              onTap: () => cubit.select(st),
                            );
                          },
                        ),
                ),
                SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                    child: SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        onPressed: sel == null || s.busy
                            ? null
                            : () async {
                                final nav = Navigator.of(context);
                                final messenger = ScaffoldMessenger.of(context);
                                final err = await cubit.track();
                                if (err == null) nav.pop();
                                messenger.showSnackBar(SnackBar(
                                  content: Text(err ?? 'Tracking ${bus.vNo} at ${sel.name} — check your lock screen'),
                                ));
                              },
                        icon: s.busy
                            ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                            : const Icon(Icons.notifications_active),
                        label: Text(sel == null ? 'Track this bus' : 'Track this bus at ${sel.name}',
                            maxLines: 1, overflow: TextOverflow.ellipsis),
                        style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 16)),
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
