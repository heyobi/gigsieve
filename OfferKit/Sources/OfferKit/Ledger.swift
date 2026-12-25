import Foundation

/// Event-sourced, append-only record of the driver's work. Everything else (week totals, opportunity, regime)
/// is recomputed from these events, so a gap or a duplicate import never corrupts state.
/// The platform's own records are the truth; our screen capture is only a sensor that may be switched off.
public enum LedgerEvent: Codable, Equatable, Sendable {
    case online(platforms: [Platform], at: Date)
    case offline(at: Date)
    case offerSeen(Offer)
    case offerTaken(key: String, at: Date)
    case offerSkipped(key: String, at: Date)
    case delivered(Delivery)
    /// A Prop 22 payment as the platform lists it (ground truth for calibration), at the moment it was paid.
    case prop22Adjustment(group: String, weekStart: Date, amount: Double)
    /// Pay without a delivery or block behind it.
    case extraPay(group: String, day: Date, amount: Double)
    /// The platform's own total for a week, with the time it was read.
    case platformWeek(group: String, weekStart: Date, amount: Double, readAt: Date)

    public var at: Date {
        switch self {
        case .online(_, let d), .offline(let d), .offerTaken(_, let d), .offerSkipped(_, let d): return d
        case .offerSeen(let o): return o.seenAt
        case .delivered(let d): return d.completedAt
        case .prop22Adjustment(_, let d, _), .extraPay(_, let d, _), .platformWeek(_, _, _, let d): return d
        }
    }

    /// Idempotency key: importing the same row twice (screen OCR, CSV, email) changes nothing.
    public var key: String {
        switch self {
        case .online(_, let d): return "on|\(Int(d.timeIntervalSince1970))"
        case .offline(let d): return "off|\(Int(d.timeIntervalSince1970))"
        case .offerSeen(let o): return "seen|\(o.dedupeKey)"
        case .offerTaken(let k, _): return "take|\(k)"
        case .offerSkipped(let k, _): return "skip|\(k)"
        case .delivered(let d): return "del|\(d.platform.prop22Group)|\(Int(d.completedAt.timeIntervalSince1970 / 60))|\(Int((d.total * 100).rounded()))"
        case .extraPay(let g, let d, let a): return "extra|\(g)|\(Int(d.timeIntervalSince1970))|\(Int((a * 100).rounded()))"
        case .platformWeek(let g, let w, _, _): return "week|\(g)|\(Int(w.timeIntervalSince1970))"
        case .prop22Adjustment(let g, let w, let a): return "p22|\(g)|\(Int(w.timeIntervalSince1970))|\(Int((a * 100).rounded()))"
        }
    }
}

/// One completed delivery as the platform's earnings screen breaks it down.
public struct Delivery: Codable, Equatable, Sendable {
    public var platform: Platform
    public var completedAt: Date
    public var engagedMinutes: Double
    public var engagedMiles: Double
    public var base: Double
    public var tip: Double
    public var promo: Double
    public var pickupCity: String?
    public var store: String?
    /// Tip the offer card promised (for tip-honesty calibration), if we saw the offer.
    public var shownTip: Double?
    /// True when the page did not show the tip: `base` then holds the whole pay and must not count as non-tip pay.
    public var tipUnknown: Bool?
    /// Minutes the offer card promised, if we saw the offer: the driver's real pace is learned from the difference.
    public var shownMinutes: Double?
    public var isShop: Bool?

    public init(platform: Platform, completedAt: Date, engagedMinutes: Double, engagedMiles: Double, base: Double,
                tip: Double, promo: Double = 0, pickupCity: String? = nil, store: String? = nil, shownTip: Double? = nil) {
        self.platform = platform; self.completedAt = completedAt; self.engagedMinutes = engagedMinutes
        self.engagedMiles = engagedMiles; self.base = base; self.tip = tip; self.promo = promo
        self.pickupCity = pickupCity; self.store = store; self.shownTip = shownTip
    }

    public var total: Double { base + tip + promo }

    /// A finished trip read from the history page.
    public init(platform: Platform, trip: PastTrip, pickupCity: String?) {
        self.init(platform: platform, completedAt: trip.completedAt, engagedMinutes: trip.minutes, engagedMiles: trip.miles,
                  base: trip.total - (trip.tip ?? 0), tip: trip.tip ?? 0, pickupCity: pickupCity)
        if trip.tip == nil { tipUnknown = true }
        isShop = trip.isShop
        store = trip.store
    }
}

public struct WeekTotals: Equatable, Sendable {
    public var engagedHours = 0.0
    public var engagedMiles = 0.0
    /// Base + promo: what counts toward the Prop 22 floor (tips excluded).
    public var nonTipPay = 0.0
    public var tips = 0.0
    public var floor = 0.0
    public var deliveries = 0
    public var adjustment = 0.0
    public var extra = 0.0
    /// Trips whose tip we have not seen: while there are any, `nonTipPay` is too high.
    public var unknownTips = 0

    /// Positive = the week is currently below the floor by this many dollars (Regime A so far).
    public var gapToFloor: Double { floor - nonTipPay }
}

public struct Ledger: Sendable {
    public private(set) var events: [LedgerEvent] = []
    private var keys: Set<String> = []

    public init(events: [LedgerEvent] = []) { events.forEach { append($0) } }

    /// Returns false when the event was already recorded.
    @discardableResult
    public mutating func append(_ e: LedgerEvent) -> Bool {
        guard keys.insert(e.key).inserted else { return false }
        let i = events.firstIndex { $0.at > e.at } ?? events.endIndex
        events.insert(e, at: i)
        return true
    }

    /// Keeps only the newest total of a week: it grows with every trip.
    @discardableResult
    public mutating func setPlatformWeek(group: String, weekStart: Date, amount: Double, readAt: Date) -> Bool {
        let e = LedgerEvent.platformWeek(group: group, weekStart: weekStart, amount: amount, readAt: readAt)
        if let i = events.firstIndex(where: { $0.key == e.key }) {
            guard case .platformWeek(_, _, let old, let at) = events[i], old != amount, at < readAt else { return false }
            keys.remove(e.key)
            events.remove(at: i)
        }
        return append(e)
    }

    /// What the platform says it paid that week, and how much of it has not been read order by order.
    public func coverage(group: String, weekOf: Date, calendar: Calendar = .current) -> (paid: Double, missing: Double)? {
        let start = Self.weekStart(weekOf, calendar: calendar)
        let paid = events.compactMap { e -> Double? in
            if case .platformWeek(group, let w, let a, _) = e, abs(w.timeIntervalSince(start)) < 7200 { return a }
            return nil
        }.last
        guard let paid else { return nil }
        let t = weekTotals(group: group, weekOf: weekOf, calendar: calendar)
        return (paid, max(0, paid - t.nonTipPay - t.tips - t.adjustment - t.extra))
    }

    /// Adds a delivery, or replaces the same trip when the new reading knows more. Two different trips can end in the same
    /// minute, so the pay or the length must agree too.
    @discardableResult
    public mutating func record(_ d: Delivery) -> Bool {
        let i = events.firstIndex {
            guard case .delivered(let o) = $0 else { return false }
            return o.platform.prop22Group == d.platform.prop22Group && abs(o.completedAt.timeIntervalSince(d.completedAt)) < 60
                && (abs(o.total - d.total) < 0.005
                    || abs(o.engagedMinutes - d.engagedMinutes) < 1 && abs(o.engagedMiles - d.engagedMiles) < 0.051)
        }
        if let i, case .delivered(let old) = events[i] {
            var d = d
            d.store = d.store ?? old.store
            d.shownMinutes = d.shownMinutes ?? old.shownMinutes
            d.isShop = d.isShop ?? old.isShop
            if old == d || (d.tipUnknown == true && old.tipUnknown != true && abs(old.total - d.total) < 0.005) { return false }
            keys.remove(events[i].key)
            events.remove(at: i)
            return append(.delivered(d))
        }
        return append(.delivered(d))
    }

    /// The offer card this finished trip came from: same pay, within four hours.
    public func offer(for trip: PastTrip) -> Offer? {
        let pay = trip.expected ?? trip.total
        return events.compactMap { e -> Offer? in if case .offerSeen(let o) = e { return o } else { return nil } }
            .filter { abs($0.pay - pay) < 0.011 && abs($0.seenAt.timeIntervalSince(trip.completedAt)) < 4 * 3600 }
            .min { abs($0.seenAt.timeIntervalSince(trip.completedAt)) < abs($1.seenAt.timeIntervalSince(trip.completedAt)) }
    }

    /// How long trips really take this driver compared with the time on the card (1.4 = 40% longer), and from how many.
    /// Nil until there are enough trips.
    public func pace(shop: Bool, minSamples: Int = 3) -> (factor: Double, trips: Int)? {
        let pairs = deliveries.filter { ($0.isShop ?? false) == shop }
            .compactMap { d in d.shownMinutes.map { (shown: $0, real: d.engagedMinutes) } }.filter { $0.shown >= 5 }
        guard pairs.count >= minSamples else { return nil }
        let f = pairs.map(\.real).reduce(0, +) / pairs.map(\.shown).reduce(0, +)
        return (min(max(f, 0.8), 2), pairs.count)
    }

    /// Of what trips paid above their own Prop 22 guarantee, how much was really tip (the rest was high base pay).
    /// 1 until there are enough trips with a known tip.
    public func tipShareAboveFloor(group: String, table: Prop22Table? = nil, minSamples: Int = 5) -> Double {
        let above = deliveries.filter { $0.platform.prop22Group == group && $0.tipUnknown != true }.compactMap { d -> (Double, Double)? in
            let extra = d.total - (table ?? .at(d.completedAt)).floor(engagedHours: d.engagedMinutes / 60, engagedMiles: d.engagedMiles, city: d.pickupCity)
            return extra > 0.5 ? (extra, min(d.tip, extra)) : nil
        }
        guard above.count >= minSamples else { return 1 }
        return above.map { $0.1 }.reduce(0, +) / above.map { $0.0 }.reduce(0, +)
    }

    public var deliveries: [Delivery] {
        events.compactMap { if case .delivered(let d) = $0 { return d } else { return nil } }
    }

    /// Prop 22 pay weeks run Monday 00:00 to Sunday 24:00 local time (Uber and DoorDash both use Monday starts).
    public static func weekStart(_ d: Date, calendar: Calendar = .current) -> Date {
        var cal = calendar; cal.firstWeekday = 2
        return cal.dateInterval(of: .weekOfYear, for: d)?.start ?? d
    }

    public func weekTotals(group: String, weekOf: Date, table: Prop22Table? = nil,
                           calendar: Calendar = .current) -> WeekTotals {
        let start = Self.weekStart(weekOf, calendar: calendar)
        let end = start.addingTimeInterval(7 * 86400)
        var t = WeekTotals()
        for d in deliveries where d.platform.prop22Group == group && d.completedAt >= start && d.completedAt < end {
            t.engagedHours += d.engagedMinutes / 60
            t.engagedMiles += d.engagedMiles
            t.nonTipPay += d.base + d.promo
            t.tips += d.tip
            t.floor += (table ?? .at(d.completedAt)).floor(engagedHours: d.engagedMinutes / 60, engagedMiles: d.engagedMiles, city: d.pickupCity)
            t.deliveries += 1
            if d.tipUnknown == true { t.unknownTips += 1 }
        }
        for case .prop22Adjustment(let g, let w, let a) in events where g == group && w >= start && w < end {
            t.adjustment += a
        }
        for case .extraPay(let g, let d, let a) in events where g == group && d >= start && d < end { t.extra += a }
        return t
    }

    /// Days of this week (up to `now`) with no events at all: the app asks the driver to open Earnings and scroll.
    public func missingDays(weekOf now: Date, workedWeekdays: Set<Int>, calendar: Calendar = .current) -> [Date] {
        let start = Self.weekStart(now, calendar: calendar)
        var out: [Date] = []
        var day = start
        while day < calendar.startOfDay(for: now) {
            let next = day.addingTimeInterval(86400)
            let wd = calendar.component(.weekday, from: day)
            if workedWeekdays.contains(wd) && !events.contains(where: { $0.at >= day && $0.at < next }) {
                out.append(day)
            }
            day = next
        }
        return out
    }

    /// Shown-vs-actual tip ratio for a platform (and store, when there is enough data there).
    public func tipRatio(platform: Platform, store: String? = nil, minSamples: Int = 5) -> Double {
        func ratio(_ ds: [Delivery]) -> Double? {
            let pairs = ds.compactMap { d in d.shownTip.map { ($0, d.tip) } }.filter { $0.0 > 0.5 }
            guard pairs.count >= minSamples else { return nil }
            return pairs.map { $0.1 }.reduce(0, +) / pairs.map { $0.0 }.reduce(0, +)
        }
        let mine = deliveries.filter { $0.platform.prop22Group == platform.prop22Group }
        if let s = store, let r = ratio(mine.filter { $0.store == s }) { return min(r, 1.5) }
        return min(ratio(mine) ?? 1, 1.5)
    }
}
