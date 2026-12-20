import 'package:material_ui/material_ui.dart';

import '../../core/theme.dart';
import '../kit/widgets.dart';

/// One stop of a vertical route line, with the vehicle standing at it if there is one.
class RailStop extends StatelessWidget {
  const RailStop({
    super.key,
    required this.name,
    required this.color,
    this.note,
    this.mine = false,
    this.passed = false,
    this.first = false,
    this.last = false,
    this.vehicle,
    this.trailing,
    this.onTap,
  });
  final String name;
  final String? note;
  final Color color;
  final bool mine, passed, first, last;
  final Widget? vehicle, trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Tap(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: note == null ? 46 : 58),
          child: IntrinsicHeight(
            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              SizedBox(
                width: 46,
                child: Stack(alignment: Alignment.center, clipBehavior: Clip.none, children: [
                  Positioned.fill(
                    child: Align(
                      child: Container(
                        width: 6,
                        height: double.infinity,
                        decoration: BoxDecoration(
                            color: color,
                            borderRadius: BorderRadius.vertical(top: Radius.circular(first ? 3 : 0), bottom: Radius.circular(last ? 3 : 0))),
                      ),
                    ),
                  ),
                  if (vehicle != null && !mine)
                    vehicle!
                  else if (mine)
                    Container(
                        width: 26,
                        height: 26,
                        decoration: BoxDecoration(color: Colors.white, shape: BoxShape.circle, border: Border.all(color: AppColors.live, width: 5.5)))
                  else
                    Container(
                        width: 13,
                        height: 13,
                        decoration: BoxDecoration(color: AppColors.bg, shape: BoxShape.circle, border: Border.all(color: const Color(0xFF8A8A8A), width: 2.5))),
                  if (vehicle != null && mine) Positioned(top: -8, child: vehicle!),
                ]),
              ),
              Expanded(
                child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 16, fontWeight: mine ? FontWeight.w600 : FontWeight.w400, color: passed ? AppColors.muted : AppColors.text)),
                  if (note != null) Text(note!, maxLines: 1, overflow: TextOverflow.ellipsis, style: T.meta),
                ]),
              ),
              if (trailing != null) Padding(padding: const EdgeInsets.only(left: 10), child: Center(child: trailing)),
            ]),
          ),
        ),
      );
}
