import ActivityKit
import Foundation

/// A whole trip on the lock screen. Every word is written in Dart (`LiveTrip`); the card only draws it.
struct TripActivityAttributes: ActivityAttributes {
    enum Phase: String, Codable, Hashable {
        case leaveSoon, leaveNow, walkToStop, waitBus, getOn, onBus, getReady, getOffNext, change, waitTrain, onMetro
        case lastWalk, arrived, missedBus, missTrain, noLiveBus, askOnBus, offline, offRoute

        /// Runs on the timetable or on foot, so [ContentState.due] stays true without updates.
        var byClock: Bool {
            switch self {
            case .change, .waitTrain, .onMetro, .lastWalk: return true
            default: return false
            }
        }
    }

    enum Tone: String, Codable, Hashable {
        case live, scheduled, act
    }

    enum Kind: String, Codable, Hashable {
        case walk, bus, metro, hail
    }

    /// Short keys: ActivityKit allows 4 KB for the whole state.
    struct Part: Codable, Hashable {
        var kind: Kind
        var tag: String
        var weight: Double

        enum CodingKeys: String, CodingKey {
            case kind = "k", tag = "t", weight = "w"
        }
    }

    struct ContentState: Codable, Hashable {
        var phase: Phase
        var badge: String
        var badgeTag: String
        var badgeKind: Kind
        var title: String
        var subtitle: String
        var big: String
        var bigCaption: String
        var tone: Tone
        var compact: String
        var due: Date?
        var parts: [Part]
        /// Part index + fraction done of it.
        var position: Double
        var vehicle: Kind
        var vehicleLive: Bool
        var foot: String
        var footTone: Tone?
        var arrival: String
        var also: String
        var asks: Bool
        var updatedAt: Date
    }
}
