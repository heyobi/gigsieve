import ActivityKit
import Foundation

/// Live Activity data, compiled into the app and the widget extension.
struct VerdictActivity: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        enum Kind: String, Codable { case waiting, take, skip, close }
        var kind: Kind
        var pay: Double?
        var perHour: Double?
        var reason: String

        static let waiting = ContentState(kind: .waiting, pay: nil, perHour: nil, reason: "Watching for offers")
    }
    var platform: String
}
