import Foundation

/// Tells a new offer from the same card read again (its countdown ring keeps changing the screen).
/// Same pay within `window` seconds of the last sighting = the same card, unless the time or the distance is clearly
/// another one: two $3.50 offers in a row are two offers, and the driver must hear about both.
public struct RepeatFilter: Sendable {
    public var window: TimeInterval
    private var last: (cents: Int, minutes: Double?, miles: Double?)?
    private var lastSeen = Date.distantPast

    public init(window: TimeInterval = 90) { self.window = window }

    /// The place of the card was read and no card is there. The same offer coming back later is worth an answer again.
    /// A few seconds pass first: one bad read must not make the same card speak twice.
    public mutating func gone(at now: Date) {
        if now.timeIntervalSince(lastSeen) >= 12 { last = nil }
    }

    public mutating func isNew(_ offer: Offer, at now: Date) -> Bool {
        let cents = Int((offer.pay * 100).rounded())
        func differ(_ a: Double?, _ b: Double?, by limit: Double) -> Bool {
            guard let a, let b else { return false }
            return abs(a - b) > limit
        }
        defer { lastSeen = now }
        if let l = last, l.cents == cents, now.timeIntervalSince(lastSeen) <= window,
           !differ(l.minutes, offer.minutes, by: 3), !differ(l.miles, offer.miles, by: 0.5) {
            // A later look may see more of the card.
            last = (cents, l.minutes ?? offer.minutes, l.miles ?? offer.miles)
            return false
        }
        last = (cents, offer.minutes, offer.miles)
        return true
    }
}
