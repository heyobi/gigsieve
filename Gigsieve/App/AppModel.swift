import Foundation
import OfferKit
import SwiftUI

/// App state. Everything is stored on this phone (App Group container shared with the watcher).
/// Only `Places` (Apple Maps, off by default) and StoreKit use the network, both through Apple: cloud features will live behind `CloudGate` (Coach subscription only).
@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()
    /// CI screenshot tour only.
    enum ShotSheet: Int, Identifiable { case advanced, diagnostics; var id: Int { rawValue } }
    enum Tab: Hashable { case live, week, settings }
    enum Plan: String, Codable, CaseIterable { case free, pro }

    @Published var tab: Tab = .live
    @Published var shotSheet: ShotSheet?
    @Published var showOrders = false
    @Published var showNumbers = false
    @Published var showPro = false
    /// CI only: the price button although the tour runs with Pro on.
    var paywallShot = false
    @Published var consented: Bool { didSet { defaults.set(consented, forKey: "consented") } }
    @Published var profile: DriverProfile { didSet { save(profile, "profile"); writeSnapshot() } }
    @Published var plan: Plan { didSet { defaults.set(plan.rawValue, forKey: "plan"); writeSnapshot() } }
    @Published var weeklyHoursGoal: Double { didSet { defaults.set(weeklyHoursGoal, forKey: "weeklyHours"); writeSnapshot() } }
    /// The apps this driver works with. Only these are switched to automatically; choosing one by hand adds it.
    @Published var myApps: Set<String> { didSet { defaults.set(Array(myApps), forKey: "myApps"); writeSnapshot() } }
    @Published var activePlatform: Platform { didSet { if !myApps.contains(activePlatform.prop22Group) { myApps.insert(activePlatform.prop22Group) }; defaults.set(activePlatform.rawValue, forKey: "platform"); writeSnapshot(); liveActivity.setPlatform(activePlatform.displayName) } }
    /// Asks Apple Maps about drop-offs and stations. Off until the driver switches it on.
    @Published var useMaps: Bool { didSet {
        defaults.set(useMaps, forKey: "useMaps")
        if useMaps { if inAppWatching && eyeOpen { Whereabouts.shared.start() } else { Whereabouts.shared.ask() } } else { Whereabouts.shared.stop() }
    } }
    @Published var speak: Bool { didSet { defaults.set(speak, forKey: "speak"); writeSnapshot() } }

    /// Nil: the phone's language.
    @Published var voice: VoiceLanguage? { didSet { defaults.set(voice?.rawValue, forKey: "voice"); writeSnapshot() } }

    @Published private(set) var ledger = Ledger()
    /// Made-up history shown on request. Kept in memory only and dropped as soon as watching starts.
    @Published private(set) var showingSample = false
    @Published private(set) var last: (offer: Offer, verdict: Verdict, lines: [String])?
    @Published private(set) var demoCard: SampleCard?
    @Published private(set) var demoBusy = false
    @Published private(set) var watching = false
    @Published private(set) var inAppWatching = false
    @Published private(set) var watchError: String?
    /// False while the driver closed the eye during a session.
    @Published private(set) var eyeOpen = false
    @Published private(set) var today = Today()

    /// What following the verdicts was worth today: average dollars per hour after car costs.
    struct Today: Equatable {
        var checked = 0
        var skipped = 0
        var takePerHour: Double?
        var skipPerHour: Double?
    }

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
        let known = d.bool(forKey: "consented")
        var p: DriverProfile = Self.load("profile", d) ?? DriverProfile(city: known ? "Los Angeles" : nil, prop22: known)
        // Builds up to 16 had only the question about California.
        if known, p.state == nil, p.prop22 { p.state = "CA" }
        profile = p
        plan = Plan(rawValue: d.string(forKey: "plan") ?? "") ?? .free
        weeklyHoursGoal = d.object(forKey: "weeklyHours") as? Double ?? 30
        let apps = Set(d.stringArray(forKey: "myApps") ?? [Platform.uberEats.prop22Group, Platform.amazonFlex.prop22Group])
        myApps = apps
        // Builds up to 13 could switch to an app the driver does not even have.
        let saved = Platform(rawValue: d.string(forKey: "platform") ?? "") ?? .uberEats
        activePlatform = apps.contains(saved.prop22Group) ? saved : .uberEats
        if let o = d.string(forKey: "otherPlatform").flatMap(Platform.init), !apps.contains(o.prop22Group) { d.removeObject(forKey: "otherPlatform") }
        voice = d.string(forKey: "voice").flatMap(VoiceLanguage.init)
        speak = d.object(forKey: "speak") as? Bool ?? true
        useMaps = d.bool(forKey: "useMaps")
        ledger = LedgerStore.load() ?? Ledger()
        if !d.bool(forKey: "cleaned7") {
            // Builds up to 6 also recorded our own screen and other pages as offers. Trips stay; the old file is kept.
            LedgerStore.backup()
            ledger = Ledger(events: ledger.events.filter { if case .offerSeen = $0 { return false } else { return true } })
            LedgerStore.save(ledger)
            d.set(true, forKey: "cleaned7")
        }
        // The app was closed while watching: the stretch ended when the watcher last wrote.
        Shared.noteLostSession()
        if ledger.isOnline {
            ledger.append(.offline(at: Shared.loadStats()?.updatedAt ?? Date()))
            LedgerStore.save(ledger)
        }
        bridge = WatcherBridge(onOffer: { [weak self] text in Task { @MainActor in self?.handleWatcher(text) } },
                               onTrips: { [weak self] in Task { @MainActor in self?.importTrips() } })
        writeSnapshot()
        importTrips()
        refreshToday()
        LiveActivityController.endLeftovers()
        EyeCommand.sessionRunning = { [weak self] in self?.inAppWatching ?? false }
        EyeCommand.isOpen = { [weak self] in self?.eyeOpen ?? false }
        EyeCommand.set = { [weak self] open in self?.setEye(open) }
        EyeCommand.stop = { [weak self] in
            self?.stopWatching()
            await LiveActivityController.endAll()
        }
        EyeCommand.switchPlatform = { [weak self] in self?.switchPlatform() }
        liveActivity.onGone = { [weak self] in
            guard let self, self.inAppWatching else { return }
            Shared.logStop(self.eyeOpen ? "The panel was swiped away" : "The eye was closed for two hours")
            self.stopWatching()
        }
    }

    func previewVoice() {
        let l = voice ?? .best(for: Locale.preferredLanguages)
        speaker.say(l.sentence(.take, perHour: 27, minutes: 35), in: l)
    }

    func refreshToday() {
        let start = Calendar.current.startOfDay(for: Date())
        var t = Today()
        var keep: [Verdict.Kind: Double] = [:], minutes: [Verdict.Kind: Double] = [:]
        for case .offerSeen(let o) in ledger.events where o.seenAt >= start {
            let v = decide(o, now: o.seenAt)
            t.checked += 1
            if v.kind == .skip { t.skipped += 1 }
            keep[v.kind, default: 0] += v.keep ?? o.pay
            minutes[v.kind, default: 0] += v.realMinutes ?? o.engagedMinutes
        }
        func rate(_ k: Verdict.Kind) -> Double? { minutes[k].flatMap { $0 > 0 ? (keep[k] ?? 0) / ($0 / 60) : nil } }
        t.takePerHour = rate(.take)
        t.skipPerHour = rate(.skip)
        today = t
    }

    // MARK: decisions

    func decide(_ offer: Offer, now: Date = Date()) -> Verdict {
        valueModel.decide(offer, profile: profile, context: plan == .pro ? context(for: offer, now: now) : nil,
                          pace: pace(shop: offer.isShop ?? false))
    }

    /// Real time compared with the card's time: learned in Pro, else the driver's own estimate for shopping.
    func pace(shop: Bool) -> Double {
        if plan == .pro, let p = ledger.pace(shop: shop) { return p.factor }
        return shop ? profile.shopPace ?? 1 : 1
    }

    func context(for offer: Offer, now: Date) -> MarketContext {
        let cal = Calendar.current
        let opp = OpportunityModel.build(from: ledger, costPerMile: profile.costPerMile)
        let perHour = opp.perHour(weekday: cal.component(.weekday, from: now), hour: cal.component(.hour, from: now))
        var c = MarketContext(opportunityPerHour: perHour,
                             regimeAProbability: regimeAProbability(offer.platform.prop22Group, now: now),
                             tipRatio: ledger.tipRatio(platform: offer.platform, store: offer.store),
                             tipShareAboveFloor: ledger.tipShareAboveFloor(group: offer.platform.prop22Group))
        c.pace = pace(shop: offer.isShop ?? false)
        if let s = offer.store {
            let k = StoreMemory.key(s)
            ledger.stores(costPerMile: profile.costPerMile, now: now).first { $0.id == k }?.apply(to: &c)
        }
        return c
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

    /// Anything known about this platform's week, so empty sections stay away.
    func hasWeek(_ group: String) -> Bool {
        let t = ledger.weekTotals(group: group, weekOf: Date())
        return t.deliveries > 0 || t.adjustment > 0 || t.extra > 0 || ledger.coverage(group: group, weekOf: Date()) != nil
    }

    // MARK: finished trips

    /// Everything the watcher read on earnings pages. Reading the same page again changes nothing.
    private func importTrips() {
        guard !showingSample else { return }
        let items = Shared.collectEarnings()
        guard !items.isEmpty else { return }
        var orders = 0, blocks = 0, other = false, groups: Set<String> = []
        for item in items {
            switch item {
            case .trip(let t):
                let platform: Platform = t.isUber ? .uberEats : activePlatform
                var d = Delivery(platform: platform, trip: t, pickupCity: profile.city)
                if let o = ledger.offer(for: t) {
                    // An extra's card shows only the minutes it adds, not its own.
                    if o.isExtra != true { d.shownMinutes = o.minutes }
                    d.isShop = d.isShop ?? o.isShop
                }
                if ledger.record(d) { orders += 1; groups.insert(platform.prop22Group) }
            case .prop22(let at, let amount):
                if ledger.append(.prop22Adjustment(group: "uber", weekStart: at, amount: amount)) { other = true; groups.insert("uber") }
            case .block(let start, let end, let amount):
                let d = Delivery(platform: .amazonFlex, completedAt: end, engagedMinutes: end.timeIntervalSince(start) / 60,
                                 engagedMiles: 0, base: amount, tip: 0)
                if ledger.record(d) { blocks += 1; groups.insert("amazonFlex") }
            case .blockExtra(let day, let amount):
                if ledger.append(.extraPay(group: "amazonFlex", day: day, amount: amount)) { other = true; groups.insert("amazonFlex") }
            case .weekTotal(let start, let amount):
                if ledger.setPlatformWeek(group: "uber", weekStart: start, amount: amount, readAt: Date()) { other = true }
                groups.insert("uber")
            }
        }
        if orders + blocks > 0 || other { LedgerStore.save(ledger) }
        Shared.earningsSaved()
        writeSnapshot()
        if let text = readingNote(orders: orders, blocks: blocks, groups: groups) { liveActivity.note(text) }
    }

    /// One line for the panel: what was just learned and what is still missing.
    private func readingNote(orders: Int, blocks: Int, groups: Set<String>) -> String? {
        var parts: [String] = []
        if orders > 0 { parts.append(orders == 1 ? "1 order read so far." : "\(orders) orders read so far.") }
        if blocks > 0 { parts.append(blocks == 1 ? "1 block read so far." : "\(blocks) blocks read so far.") }
        if groups.contains("uber"), let c = ledger.coverage(group: "uber", weekOf: Date()) {
            parts.append(c.missing < 0.5 ? "Whole week read: \(c.paid.formatted(.currency(code: "USD")))."
                         : "\(c.missing.formatted(.currency(code: "USD"))) not read yet: Earnings, Activity, scroll down.")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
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

    func handle(lines: [String], platform: Platform, now: Date = Date(), aloud: Bool = true, onto base: Offer? = nil, owned: Bool? = nil) {
        let read = platform == .amazonFlex ? BlockReader.blocks(lines).first?.offer(at: now)
            : parser.parse(lines: lines, platform: platform, now: now)?.offer
        guard var offer = read else { return }
        offer.avoid = Areas.match(lines, areas: profile.avoidAreas)
        offer.owned = owned
        let verdict = ValueModel.extraVerdict(offer, onto: base) { decide($0, now: now) }
        last = (offer, verdict, lines)
        if speak && aloud { speaker.say(verdict, in: voice) }
        Haptics.verdict(verdict.kind)
    }

    private func handleWatcher(_ text: Shared.OfferText) {
        watching = true
        if showingSample { hideSample() }
        // The watcher already spoke the verdict; the app only shows it and records the offer.
        // An order card is never a block: without this it would be lost while the app still believes in Flex.
        if activePlatform == .amazonFlex, AppSense.isOrderCard(text.lines) {
            sensed(AppSense.platform(text.lines.map { $0.lowercased() }) ?? .uberEats)
            if activePlatform == .amazonFlex { switchPlatform() }
        }
        handle(lines: text.lines, platform: activePlatform, now: text.at, aloud: false, onto: text.onto, owned: text.owned)
        if let last { liveActivity.show(offer: last.offer, verdict: last.verdict) }
        if let o = last?.offer, o.owned != true, ledger.append(.offerSeen(o)) { LedgerStore.save(ledger) }
        refreshToday()
        if let o = last?.offer, useMaps { addFacts(o, text) }
    }

    /// The first answer stands at once; the map may refine it a moment later, without another sound.
    private func addFacts(_ offer: Offer, _ text: Shared.OfferText) {
        let state = profile.state
        Task {
            await Places.shared.setState(state)
            guard let f = await Places.shared.facts(offer, text), Date().timeIntervalSince(text.at) < 20,
                  let now = last, now.offer.seenAt == offer.seenAt, now.offer.pay == offer.pay else { return }
            var o = now.offer
            o.facts = f
            let v = ValueModel.extraVerdict(o, onto: text.onto) { decide($0, now: text.at) }
            last = (o, v, now.lines)
            liveActivity.show(offer: o, verdict: v, quiet: true)
        }
    }

    // MARK: in-app watcher (iOS 27)

    /// The eye button in Control Center, on the Lock Screen and in the app.
    func setEye(_ open: Bool) {
        guard #available(iOS 27.0, *) else { tab = .live; return }
        if inAppWatching {
            (screenWatcher as? ScreenWatcher)?.setPaused(!open)
            liveActivity.setPaused(!open)
            eyeOpen = open
            if useMaps { if open { Whereabouts.shared.start() } else { Whereabouts.shared.stop() } }
        } else if open {
            tab = .live
            toggleInAppWatch()
        }
    }

    func stopWatching() {
        guard #available(iOS 27.0, *), inAppWatching else { return }
        (screenWatcher as? ScreenWatcher)?.stop()
    }

    /// Between Amazon Flex and whichever other app the driver used last.
    func switchPlatform() {
        if activePlatform == .amazonFlex {
            activePlatform = Platform(rawValue: defaults.string(forKey: "otherPlatform") ?? "") ?? .uberEats
        } else {
            defaults.set(activePlatform.rawValue, forKey: "otherPlatform")
            activePlatform = .amazonFlex
        }
    }

    /// The page in front belongs to another delivery app: follow the driver.
    private func sensed(_ p: Platform) {
        guard p.prop22Group != activePlatform.prop22Group, myApps.contains(p.prop22Group) else { return }
        if p == .amazonFlex { defaults.set(activePlatform.rawValue, forKey: "otherPlatform") }
        activePlatform = p
    }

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
        w.onPlatform = { [weak self] p in Task { @MainActor in self?.sensed(p) } }
        w.onHint = { [weak self] t in Task { @MainActor in self?.liveActivity.note(t, for: 45) } }
        w.onList = { [weak self] marks, note in Task { @MainActor in self?.liveActivity.showList(marks, note: note) } }
        w.facts = { [weak self] o, t in
            guard let self, await self.useMaps else { return nil }
            return await Places.shared.facts(o, t, within: 0.9)
        }
        screenWatcher = w
        return w
    }

    private func watcherChanged(_ state: WatchState) {
        switch state {
        case .running:
            inAppWatching = true
            eyeOpen = true
            if useMaps { Whereabouts.shared.start() }
            if !ledger.isOnline, ledger.append(.online(platforms: [activePlatform], at: Date())) { LedgerStore.save(ledger) }
            liveActivity.start(platform: activePlatform.displayName)
        case .stopped(let error):
            let wasWatching = inAppWatching
            inAppWatching = false
            eyeOpen = false
            Whereabouts.shared.stop()
            watchError = error
            if !showingSample, ledger.isOnline, ledger.append(.offline(at: Date())) { LedgerStore.save(ledger); writeSnapshot() }
            if wasWatching, error != nil { liveActivity.lost() } else { liveActivity.end() }
        }
    }

    func showSample() {
        showingSample = true
        ledger = DemoData.ledger(now: Date())
        refreshToday()
    }

    func hideSample() {
        showingSample = false
        ledger = LedgerStore.load() ?? Ledger()
        importTrips()
        writeSnapshot()
        refreshToday()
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
                                          regimeA: regimeA, tipShare: tipShare, pace: ["shop": pace(shop: true), "drive": pace(shop: false)], speak: speak, voice: voice,
                                          profileJSON: (try? JSONEncoder().encode(profile)) ?? Data(), apps: Array(myApps),
                                          stores: Dictionary(ledger.stores(costPerMile: profile.costPerMile).filter { $0.note != nil || $0.timed >= 3 }.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }))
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
    static func backup() {
        try? FileManager.default.copyItem(at: url, to: Shared.container.appendingPathComponent("ledger-before-build-7.json"))
    }
    static func save(_ l: Ledger) {
        try? JSONEncoder().encode(l.events).write(to: url, options: .atomic)
    }
}
