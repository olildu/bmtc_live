import 'package:geolocator/geolocator.dart';

import '../../core/failure.dart';
import '../../domain/repositories/access_repository.dart';
import '../datasources/chalo_socket.dart';
import '../datasources/live_activity_channel.dart';
import '../datasources/notifications_local.dart';

class AccessRepositoryImpl implements AccessRepository {
  final NotificationsLocal notifications;
  final LiveActivityChannel cards;
  final ChaloSocket socket;
  AccessRepositoryImpl({required this.notifications, required this.cards, required this.socket});

  @override
  bool get liveDown => socket.down;

  @override
  Future<Set<FailureKind>> missing() async {
    final (location, notes, card) = await (_location(), _ask(notifications.allowed), _ask(cards.isEnabled)).wait;
    return {?location, if (!notes) FailureKind.notificationsOff, if (!card) FailureKind.liveCardOff};
  }

  static Future<FailureKind?> _location() async {
    if (!await _ask(Geolocator.isLocationServiceEnabled)) return FailureKind.locationOff;
    final ok = await _ask(() async => switch (await Geolocator.checkPermission()) {
          LocationPermission.denied || LocationPermission.deniedForever => false,
          _ => true,
        });
    return ok ? null : FailureKind.locationDenied;
  }

  /// When the phone won't say, nothing is reported as off.
  static Future<bool> _ask(Future<bool> Function() f) async {
    try {
      return await f();
    } catch (e) {
      Failure.from(e);
      return true;
    }
  }

  @override
  Future<void> openSettings() => Geolocator.openAppSettings();
}
