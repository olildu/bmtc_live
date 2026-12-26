import 'package:material_ui/material_ui.dart';

import '../../core/di.dart';
import '../../core/failure.dart';
import '../../domain/usecases/usecases.dart';
import '../kit/problem.dart';
import '../kit/widgets.dart';

Future<VoidCallback?> remindMetro(BuildContext context, String station, DateTime train, int walkSecs) async {
  final ReminderResult r;
  try {
    r = await sl<SetMetroReminder>()(station, train, walkSecs);
  } catch (e) {
    final f = Failure.from(e);
    return context.mounted ? () => showFailure(context, f, what: 'Could not set the reminder') : null;
  }
  if (!context.mounted) return null;
  return () => switch (r) {
        ReminderResult.scheduled => toast(context, "We'll tell you when to leave for the ${clock(train)} train"),
        ReminderResult.tooLate => toast(context, 'It is already time to leave for this train'),
        ReminderResult.denied =>
          showFailure(context, const Failure.of(FailureKind.notificationsOff, message: 'Turn them on for BMTC Live in Settings to get reminders.')),
      };
}
