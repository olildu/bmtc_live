import Flutter
import UIKit
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var busActivity: BusActivityChannel?
  private var tripActivity: TripActivityChannel?
  private var location: LocationChannel?
  private var links: FlutterMethodChannel?
  private let rapido = RapidoPrices()

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    UNUserNotificationCenter.current().delegate = self
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "BusActivityChannel") {
      busActivity = BusActivityChannel(messenger: registrar.messenger())
      tripActivity = TripActivityChannel(messenger: registrar.messenger())
      location = LocationChannel(messenger: registrar.messenger())
      let links = FlutterMethodChannel(name: "bmtc_live/links", binaryMessenger: registrar.messenger())
      links.setMethodCallHandler { [rapido] call, result in
        if call.method == "rapido", let s = call.arguments as? String, let url = URL(string: s), url.host == "m.rapido.bike" {
          return rapido.read(url) { result($0) }
        }
        // Only when an installed app claims the link, never in the browser.
        if call.method == "openApp", let s = call.arguments as? String, let url = URL(string: s), url.scheme == "https" {
          return UIApplication.shared.open(url, options: [.universalLinksOnly: true]) { result($0) }
        }
        guard call.method == "open", let s = call.arguments as? String, let url = URL(string: s), ["https", "uber", "rapido"].contains(url.scheme) else {
          return result(FlutterMethodNotImplemented)
        }
        UIApplication.shared.open(url) { result($0) }
      }
      self.links = links
    }
  }
}
