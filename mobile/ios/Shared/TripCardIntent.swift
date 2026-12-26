import ActivityKit
import AppIntents
import Foundation

/// A tap on the trip card that Dart has not confirmed yet. Kept on disk, as the tap may start the app from nothing.
@MainActor
enum TripCardTap {
    static let tapped = Notification.Name("TripCardTapped")
    private static let key = "tripCardTap"

    static var stored: (id: String, action: String)? {
        guard
            let m = UserDefaults.standard.dictionary(forKey: key) as? [String: String],
            let id = m["id"], let action = m["action"]
        else { return nil }
        return (id, action)
    }

    static func store(_ action: String) -> String {
        let id = UUID().uuidString
        UserDefaults.standard.set(["id": id, "action": action], forKey: key)
        NotificationCenter.default.post(name: tapped, object: nil)
        return id
    }

    /// Only the tap with this [id], so confirming an old one never drops a newer one.
    static func clear(_ id: String) {
        if stored?.id == id { UserDefaults.standard.removeObject(forKey: key) }
    }

    static func clearAll() {
        UserDefaults.standard.removeObject(forKey: key)
    }
}

/// iOS runs this in the app's process, starting it in the background if needed.
struct TripCardIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Answer the trip card"
    static var isDiscoverable = false

    /// A `TripCardAction` by its Dart name.
    @Parameter(title: "Action") var action: String

    init() {}
    init(_ action: String) { self.action = action }

    func perform() async throws -> some IntentResult {
        let id = await TripCardTap.store(action)
        await showTaken()
        // iOS may suspend the app once this returns, so give Dart a moment to act on it.
        for _ in 0..<20 {
            guard await TripCardTap.stored?.id == id else { break }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return .result()
    }

    /// The card answers the tap by itself; Dart's next update replaces this.
    private func showTaken() async {
        for activity in Activity<TripActivityAttributes>.activities {
            if action == "end" {
                await activity.end(nil, dismissalPolicy: .immediate)
                continue
            }
            var s = activity.content.state
            guard s.asks else { continue }
            s.asks = false
            s.title = action == "onBusYes" ? "Got it, you’re on" : "Got it, not on it"
            s.subtitle = "Updating your trip"
            s.compact = "…"
            await activity.update(ActivityContent(state: s, staleDate: activity.content.staleDate))
        }
    }
}
