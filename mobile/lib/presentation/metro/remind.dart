import 'package:material_ui/material_ui.dart';

import '../../core/di.dart';
import '../../domain/usecases/usecases.dart';
import '../kit/widgets.dart';

Future<VoidCallback?> remindMetro(BuildContext context, String station, DateTime train, int walkSecs) async {
  final r = await sl<SetMetroReminder>()(station, train, walkSecs);
  if (!context.mounted) return null;
  return () => toast(context, switch (r) {
    ReminderResult.scheduled => "We'll tell you when to leave for the ${clock(train)} train",
    ReminderResult.tooLate => 'It is already time to leave for this train',
    ReminderResult.denied => 'Turn on notifications in Settings to get reminders',
  });
}
