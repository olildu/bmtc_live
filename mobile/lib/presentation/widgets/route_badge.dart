import 'package:material_ui/material_ui.dart';

import '../../core/theme.dart';

class RouteBadge extends StatelessWidget {
  const RouteBadge({super.key, required this.routeNo, required this.serviceTag, this.large = false});

  final String routeNo;
  final String serviceTag;
  final bool large;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.symmetric(horizontal: large ? 10 : 8, vertical: large ? 6 : 4),
      decoration: BoxDecoration(color: tagColor(serviceTag), borderRadius: BorderRadius.circular(8)),
      child: Text(
        routeNo,
        style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: large ? 17 : 14),
      ),
    );
  }
}

class TagChip extends StatelessWidget {
  const TagChip(this.tag, {super.key});

  final String tag;

  @override
  Widget build(BuildContext context) {
    if (tag == 'Non-AC') return const SizedBox.shrink();
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        border: Border.all(color: tagColor(tag).withValues(alpha: 0.6)),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(tag, style: TextStyle(color: tagColor(tag), fontSize: 11, fontWeight: FontWeight.w600)),
    );
  }
}

class LiveDot extends StatelessWidget {
  const LiveDot({super.key, this.color = AppColors.accent});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(width: 7, height: 7, decoration: BoxDecoration(color: color, shape: BoxShape.circle));
  }
}

class EmptyState extends StatelessWidget {
  const EmptyState({super.key, required this.icon, required this.title, this.body, this.action});

  final IconData icon;
  final String title;
  final String? body;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 44, color: AppColors.faint),
            const SizedBox(height: 14),
            Text(title,
                textAlign: TextAlign.center,
                style: const TextStyle(color: AppColors.text, fontSize: 17, fontWeight: FontWeight.w600)),
            if (body != null) ...[
              const SizedBox(height: 8),
              Text(body!, textAlign: TextAlign.center, style: const TextStyle(color: AppColors.muted, height: 1.4)),
            ],
            if (action != null) ...[const SizedBox(height: 16), action!],
          ],
        ),
      ),
    );
  }
}
