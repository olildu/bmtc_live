import ActivityKit
import Flutter
import Foundation

final class BusActivityChannel {
    private let channel: FlutterMethodChannel

    init(messenger: FlutterBinaryMessenger) {
        channel = FlutterMethodChannel(name: "bmtc_live/bus_activity", binaryMessenger: messenger)
        channel.setMethodCallHandler { [weak self] call, result in
            self?.handle(call, result: result)
        }
    }

    private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        let args = call.arguments as? [String: Any] ?? [:]
        switch call.method {
        case "isEnabled":
            result(ActivityAuthorizationInfo().areActivitiesEnabled)
        case "start":
            start(args, result: result)
        case "update":
            guard let activity = find(args["id"]), let state = Self.state(args["state"]) else {
                return result(FlutterError(code: "not_found", message: "No such activity", details: nil))
            }
            Task {
                await activity.update(ActivityContent(state: state, staleDate: Self.staleDate()))
                result(nil)
            }
        case "end":
            guard let activity = find(args["id"]) else { return result(nil) }
            let final = Self.state(args["state"])
            Task {
                if let final {
                    await activity.end(
                        ActivityContent(state: final, staleDate: nil),
                        dismissalPolicy: .after(Date().addingTimeInterval(300))
                    )
                } else {
                    await activity.end(nil, dismissalPolicy: .immediate)
                }
                result(nil)
            }
        case "endAll":
            Task {
                for activity in Activity<BusActivityAttributes>.activities {
                    await activity.end(nil, dismissalPolicy: .immediate)
                }
                result(nil)
            }
        default:
            result(FlutterMethodNotImplemented)
        }
    }

    private func start(_ args: [String: Any], result: @escaping FlutterResult) {
        guard
            let routeNo = args["routeNo"] as? String,
            let headsign = args["headsign"] as? String,
            let stop = args["boardStopName"] as? String,
            let tag = args["serviceTag"] as? String,
            let state = Self.state(args["state"])
        else {
            return result(FlutterError(code: "bad_args", message: "Missing fields", details: nil))
        }
        let attrs = BusActivityAttributes(routeNo: routeNo, headsign: headsign, boardStopName: stop, serviceTag: tag)
        do {
            let activity = try Activity.request(
                attributes: attrs,
                content: ActivityContent(state: state, staleDate: Self.staleDate()),
                pushType: nil
            )
            result(activity.id)
        } catch {
            result(FlutterError(code: "start_failed", message: error.localizedDescription, details: nil))
        }
    }

    private static func staleDate() -> Date {
        Date().addingTimeInterval(120)
    }

    private func find(_ id: Any?) -> Activity<BusActivityAttributes>? {
        guard let id = id as? String else { return nil }
        return Activity<BusActivityAttributes>.activities.first { $0.id == id }
    }

    private static func state(_ raw: Any?) -> BusActivityAttributes.ContentState? {
        guard
            let m = raw as? [String: Any],
            let status = (m["status"] as? String).flatMap(BusActivityAttributes.Status.init(rawValue:)),
            let updated = (m["updatedMs"] as? NSNumber)?.doubleValue
        else { return nil }
        return BusActivityAttributes.ContentState(
            status: status,
            etaDate: (m["etaMs"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue / 1000) },
            stopsAway: (m["stopsAway"] as? NSNumber)?.intValue,
            vehicleReg: m["vehicleReg"] as? String,
            updatedAt: Date(timeIntervalSince1970: updated / 1000)
        )
    }
}
