import '../../domain/repositories/reminder_repository.dart';
import '../datasources/notifications_local.dart';

class ReminderRepositoryImpl implements ReminderRepository {
  final NotificationsLocal notifications;
  ReminderRepositoryImpl(this.notifications);

  @override
  Future<bool> requestPermission() => notifications.requestPermission();

  // Tracked buses use IDs that are 1 or 2 above a multiple of 4, so a multiple of 4 is free.
  @override
  Future<void> schedule(String key, DateTime at, String title, String body) =>
      notifications.schedule((key.hashCode & 0x0fffffff) * 4, at, title, body);
}
