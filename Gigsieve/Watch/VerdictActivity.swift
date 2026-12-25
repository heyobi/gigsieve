import ActivityKit
import Foundation

/// Live Activity data, compiled into the app and the widget extension.
struct VerdictActivity: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        enum Kind: String, Codable { case waiting, paused, stopped, take, skip, close }
        var kind: Kind
        var pay: Double?
        var perHour: Double?
        var reason: String
        /// Prop 22 guarantee for this trip, before tips (Pro).
        var prop22Floor: Double?
        /// The delivery app being read; the panel can switch it.
        var platform: String?
        /// One answer per block on the list, in the order of the screen.
        var marks: [Kind]?
        /// The pay comes on top of an order already accepted.
        var extra: Bool?

        static let waiting = ContentState(kind: .waiting, pay: nil, perHour: nil, reason: "Watching for offers")
        static let paused = ContentState(kind: .paused, pay: nil, perHour: nil, reason: "Not reading. Tap the eye to go on.")
        /// Shown when the app stopped without saying goodbye.
        static let stopped = ContentState(kind: .stopped, pay: nil, perHour: nil, reason: "Tap the eye to start again.")
    }
    var platform: String
}
