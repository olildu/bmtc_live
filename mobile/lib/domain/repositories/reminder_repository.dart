abstract class ReminderRepository {
  /// Whether notifications are allowed, asking if it was never asked.
  Future<bool> requestPermission();

  /// Fires at [at] even when the app is closed. The same [key] replaces the one before.
  Future<void> schedule(String key, DateTime at, String title, String body);
}
