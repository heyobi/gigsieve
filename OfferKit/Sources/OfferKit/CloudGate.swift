import Foundation

/// The business rule, enforced in code (user decision 2026-12-23):
/// - Free and the one-time Pro run 100% on the device and never call our server. After the sale they cost nothing.
/// - Everything that costs money (cloud backup, Claude summaries and coaching, odd-screen reading) exists ONLY
///   in the optional Coach subscription, and stops the moment the subscription ends.
/// - A per-subscriber daily dollar cap keeps the worst-case month below what the subscription earns.
/// Every network call in the app must ask `CloudGate.authorize` first. Phase 2 has no network code at all.
public struct CloudGate: Sendable {
    public enum Tier: Sendable, Equatable {
        case free
        case pro
        /// Coach subscription, active until `expires` (Pro features included).
        case coach(expires: Date)
    }

    public enum CallKind: String, Sendable, CaseIterable {
        case oddScreenRead      // Claude Haiku-class: unreadable card → structured fields
        case coachingTip        // Haiku-class: short "switch app / go to X" advice
        case shiftSummary       // Haiku-class: end-of-shift summary (Sonnet would cost ~$0.06 and not fit the cap)
        case backupSync         // our own backend write

        /// Conservative cost estimate per call in dollars (list prices 2026-12, padded ×2 for safety).
        public var estimatedCost: Double {
            switch self {
            case .oddScreenRead: return 0.0004   // ~1.5k in / 300 out on Haiku 5.5, ×2
            case .coachingTip: return 0.0008     // ~3k in / 400 out on Haiku 5.5, ×2
            case .shiftSummary: return 0.004     // ~8k in / 1.5k out on Haiku 5.5, ×2
            case .backupSync: return 0.00005     // database + bandwidth share
            }
        }
    }

    /// Subscription price and the share of the developer's net we allow AI and servers to use in the worst case.
    public var monthlyPrice: Double
    public var appleShare: Double
    public var maxCostShare: Double

    public init(monthlyPrice: Double = 2.99, appleShare: Double = 0.15, maxCostShare: Double = 0.6) {
        self.monthlyPrice = monthlyPrice; self.appleShare = appleShare; self.maxCostShare = maxCostShare
    }

    /// Daily dollar budget per subscriber: (price × (1 − Apple) × allowed share) / 31 days.
    public var dailyBudget: Double { monthlyPrice * (1 - appleShare) * maxCostShare / 31 }

    /// Worst case if a subscriber hits the cap every single day of a 31-day month.
    public var worstCaseMonthlyCost: Double { dailyBudget * 31 }

    public enum Decision: Equatable, Sendable {
        case allowed
        case deniedNotSubscribed
        case deniedExpired
        case deniedDailyCap
    }

    /// - Parameter spentToday: dollars of estimated cost already used today by this subscriber.
    public func authorize(_ kind: CallKind, tier: Tier, spentToday: Double, now: Date = Date()) -> Decision {
        switch tier {
        case .free, .pro:
            return .deniedNotSubscribed
        case .coach(let expires):
            guard now < expires else { return .deniedExpired }
            return spentToday + kind.estimatedCost <= dailyBudget ? .allowed : .deniedDailyCap
        }
    }
}

/// Counts estimated spend per calendar day (stored on the phone; the server keeps its own count too).
public struct DailySpend: Codable, Sendable, Equatable {
    public var day: String = ""
    public var dollars: Double = 0

    public init() {}

    public mutating func spent(on now: Date, calendar: Calendar = .current) -> Double {
        rollIfNeeded(now, calendar); return dollars
    }

    public mutating func record(_ kind: CloudGate.CallKind, now: Date, calendar: Calendar = .current) {
        rollIfNeeded(now, calendar); dollars += kind.estimatedCost
    }

    private mutating func rollIfNeeded(_ now: Date, _ calendar: Calendar) {
        let c = calendar.dateComponents([.year, .month, .day], from: now)
        let key = "\(c.year!)-\(c.month!)-\(c.day!)"
        if key != day { day = key; dollars = 0 }
    }
}
