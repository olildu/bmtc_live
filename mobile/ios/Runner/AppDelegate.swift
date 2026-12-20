import Flutter
import UIKit
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var busActivity: BusActivityChannel?
  private var links: FlutterMethodChannel?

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
      let links = FlutterMethodChannel(name: "bmtc_live/links", binaryMessenger: registrar.messenger())
      links.setMethodCallHandler { call, result in
        guard call.method == "open", let s = call.arguments as? String, let url = URL(string: s), url.scheme == "https" else {
          return result(FlutterMethodNotImplemented)
        }
        UIApplication.shared.open(url) { result($0) }
      }
      self.links = links
    }
  }
}
