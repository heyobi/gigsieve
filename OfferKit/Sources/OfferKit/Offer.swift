import Foundation

/// Gig platforms we know how to reason about. Names are used only inside the app (never in store assets).
/// Prop 22 treats one network company as one platform, so rides and eats from the same company share `prop22Group`.
public enum Platform: String, Codable, CaseIterable, Sendable {
    case uberEats, uber, doorDash, instacart, grubhub, amazonFlex, other

    public var prop22Group: String {
        switch self {
        case .uberEats, .uber: return "uber"
        default: return rawValue
        }
    }

    /// Store pictures only: no company names in them.
    nonisolated(unsafe) public static var neutralNames = false

    public var displayName: String {
        if Self.neutralNames { return self == .amazonFlex ? "Blocks" : "Deliveries" }
        switch self {
        case .uberEats: return "Uber Eats"
        case .uber: return "Uber"
        case .doorDash: return "DoorDash"
        case .instacart: return "Instacart"
        case .grubhub: return "Grubhub"
        case .amazonFlex: return "Amazon Flex"
        case .other: return "Other"
        }
    }
}

/// One offer as read from the screen. Every field the card did not show stays nil; the model is cautious about gaps.
public struct Offer: Codable, Equatable, Sendable {
    public var platform: Platform
    /// Total shown pay, in dollars.
    public var pay: Double
    /// True when the card says the pay includes an expected tip.
    public var includesTip: Bool
    /// Total engaged minutes the card shows (pickup + drop-off), if shown.
    public var minutes: Double?
    /// Total engaged miles the card shows, if shown.
    public var miles: Double?
    /// Number of orders/stops in the offer.
    public var stops: Int
    /// Store or restaurant name, if shown (used for wait-time and tip history, never sent anywhere).
    public var store: String?
    /// Minutes until "deliver by" time, when the card shows a deadline instead of a duration.
    public var deliverByMinutes: Double?
    public var seenAt: Date
    /// The driver also does the shopping: time matters far more than miles there.
    public var isShop: Bool?
    /// Items to shop for, when the card says so.
    public var items: Int?
    /// Offered on top of an order already accepted ("+$8.00"): pay, time and miles are only what it adds.
    public var isExtra: Bool?
    /// The area the driver would rather avoid that this order goes to, as they named it.
    public var avoid: String?
    /// A block already on the driver's schedule: judged when its page is opened, never counted as an offer.
    public var owned: Bool?
    /// What the map says, when the driver switched it on.
    public var facts: Facts?

    public struct Facts: Codable, Equatable, Sendable {
        /// Restaurants and food stores around the drop-off: where the next order would come from.
        public var foodNearby: Int?
        /// Minutes by car to the station of a block, with the traffic of now or, for a later block, of its start.
        public var travel: Double?
        /// The minutes are for the traffic at the start of the block.
        public var atStart: Bool?
        /// How many minutes after its start the driver would get there. Negative: early.
        public var lateBy: Double?
        public init(foodNearby: Int? = nil, travel: Double? = nil, lateBy: Double? = nil, atStart: Bool? = nil) {
            self.foodNearby = foodNearby; self.travel = travel; self.lateBy = lateBy; self.atStart = atStart
        }
    }

    public init(platform: Platform, pay: Double, includesTip: Bool = false, minutes: Double? = nil,
                miles: Double? = nil, stops: Int = 1, store: String? = nil, deliverByMinutes: Double? = nil,
                seenAt: Date = Date()) {
        self.platform = platform; self.pay = pay; self.includesTip = includesTip; self.minutes = minutes
        self.miles = miles; self.stops = stops; self.store = store; self.deliverByMinutes = deliverByMinutes
        self.seenAt = seenAt
    }

    /// Engaged minutes: the shown duration, else the deliver-by window, else a cautious guess from miles.
    public var engagedMinutes: Double {
        if let m = minutes, m > 0 { return m }
        if let d = deliverByMinutes, d > 0 { return d }
        // Shopping cards without a time: about 1.2 minutes an item plus checkout, then the drive.
        if isShop == true, let n = items { return Double(n) * 1.2 + 10 + (miles ?? 3) * 3.2 }
        if let mi = miles { return max(10, mi * 3.2 + 8) }  // ~19 mph city driving + 8 min handling
        return 30
    }

    /// A stable key for deduplication: same platform, same pay, same minute.
    public var dedupeKey: String {
        let minute = Int(seenAt.timeIntervalSince1970 / 60)
        return "\(platform.rawValue)|\(Int((pay * 100).rounded()))|\(minute)"
    }
}
