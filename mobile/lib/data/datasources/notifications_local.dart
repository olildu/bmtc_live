import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/timezone.dart' show TZDateTime, UTC;

const _details = NotificationDetails(
  iOS: DarwinNotificationDetails(
      presentAlert: true, presentSound: true, presentBanner: true, interruptionLevel: InterruptionLevel.timeSensitive),
);

class NotificationsLocal {
  final _plugin = FlutterLocalNotificationsPlugin();
  bool _ready = false;

  Future<void> init() async {
    if (_ready) return;
    await _plugin.initialize(
      settings: const InitializationSettings(
        iOS: DarwinInitializationSettings(
            requestAlertPermission: false, requestBadgePermission: false, requestSoundPermission: false),
      ),
    );
    _ready = true;
  }

  /// Whether notifications are allowed. Asks only the first time.
  Future<bool> requestPermission() async {
    await init();
    return await _plugin
        .resolvePlatformSpecificImplementation<IOSFlutterLocalNotificationsPlugin>()
        ?.requestPermissions(alert: true, sound: true, badge: false) ??
        false;
  }

  /// Whether notifications are allowed, without asking.
  Future<bool> allowed() async {
    await init();
    final now = await _plugin.resolvePlatformSpecificImplementation<IOSFlutterLocalNotificationsPlugin>()?.checkPermissions();
    return now?.isEnabled ?? true;
  }

  Future<void> show(int id, String title, String body) async {
    await init();
    await _plugin.show(
      id: id,
      title: title,
      body: body,
      notificationDetails: _details,
    );
  }

  /// iOS holds it, so it fires with the app closed. The same [id] replaces the one before.
  Future<void> schedule(int id, DateTime at, String title, String body) async {
    await init();
    await _plugin.zonedSchedule(
      id: id,
      scheduledDate: TZDateTime.from(at, UTC),
      title: title,
      body: body,
      notificationDetails: _details,
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
    );
  }
}
