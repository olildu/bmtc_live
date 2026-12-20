import ActivityKit
import Foundation

struct BusActivityAttributes: ActivityAttributes {
    enum Status: String, Codable, Hashable {
        case approaching, arriving, departed, noBus
    }

    struct ContentState: Codable, Hashable {
        var status: Status
        var etaDate: Date?
        var stopsAway: Int?
        var vehicleReg: String?
        var updatedAt: Date
    }

    var routeNo: String
    var headsign: String
    var boardStopName: String
    var serviceTag: String
}
