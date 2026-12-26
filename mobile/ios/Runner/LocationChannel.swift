import CoreLocation
import Flutter

/// Location updates that keep the app running behind the lock screen. Their accuracy changes while they run: stopping
/// them even for a moment in the background makes iOS suspend the app, and geolocator can only stop and start again.
final class LocationChannel: NSObject, FlutterStreamHandler, CLLocationManagerDelegate {
  private let manager = CLLocationManager()
  private var sink: FlutterEventSink?

  init(messenger: FlutterBinaryMessenger) {
    super.init()
    manager.delegate = self
    FlutterEventChannel(name: "bmtc_live/location", binaryMessenger: messenger).setStreamHandler(self)
    FlutterMethodChannel(name: "bmtc_live/location_tune", binaryMessenger: messenger).setMethodCallHandler { [weak self] call, result in
      self?.run(call.arguments)
      result(nil)
    }
  }

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
    sink = events
    run(arguments)
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    sink = nil
    manager.stopUpdatingLocation()
    return nil
  }

  private func run(_ arguments: Any?) {
    guard sink != nil, let a = arguments as? [String: Any], let metres = a["metres"] as? Double else { return }
    switch a["accuracy"] as? String {
    case "best": manager.desiredAccuracy = kCLLocationAccuracyBest
    case "medium": manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
    default: manager.desiredAccuracy = kCLLocationAccuracyReduced
    }
    manager.distanceFilter = metres > 0 ? metres : kCLDistanceFilterNone
    manager.activityType = .otherNavigation
    manager.pausesLocationUpdatesAutomatically = false
    manager.allowsBackgroundLocationUpdates = true
    manager.showsBackgroundLocationIndicator = true
    manager.startUpdatingLocation()
  }

  func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
    for l in locations {
      sink?([
        "lat": l.coordinate.latitude, "lon": l.coordinate.longitude, "accuracy": l.horizontalAccuracy, "speed": l.speed,
        "ms": Int(l.timestamp.timeIntervalSince1970 * 1000),
      ] as [String: Any])
    }
  }

  // Without this iOS throws on the first failure. No place for now is not the end: updates go on by themselves.
  func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}
}
