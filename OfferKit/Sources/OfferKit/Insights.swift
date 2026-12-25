import Foundation

/// What a store has been like lately. It follows the last few orders, so it changes when the store does.
public struct StoreMemory: Codable, Equatable, Sendable, Identifiable {
    public var name: String
    public var orders: Int
    /// Orders whose card was seen too, out of the last five.
    public var timed: Int
    /// Real minutes beyond the card's, the middle one of those.
    public var extraMinutes: Double
    /// The same beyond this driver's usual pace: what the store itself adds.
    public var storeMinutes: Double
    public var minutes: Double
    /// Dollars per hour on the way and in the store, after car costs.
    public var perHour: Double
    public var id: String { Self.key(name) }

    public static func key(_ store: String) -> String {
        String(OfferParser.withoutBranch(store).lowercased().filter { $0.isLetter || $0.isNumber })
    }

    /// One line for the panel, once there is something to say.
    public var note: String? {
        guard timed >= 2, abs(extraMinutes) >= 5 else { return nil }
        return String(format: "%@: last %d took about %.0f min %@", String(name.prefix(24)), timed, abs(extraMinutes), extraMinutes > 0 ? "longer" : "less")
    }

    public func apply(to c: inout MarketContext) {
        c.storeNote = note
        // Two slow evenings are worth a word, not yet a different answer.
        if timed >= 3 { c.storeWaitMinutes = min(max(storeMinutes, 0), 45) }
    }
}

/// One stretch of watching, with the orders read for it.
public struct Shift: Equatable, Sendable {
    public var start: Date
    public var end: Date
    public var offers = 0
    public var orders = 0
    public var pay = 0.0
    public var tips = 0.0
    public var miles = 0.0
    public var engagedMinutes = 0.0
    public var keep = 0.0
    public var hours: Double { end.timeIntervalSince(start) / 3600 }
    /// After car costs, for all of the time and not only the time on orders.
    public var perHour: Double? { orders > 0 && hours > 0.25 ? keep / hours : nil }
    public var waitingMinutes: Double { max(0, hours * 60 - engagedMinutes) }
}

extension Ledger {
    /// True while a stretch of watching has begun and not ended.
    public var isOnline: Bool {
        for e in events.reversed() {
            if case .online = e { return true }
            if case .offline = e { return false }
        }
        return false
    }

    /// Stores by how often they came up, from the last 60 days.
    public func stores(costPerMile: Double, now: Date = Date()) -> [StoreMemory] {
        var by: [String: [Delivery]] = [:]
        for d in deliveries where d.platform != .amazonFlex && now.timeIntervalSince(d.completedAt) < 60 * 86400 {
            guard let s = d.store else { continue }
            let k = StoreMemory.key(s)
            if k.count >= 3 { by[k, default: []].append(d) }
        }
        let shopPace = pace(shop: true)?.factor ?? 1, drivePace = pace(shop: false)?.factor ?? 1
        func middle(_ v: [Double]) -> Double {
            let s = v.sorted()
            return s.isEmpty ? 0 : s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2
        }
        return by.values.map { ds in
            let timed = ds.filter { ($0.shownMinutes ?? 0) >= 5 }.suffix(5)
            let minutes = ds.reduce(0) { $0 + $1.engagedMinutes }
            let keep = ds.reduce(0) { $0 + $1.total - $1.engagedMiles * costPerMile }
            return StoreMemory(name: OfferParser.withoutBranch(ds.last!.store!), orders: ds.count, timed: timed.count,
                               extraMinutes: middle(timed.map { $0.engagedMinutes - $0.shownMinutes! }),
                               storeMinutes: middle(timed.map { $0.engagedMinutes - $0.shownMinutes! * ($0.isShop == true ? shopPace : drivePace) }),
                               minutes: minutes / Double(ds.count), perHour: keep / max(minutes / 60, 1.0 / 60))
        }
        .sorted { ($0.orders, $1.name) > ($1.orders, $0.name) }
    }

    /// The latest stretch of watching. Breaks under an hour and a half belong to it. Amazon Flex blocks are left out:
    /// they are paid by the block, whether anything is watched or not.
    public func lastShift(costPerMile: Double, now: Date = Date()) -> Shift? {
        var spans: [(Date, Date)] = []
        var since: Date?
        for e in events {
            switch e {
            case .online(_, let d): if since == nil { since = d }
            case .offline(let d): if let s = since { spans.append((s, d)); since = nil }
            default: break
            }
        }
        if let s = since { spans.append((s, now)) }
        guard var (start, end) = spans.last else { return nil }
        for s in spans.dropLast().reversed() {
            guard start.timeIntervalSince(s.1) < 5400 else { break }
            start = s.0
            end = max(end, s.1)
        }
        guard end.timeIntervalSince(start) >= 600 else { return nil }
        var r = Shift(start: start, end: end)
        for e in events {
            // The last order may be finished after the eye was closed.
            if case .delivered(let d) = e, d.platform != .amazonFlex, d.completedAt > start, d.completedAt <= end.addingTimeInterval(1800) {
                r.orders += 1; r.pay += d.total; r.tips += d.tip; r.miles += d.engagedMiles; r.engagedMinutes += d.engagedMinutes
            }
            if case .offerSeen(let o) = e, o.platform != .amazonFlex, o.seenAt >= start, o.seenAt <= end { r.offers += 1 }
        }
        r.keep = r.pay - r.miles * costPerMile
        return r
    }
}
