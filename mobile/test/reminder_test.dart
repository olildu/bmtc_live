import 'package:bmtc_live/domain/repositories/reminder_repository.dart';
import 'package:bmtc_live/domain/usecases/usecases.dart';
import 'package:flutter_test/flutter_test.dart';

class _Reminders implements ReminderRepository {
  bool allowed = true;
  int asked = 0;
  final set = <(DateTime, String, String)>[];
  @override
  Future<bool> requestPermission() async {
    asked++;
    return allowed;
  }

  @override
  Future<void> schedule(String key, DateTime at, String title, String body) async => set.add((at, title, body));
}

void main() {
  final now = DateTime.parse('2026-12-22T09:00:00+05:30');
  DateTime inMins(int m) => now.add(Duration(minutes: m));

  test('it fires in time to walk and enter the station', () async {
    final repo = _Reminders(), remind = SetMetroReminder(repo, now: () => now);
    expect(await remind('Indiranagar', inMins(20), 300), ReminderResult.scheduled);
    expect(repo.set, [(inMins(12), 'Leave now for Indiranagar metro', 'Train at 09:20')]);
  });

  test('too late is not asked about, and a refusal schedules nothing', () async {
    final repo = _Reminders()..allowed = false, remind = SetMetroReminder(repo, now: () => now);
    expect(await remind('X', inMins(8), 300), ReminderResult.tooLate);
    expect(repo.asked, 0);
    expect(await remind('X', inMins(9), 300), ReminderResult.denied);
    expect(repo.set, isEmpty);
  });
}
