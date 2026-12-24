import ActivityKit
import Flutter
import Foundation

/// The contract is on `TripCardGateway` in Dart.
@MainActor
final class TripActivityChannel {
    private typealias State = TripActivityAttributes.ContentState

    private let channel: FlutterMethodChannel
    private var observer: NSObjectProtocol?
    /// The tap sent to Dart and not confirmed yet.
    private var sending: String?

    init(messenger: FlutterBinaryMessenger) {
        channel = FlutterMethodChannel(name: "bmtc_live/trip_activity", binaryMessenger: messenger)
        channel.setMethodCallHandler { [weak self] call, result in
            MainActor.assumeIsolated { self?.handle(call, result: result) }
        }
        observer = NotificationCenter.default.addObserver(
            forName: TripCardTap.tapped, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.sendTap() }
        }
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        let args = call.arguments as? [String: Any] ?? [:]
        switch call.method {
        case "start":
            guard let state = Self.state(args["state"] ?? args) else {
                return result(FlutterError(code: "bad_args", message: "Missing fields", details: nil))
            }
            start(state, result: result)
        case "update":
            guard let state = Self.state(args["state"]) else {
                return result(FlutterError(code: "bad_args", message: "Missing fields", details: nil))
            }
            guard let activity = find(args["id"]) else {
                return result(FlutterError(code: "not_found", message: "No such activity", details: nil))
            }
            Task {
                await activity.update(Self.content(state))
                result(nil)
            }
        case "end":
            guard let activity = find(args["id"]) else { return result(nil) }
            let last = Self.state(args["state"])
            Task {
                if let last {
                    await activity.end(
                        ActivityContent(state: last, staleDate: nil),
                        dismissalPolicy: .after(Date().addingTimeInterval(300))
                    )
                } else {
                    await activity.end(nil, dismissalPolicy: .immediate)
                }
                result(nil)
            }
        case "endAll":
            Task {
                await Self.endAll()
                result(nil)
            }
        case "takeAction":
            Task { result(await takeTap()) }
        default:
            result(FlutterMethodNotImplemented)
        }
    }

    private func start(_ state: State, result: @escaping FlutterResult) {
        // An answer to an earlier trip's card says nothing about this one.
        TripCardTap.clearAll()
        Task {
            await Self.endAll()
            do {
                let activity = try Activity.request(
                    attributes: TripActivityAttributes(), content: Self.content(state), pushType: nil
                )
                result(activity.id)
            } catch {
                result(FlutterError(code: "start_failed", message: error.localizedDescription, details: nil))
            }
        }
    }

    private func sendTap() {
        guard let tap = TripCardTap.stored else { return }
        sending = tap.id
        channel.invokeMethod("action", arguments: tap.action) { [weak self] reply in
            MainActor.assumeIsolated {
                // Not implemented or an error: nobody took it, so it stays for takeAction.
                let taken = !(reply is FlutterError) && (reply as? NSObject) !== FlutterMethodNotImplemented
                if taken { TripCardTap.clear(tap.id) }
                if self?.sending == tap.id { self?.sending = nil }
            }
        }
    }

    /// While a tap is on its way to Dart it is not handed out here as well, or Dart would act on it twice.
    private func takeTap() async -> String? {
        for _ in 0..<20 where sending != nil {
            try? await Task.sleep(for: .milliseconds(100))
        }
        guard sending == nil, let tap = TripCardTap.stored else { return nil }
        TripCardTap.clear(tap.id)
        return tap.action
    }

    private static func endAll() async {
        for activity in Activity<TripActivityAttributes>.activities {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
    }

    private static func content(_ state: State) -> ActivityContent<State> {
        ActivityContent(state: state, staleDate: Date().addingTimeInterval(120))
    }

    private func find(_ id: Any?) -> Activity<TripActivityAttributes>? {
        guard let id = id as? String else { return nil }
        return Activity<TripActivityAttributes>.activities.first { $0.id == id }
    }

    private static func state(_ raw: Any?) -> State? {
        guard
            let m = raw as? [String: Any],
            let phase = (m["phase"] as? String).flatMap(TripActivityAttributes.Phase.init(rawValue:)),
            let title = m["title"] as? String,
            let updated = date(m["updatedMs"])
        else { return nil }
        // No name needs more than this, and it keeps the state under ActivityKit's 4 KB.
        func text(_ key: String) -> String { String((m[key] as? String ?? "").prefix(80)) }
        func kind(_ raw: Any?) -> TripActivityAttributes.Kind {
            (raw as? String).flatMap(TripActivityAttributes.Kind.init(rawValue:)) ?? .walk
        }
        func tone(_ key: String) -> TripActivityAttributes.Tone? {
            (m[key] as? String).flatMap(TripActivityAttributes.Tone.init(rawValue:))
        }
        let parts = (m["parts"] as? [[String: Any]] ?? []).prefix(20).map {
            TripActivityAttributes.Part(
                kind: kind($0["kind"]),
                tag: String(($0["tag"] as? String ?? "").prefix(16)),
                weight: (($0["weight"] as? NSNumber)?.doubleValue ?? 0).rounded(toPlaces: 3)
            )
        }
        return State(
            phase: phase, badge: text("badge"), badgeTag: text("badgeTag"), badgeKind: kind(m["badgeKind"]),
            title: String(title.prefix(80)), subtitle: text("subtitle"), big: text("big"), bigCaption: text("bigCaption"),
            tone: tone("tone") ?? .scheduled, compact: text("compact"), due: date(m["dueMs"]), parts: Array(parts),
            position: ((m["position"] as? NSNumber)?.doubleValue ?? 0).rounded(toPlaces: 3), vehicle: kind(m["vehicle"]),
            vehicleLive: m["vehicleLive"] as? Bool ?? false, foot: text("foot"), footTone: tone("footTone"),
            arrival: text("arrival"), also: text("also"), asks: m["asks"] as? Bool ?? false, updatedAt: updated
        )
    }

    private static func date(_ ms: Any?) -> Date? {
        (ms as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue / 1000) }
    }
}

private extension Double {
    /// NaN and infinity can't be encoded, and would lose the whole card.
    func rounded(toPlaces n: Int) -> Double {
        guard isFinite else { return 0 }
        let k = pow(10, Double(n))
        return (self * k).rounded() / k
    }
}
