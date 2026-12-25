import Foundation

/// Remembers the order the driver is on, so that an extra order ("+$8.00") can be judged together with it.
/// Nobody tells us what was accepted, but the screen does. A driver on a trip is offered extras, one without a trip whole
/// orders: so the last whole order before an extra is the accepted one. An accepted store also shows up on the trip
/// pages, and after a declined offer the app goes back to looking for trips.
public struct RouteTracker: Sendable {
    /// Offers that may have been accepted.
    private var open: [Offer] = []
    private var route: Offer?
    private var firstSight: (store: String, at: Date)?
    private var lastCard = Date.distantPast

    public init() {}

    /// Call for every new offer. For an extra order: the order it is added to, or nil when that is not known.
    public mutating func offer(_ o: Offer, at now: Date) -> Offer? {
        expire(now)
        lastCard = now
        firstSight = nil
        guard o.isExtra == true else {
            // Shortly before a trip ends the next whole order may come: the trip still counts until its time is up.
            if let r = route, now.timeIntervalSince(r.seenAt) > r.engagedMinutes * 60 { route = nil }
            open.append(o)
            return nil
        }
        if route == nil { route = open.last { $0.isExtra != true } }
        open = [o]
        return route
    }

    /// Call for every page that was read. `isCard`: an offer card is in front.
    public mutating func page(_ lower: [String], isCard: Bool, at now: Date) {
        if isCard { lastCard = now; firstSight = nil; return }
        // A card on its way out, or read only in part, still shows the store.
        guard now.timeIntervalSince(lastCard) >= 15, !(open.isEmpty && route == nil) else { return }
        expire(now)
        if lower.contains(where: Self.isIdle) { open = []; route = nil; firstSight = nil; return }
        // Being cancelled: only its store showing up again would mean that it was kept.
        if lower.contains(where: Self.isCancelling) {
            if let r = route { open = [r]; route = nil } else { open = [] }
            firstSight = nil
            return
        }
        let text = lower.map(Self.plain)
        guard let o = open.last(where: { o in
            guard let s = o.store.map(Self.plain), s.count >= 4 else { return false }
            // The same store as the order already on the way proves nothing.
            if o.isExtra == true, let r = route?.store.map(Self.plain), r == s { return false }
            return text.contains { $0.contains(s) }
        }), let store = o.store else { return }
        guard let first = firstSight, first.store == store else { firstSight = (store, now); return }
        guard now.timeIntervalSince(first.at) >= 8 else { return }
        route = o.isExtra == true ? route.map { o.added(to: $0) } : o
        open = []
        firstSight = nil
    }

    private mutating func expire(_ now: Date) {
        func old(_ o: Offer) -> Bool { now.timeIntervalSince(o.seenAt) > (o.engagedMinutes * 1.5 + 20) * 60 }
        open.removeAll(where: old)
        if let r = route, old(r) { route = nil }
    }

    static func isIdle(_ l: String) -> Bool {
        let s = l.replacingOccurrences(of: "’", with: "'")
        return ["finding trips", "finding requests", "looking for trips", "you're offline", "go online"].contains { s.contains($0) && s.count <= $0.count + 6 }
    }

    /// The button on the last page before an order is given back.
    static func isCancelling(_ l: String) -> Bool {
        ["submit and cancel", "cancel trip", "cancel order", "trip canceled", "order canceled", "trip cancelled", "order cancelled"].contains { l.contains($0) && l.count <= $0.count + 6 }
    }

    private static func plain(_ s: String) -> String { String(s.lowercased().filter { $0.isLetter || $0.isNumber }) }
}

extension Offer {
    /// Both orders as one trip. The time and the miles on an extra order's card are what it adds.
    public func added(to base: Offer) -> Offer {
        var o = base
        o.pay = base.pay + pay
        o.includesTip = base.includesTip || includesTip
        o.minutes = base.engagedMinutes + engagedMinutes
        o.miles = base.miles.flatMap { a in miles.map { a + $0 } } ?? base.miles ?? miles
        o.stops = base.stops + stops
        o.isShop = base.isShop == true || isShop == true ? true : nil
        o.items = base.items.map { $0 + (items ?? 0) } ?? items
        o.isExtra = nil
        return o
    }
}

extension ValueModel {
    /// An extra order: the numbers are those of the whole trip with it, the answer also looks at the extra alone,
    /// so that a good first order cannot hide a bad second one.
    public static func extraVerdict(_ extra: Offer, onto base: Offer?, decide: (Offer) -> Verdict) -> Verdict {
        var alone = decide(extra)
        guard extra.isExtra == true else { return alone }
        guard let base else {
            alone.reasons.insert("Extra order, counted on its own", at: 0)
            return alone
        }
        let before = decide(base)
        var both = decide(extra.added(to: base))
        both.kind = alone.kind == .skip && both.kind == .take ? .close : alone.kind
        func line(_ title: String, _ o: Offer, _ v: Verdict) -> Verdict.Line {
            .init(title: title, pay: o.pay, minutes: v.realMinutes ?? o.engagedMinutes, perHour: v.netPerHour)
        }
        both.compare = [line("The extra alone", extra, alone), line("Your order", base, before), line("Both together", extra.added(to: base), both)]
        both.reasons.insert(String(format: "With your $%.0f order: $%.0f an hour, was $%.0f", base.pay, both.netPerHour, before.netPerHour), at: 0)
        return both
    }
}
