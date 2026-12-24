import Foundation

/// Tells a new offer from the same card read again (its countdown ring keeps changing the screen).
/// Same pay within `window` seconds of the last sighting = the same card.
public struct RepeatFilter: Sendable {
    public var window: TimeInterval
    private var lastCents: Int?
    private var lastSeen = Date.distantPast

    public init(window: TimeInterval = 90) { self.window = window }

    public mutating func isNew(_ offer: Offer, at now: Date) -> Bool {
        let cents = Int((offer.pay * 100).rounded())
        defer { lastCents = cents; lastSeen = now }
        return cents != lastCents || now.timeIntervalSince(lastSeen) > window
    }
}
