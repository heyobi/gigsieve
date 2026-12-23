import Foundation

/// Shared between the app and the screen watcher extension (compiled into both targets).
enum Shared {
    static let appGroup = "group.com.heyobi.gigsieve"
    /// Darwin notification the watcher posts after writing a new offer text.
    static let offerNotification = "com.heyobi.gigsieve.offer"

    /// The App Group folder; falls back to the app's own Documents in unsigned simulator builds.
    static var container: URL {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)
            ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    static var offerURL: URL { container.appendingPathComponent("latest-offer.json") }

    /// What the watcher hands over: only recognised text lines and a time. Never an image.
    struct OfferText: Codable, Equatable {
        var lines: [String]
        var at: Date
    }

    static var snapshotURL: URL { container.appendingPathComponent("context.json") }

    /// What the app has learned, in a compact form the watcher can use without loading the ledger
    /// (the extension has ~50 MB). Written by the app whenever it runs.
    struct ContextSnapshot: Codable {
        var pro: Bool
        var platform: String
        /// perHour[weekday 1...7][hour 0...23]; index 0 unused.
        var perHour: [[Double]]
        /// Regime A probability per Prop 22 group.
        var regimeA: [String: Double]
        var speak: Bool
        var profileJSON: Data
    }
}
