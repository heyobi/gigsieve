import Foundation
import OfferKit
import SwiftUI

/// App state. Everything is stored on this phone (App Group container shared with the watcher).
/// There is no network code in this target: cloud features will live behind `CloudGate` (Coach subscription only).
@MainActor
final class AppModel: ObservableObject {
    enum Tab: Hashable { case live, week, settings }
    enum Plan: String, Codable, CaseIterable { case free, pro }

    @Published var tab: Tab = .live
    /// CI screenshot tour only.
    @Published var showDiagnosticsForShots = false
    @Published var consented: Bool { didSet { defaults.set(consented, forKey: "consented") } }
    @Published var profile: DriverProfile { didSet { save(profile, "profile"); writeSnapshot() } }
    @Published var plan: Plan { didSet { defaults.set(plan.rawValue, forKey: "plan"); writeSnapshot() } }
    @Published var weeklyHoursGoal: Double { didSet { defaults.set(weeklyHoursGoal, forKey: "weeklyHours"); writeSnapshot() } }
    @Published var activePlatform: Platform { didSet { defaults.set(activePlatform.rawValue, forKey: "platform"); writeSnapshot() } }
    @Published var speak: Bool { didSet { defaults.set(speak, forKey: "speak"); writeSnapshot() } }

    @Published private(set) var ledger = Ledger()
    /// Made-up history shown on request. Kept in memory only and dropped as soon as watching starts.
    @Published private(set) var showingSample = false
    @Published private(set) var last: (offer: Offer, verdict: Verdict, lines: [String])?
    @Published private(set) var demoCard: SampleCard?
    @Published private(set) var demoBusy = false
    @Published private(set) var watching = false
    @Published private(set) var inAppWatching = false
    @Published private(set) var watchError: String?

    let valueModel = ValueModel()
    let parser = OfferParser()
    let speaker = Speaker()
    private let defaults = UserDefaults(suiteName: Shared.appGroup) ?? .standard
    private var bridge: WatcherBridge?
    private var screenWatcher: AnyObject?
    private let liveActivity = LiveActivityController()

    init() {
        let d = UserDefaults(suiteName: Shared.appGroup) ?? .standard
        consented = d.bool(forKey: "consented")
        profile = Self.load("profile", d) ?? DriverProfile()
        plan = Plan(rawValue: d.string(forKey: "plan") ?? "") ?? .free
        weeklyHoursGoal = d.object(forKey: "weeklyHours") as? Double ?? 30
        activePlatform = Platform(rawValue: d.string(forKey: "platform") ?? "") ?? .uberEats
        speak = d.object(forKey: "speak") as? Bool ?? true
        ledger = LedgerStore.load() ?? Ledger()
        bridge = WatcherBridge(onOffer: { [weak self] text in Task { @MainActor in self?.handleWatcher(text) } },
                               onTrips: { [weak self] in Task { @MainActor in self?.importTrips() } })
        writeSnapshot()
        importTrips()
    }

    // MARK: decisions

    func decide(_ offer: Offer, now: Date = Date()) -> Verdict {
        guard plan == .pro else { return valueModel.rulesVerdict(offer, profile: profile) }
        return valueModel.verdict(offer, profile: profile, context: context(for: offer, now: now))
    }

    func context(for offer: Offer, now: Date) -> MarketContext {
        let cal = Calendar.current
        let opp = OpportunityModel.build(from: ledger, costPerMile: profile.costPerMile)
        let perHour = opp.perHour(weekday: cal.component(.weekday, from: now), hour: cal.component(.hour, from: now))
        return MarketContext(opportunityPerHour: perHour,
                             regimeAProbability: regimeAProbability(offer.platform.prop22Group, now: now),
                             tipRatio: ledger.tipRatio(platform: offer.platform, store: offer.store),
                             tipShareAboveFloor: ledger.tipShareAboveFloor(group: offer.platform.prop22Group))
    }

    /// Without the driver's own deliveries the week forecast is only a generic guess, so it must not steer verdicts.
    private func regimeAProbability(_ group: String, now: Date = Date()) -> Double {
        ValueModel.regimeAProbability(profile, forecast: hasForecast(group, now: now) ? regime(for: group, now: now).probabilityRegimeA : nil)
    }

    /// The forecast needs own trips with known tips, and none missing this week: an unseen tip looks like base pay.
    func hasForecast(_ group: String, now: Date = Date()) -> Bool {
        ledger.deliveries.contains { $0.platform.prop22Group == group && $0.tipUnknown != true }
            && ledger.weekTotals(group: group, weekOf: now).unknownTips == 0
    }

    // MARK: finished trips

    private func importTrips() {
        guard !showingSample else { return }
        var latest: PastTrip?
        for t in Shared.loadTrips() {
            let platform: Platform = t.isUber ? .uberEats : activePlatform
            if ledger.record(Delivery(platform: platform, trip: t, pickupCity: profile.city)) { latest = t }
        }
        guard let t = latest else { return }
        LedgerStore.save(ledger)
        writeSnapshot()
        let pay = t.total.formatted(.currency(code: "USD"))
        liveActivity.note(t.tip == nil ? "Past trip \(pay) saved. Scroll down to its tip." : "Past trip \(pay) saved with its tip.")
    }

    /// Trips of this week whose tip was never on screen; the driver can type it.
    func tripsMissingTip(_ group: String) -> [Delivery] {
        let start = Ledger.weekStart(Date())
        return ledger.deliveries.filter { $0.platform.prop22Group == group && $0.tipUnknown == true && $0.completedAt >= start }
    }

    func setTip(_ tip: Double, for d: Delivery) {
        guard !showingSample, tip >= 0, tip <= d.total else { return }
        var n = d
        n.base = d.total - d.promo - tip
        n.tip = tip
        n.tipUnknown = nil
        if ledger.record(n) { LedgerStore.save(ledger); writeSnapshot() }
    }

    func regime(for group: String, now: Date = Date()) -> RegimeForecast.Result {
        let week = ledger.weekTotals(group: group, weekOf: now)
        let onlineHoursSoFar = week.engagedHours / 0.6
        let remaining = max(0, weeklyHoursGoal - onlineHoursSoFar)
        return RegimeForecast(city: profile.city).forecast(week: week, remainingHours: remaining,
                                                           history: DemoData.hourSamples(ledger))
    }

    // MARK: demo mode (synthetic cards → real Vision OCR → parser → verdict)

    func playDemo(_ card: SampleCard) {
        demoCard = card
        demoBusy = true
        let platform = card.platform
        Task.detached(priority: .userInitiated) {
            let lines: [String]
            if let img = CardRenderer.screen(card) { lines = (try? TextReader.lines(in: img)) ?? [] } else { lines = [] }
            await MainActor.run {
                self.demoBusy = false
                self.handle(lines: lines, platform: platform, now: card.expected.deliverByMinutes == nil ? Date() : SampleCard.referenceNow)
            }
        }
    }

    func handle(lines: [String], platform: Platform, now: Date = Date(), voice: Bool = true) {
        guard let parsed = parser.parse(lines: lines, platform: platform, now: now) else { return }
        let verdict = decide(parsed.offer, now: now)
        last = (parsed.offer, verdict, lines)
        if speak && voice { speaker.say(verdict) }
        Haptics.verdict(verdict.kind)
    }

    private func handleWatcher(_ text: Shared.OfferText) {
        watching = true
        if showingSample { hideSample() }
        // The watcher already spoke the verdict; the app only shows it and records the offer.
        handle(lines: text.lines, platform: activePlatform, now: text.at, voice: false)
        if let last { liveActivity.show(offer: last.offer, verdict: last.verdict) }
        if let o = last?.offer, ledger.append(.offerSeen(o)) { LedgerStore.save(ledger) }
    }

    // MARK: in-app watcher (iOS 27)

    @available(iOS 27.0, *)
    func toggleInAppWatch() {
        watchError = nil
        let watcher = (screenWatcher as? ScreenWatcher) ?? makeWatcher()
        if inAppWatching { watcher.stop() } else {
            if showingSample { hideSample() }
            writeSnapshot()
            watcher.start()
        }
    }

    @available(iOS 27.0, *)
    private func makeWatcher() -> ScreenWatcher {
        let w = ScreenWatcher { [weak self] state in
            Task { @MainActor in self?.watcherChanged(state) }
        }
        screenWatcher = w
        return w
    }

    private func watcherChanged(_ state: WatchState) {
        switch state {
        case .running:
            inAppWatching = true
            liveActivity.start(platform: activePlatform.displayName)
        case .stopped(let error):
            inAppWatching = false
            watchError = error
            liveActivity.end()
        }
    }

    func showSample() {
        showingSample = true
        ledger = DemoData.ledger(now: Date())
    }

    func hideSample() {
        showingSample = false
        ledger = LedgerStore.load() ?? Ledger()
        importTrips()
        writeSnapshot()
    }

    /// Hands the watcher extension what it needs to give the full verdict on its own while the app sleeps.
    func writeSnapshot() {
        guard !showingSample else { return }
        let opp = OpportunityModel.build(from: ledger, costPerMile: profile.costPerMile)
        let grid = (0...7).map { wd in (0..<24).map { h in wd == 0 ? 0 : opp.perHour(weekday: wd, hour: h) } }
        var regimeA: [String: Double] = [:], tipShare: [String: Double] = [:]
        for g in ["uber", "doorDash", "instacart", "grubhub"] {
            regimeA[g] = regimeAProbability(g)
            tipShare[g] = ledger.tipShareAboveFloor(group: g)
        }
        let snap = Shared.ContextSnapshot(pro: plan == .pro, platform: activePlatform.rawValue, perHour: grid,
                                          regimeA: regimeA, tipShare: tipShare, speak: speak,
                                          profileJSON: (try? JSONEncoder().encode(profile)) ?? Data())
        try? JSONEncoder().encode(snap).write(to: Shared.snapshotURL, options: .atomic)
    }

    // MARK: storage helpers

    private func save<T: Encodable>(_ v: T, _ key: String) {
        if let data = try? JSONEncoder().encode(v) { defaults.set(data, forKey: key) }
    }

    private static func load<T: Decodable>(_ key: String, _ d: UserDefaults) -> T? {
        d.data(forKey: key).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }
}

enum LedgerStore {
    static var url: URL { Shared.container.appendingPathComponent("ledger.json") }
    static func load() -> Ledger? {
        guard let data = try? Data(contentsOf: url),
              let events = try? JSONDecoder().decode([LedgerEvent].self, from: data) else { return nil }
        return Ledger(events: events)
    }
    static func save(_ l: Ledger) {
        try? JSONEncoder().encode(l.events).write(to: url, options: .atomic)
    }
}
