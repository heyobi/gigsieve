import Foundation
import OfferKit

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
        /// For an extra order: the one it is added to.
        var onto: Offer?
        /// For a block: when it starts and the address of its station, where the page shows them.
        var start: Date?
        var station: String?
        /// The block is already on the driver's schedule.
        var owned: Bool?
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
        /// Real tip share of the pay above the guarantee, per Prop 22 group.
        var tipShare: [String: Double]?
        /// Real time compared with the card's time, for "shop" and "drive" offers.
        var pace: [String: Double]?
        var speak: Bool
        var voice: VoiceLanguage?
        var profileJSON: Data
        /// The apps the driver works with, as Prop 22 groups.
        var apps: [String]?
        /// What the driver's stores have been like (Pro), by `StoreMemory.key`.
        var stores: [String: StoreMemory]?
    }

    static func handOver(_ text: OfferText) {
        guard let data = try? JSONEncoder().encode(text) else { return }
        try? data.write(to: offerURL, options: .atomic)
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                             CFNotificationName(offerNotification as CFString), nil, nil, true)
    }

    // MARK: what the driver's earnings pages say

    static var earningsURL: URL { container.appendingPathComponent("earnings-read.json") }

    /// Hands readings to the app, which may be asleep and collects them when it runs.
    static func handOver(_ items: [EarningsItem]) {
        try? JSONEncoder().encode(Array((read(earningsURL) + items).suffix(600))).write(to: earningsURL, options: .atomic)
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                             CFNotificationName(offerNotification as CFString), nil, nil, true)
    }

    /// Moves the file away first, so a reading that arrives meanwhile starts a new one and is not lost.
    static func collectEarnings() -> [EarningsItem] {
        let mine = container.appendingPathComponent("earnings-collected.json")
        let f = FileManager.default
        // Left over only if the app was closed before it had saved them.
        var items = read(mine)
        try? f.removeItem(at: mine)
        if (try? f.moveItem(at: earningsURL, to: mine)) != nil { items += read(mine) }
        return items
    }

    /// Call after saving.
    static func earningsSaved() { try? FileManager.default.removeItem(at: container.appendingPathComponent("earnings-collected.json")) }

    private static func read(_ url: URL) -> [EarningsItem] {
        (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode([EarningsItem].self, from: $0) } ?? []
    }

    // MARK: diagnostics (stay on this phone unless the driver shares them)

    static var statsURL: URL { container.appendingPathComponent("watcher-stats.json") }
    static var recentURL: URL { container.appendingPathComponent("recent-offers.json") }

    struct WatcherStats: Codable, Equatable {
        enum Source: String, Codable { case inApp, broadcast }
        var source: Source
        var startedAt: Date
        var updatedAt: Date
        var stoppedAt: Date?
        var batteryAtStart: Double?
        var batteryNow: Double?
        var framesLooked = 0
        var ocrRuns = 0
        var ocrMillisTotal = 0.0
        var ocrMillisMax = 0.0
        var offers = 0
        var memoryMB = 0.0
        var memoryPeakMB = 0.0
        /// Why it ended, and how often capture stopped by itself and went on.
        var stopReason: String?
        var resumed: Int?
        /// Warmest the phone got: 0 normal … 3 critical.
        var hottest: Int?

        init(source: Source, startedAt: Date, batteryAtStart: Double?) {
            self.source = source
            self.startedAt = startedAt
            updatedAt = startedAt
            self.batteryAtStart = batteryAtStart
            batteryNow = batteryAtStart
        }

        var hours: Double { max(updatedAt.timeIntervalSince(startedAt) / 3600, 0) }
        var ocrMillisAverage: Double { ocrRuns == 0 ? 0 : ocrMillisTotal / Double(ocrRuns) }
        /// Share of the session spent reading text: the part of the battery use that is ours.
        var readingShare: Double { hours > 0 ? ocrMillisTotal / 1000 / (hours * 3600) : 0 }
        /// Battery points lost per hour; nil until ten minutes have passed.
        var batteryPerHour: Double? {
            guard let a = batteryAtStart, let b = batteryNow, hours > 1.0 / 6 else { return nil }
            return (a - b) * 100 / hours
        }
    }

    static func loadStats() -> WatcherStats? {
        (try? Data(contentsOf: statsURL)).flatMap { try? JSONDecoder().decode(WatcherStats.self, from: $0) }
    }

    struct Stop: Codable { var at: Date; var reason: String }
    static var stopsURL: URL { container.appendingPathComponent("watcher-stops.json") }
    static func loadStops() -> [Stop] {
        (try? Data(contentsOf: stopsURL)).flatMap { try? JSONDecoder().decode([Stop].self, from: $0) } ?? []
    }
    static func logStop(_ reason: String, at: Date = Date()) {
        try? JSONEncoder().encode(Array((loadStops() + [Stop(at: at, reason: reason)]).suffix(20))).write(to: stopsURL, options: .atomic)
    }

    /// At launch: a session that never ended means that the app went away while watching.
    static func noteLostSession() {
        guard var s = loadStats(), s.source == .inApp, s.stoppedAt == nil else { return }
        let heat = ["normal", "warm", "hot", "very hot"][min(max(s.hottest ?? 0, 0), 3)]
        let why = String(format: "Gigsieve was closed while watching (%.0f MB, phone %@)", s.memoryMB, heat)
        logStop(why, at: s.updatedAt)
        s.stoppedAt = s.updatedAt
        s.stopReason = why
        try? JSONEncoder().encode(s).write(to: statsURL, options: .atomic)
    }

    static func loadRecent() -> [OfferText] {
        (try? Data(contentsOf: recentURL)).flatMap { try? JSONDecoder().decode([OfferText].self, from: $0) } ?? []
    }

    /// Keeps the text (never the image) of the last 50 offers.
    static func appendRecent(_ text: OfferText) {
        let all = Array((loadRecent() + [text]).suffix(50))
        try? JSONEncoder().encode(all).write(to: recentURL, options: .atomic)
    }

    static func clearDiagnostics() {
        try? FileManager.default.removeItem(at: recentURL)
        try? FileManager.default.removeItem(at: statsURL)
        try? FileManager.default.removeItem(at: stopsURL)
    }
}
