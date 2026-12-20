import 'dart:async';

import 'package:geolocator/geolocator.dart';

class LocationDevice {
  StreamSubscription<Position>? _keepAlive;

  Future<bool> ensurePermission() async {
    if (!await Geolocator.isLocationServiceEnabled()) return false;
    var p = await Geolocator.checkPermission();
    if (p == LocationPermission.denied) p = await Geolocator.requestPermission();
    return p == LocationPermission.whileInUse || p == LocationPermission.always;
  }

  Future<Position?> current() async {
    if (!await ensurePermission()) return null;
    try {
      return await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(accuracy: LocationAccuracy.high, timeLimit: Duration(seconds: 10)));
    } catch (_) {
      return Geolocator.getLastKnownPosition();
    }
  }

  /// Background location updates are what keep the app process (and so the live socket) running while
  /// buses are tracked: without a paid developer account there is no push to update Live Activities.
  Future<void> startBackground() async {
    if (_keepAlive != null || !await ensurePermission()) return;
    _keepAlive = Geolocator.getPositionStream(
      locationSettings: AppleSettings(
        accuracy: LocationAccuracy.reduced,
        distanceFilter: 50,
        activityType: ActivityType.otherNavigation,
        pauseLocationUpdatesAutomatically: false,
        allowBackgroundLocationUpdates: true,
        showBackgroundLocationIndicator: true,
      ),
    ).listen((_) {}, onError: (_) {});
  }

  Future<void> stopBackground() async {
    await _keepAlive?.cancel();
    _keepAlive = null;
  }
}
