import Foundation

/// What the driver tells us once (all on-device).
public struct DriverProfile: Codable, Sendable {
    public enum WeekMode: String, Codable, Sendable, CaseIterable { case auto, below, above }

    /// Fuel + wear per mile, dollars.
    public var costPerMile: Double
    /// Pickup city for the Prop 22 floor (nil = state rate).
    public var city: String?
    /// Is California Prop 22 in force where the driver works?
    public var prop22: Bool
    /// Where the driver says this week stands against the Prop 22 floor. Nil or `.auto`: from their own history.
    public var weekMode: WeekMode?
    /// Empty return miles as a share of trip miles (driving back to a busy area).
    public var returnShare: Double
    /// Free rules (also used as the cold-start fallback for Pro).
    public var rules: Rules
    /// Decision margin in dollars: |V| below this is a "close call".
    public var margin: Double

    public init(costPerMile: Double = 0.25, city: String? = "Los Angeles", prop22: Bool = true,
                returnShare: Double = 0.3, rules: Rules = Rules(), margin: Double = 0.75) {
        self.costPerMile = costPerMile; self.city = city; self.prop22 = prop22
        self.returnShare = returnShare; self.rules = rules; self.margin = margin
    }
}

/// The simple, explainable rules everyone gets for free.
public struct Rules: Codable, Sendable, Equatable {
    public var minPerMile: Double
    public var minPerHour: Double
    public var maxMiles: Double
    public var minPay: Double

    public init(minPerMile: Double = 1.5, minPerHour: Double = 25, maxMiles: Double = 12, minPay: Double = 5) {
        self.minPerMile = minPerMile; self.minPerHour = minPerHour; self.maxMiles = maxMiles; self.minPay = minPay
    }
}

/// The learned context the full (Pro) model uses. Computed on the phone from the driver's own ledger.
public struct MarketContext: Sendable {
    /// Expected net dollars per hour if this offer is declined (a conservative quantile, includes empty gaps).
    public var opportunityPerHour: Double
    /// Probability that this platform's week ends below the Prop 22 floor (Regime A).
    public var regimeAProbability: Double
    /// Dollar cost of one more decline on this platform (acceptance budget shadow price).
    public var declineCost: Double
    /// Typical extra wait at this store, minutes (from history; 0 if unknown).
    public var storeWaitMinutes: Double
    /// Observed actual-tip / shown-tip ratio for this platform and store (1 = shown tips are honest).
    public var tipRatio: Double
    /// Of the pay above the Prop 22 guarantee, the share that is really tip (1 = all of it).
    public var tipShareAboveFloor: Double
    /// Probability this offer ends late (on-time rate risk), and its dollar weight.
    public var lateRisk: Double
    public var lateCost: Double

    public init(opportunityPerHour: Double, regimeAProbability: Double = 0, declineCost: Double = 0,
                storeWaitMinutes: Double = 0, tipRatio: Double = 1, tipShareAboveFloor: Double = 1, lateRisk: Double = 0, lateCost: Double = 2) {
        self.opportunityPerHour = opportunityPerHour; self.regimeAProbability = regimeAProbability
        self.declineCost = declineCost; self.storeWaitMinutes = storeWaitMinutes; self.tipRatio = tipRatio
        self.tipShareAboveFloor = tipShareAboveFloor
        self.lateRisk = lateRisk; self.lateCost = lateCost
    }
}

public struct Verdict: Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case take, skip, close }
    public var kind: Kind
    /// V(o) in dollars (positive = better than declining). For rules-only verdicts: the worst rule slack.
    public var value: Double
    public var netPerHour: Double
    public var payPerMile: Double?
    /// Short reasons, most important first ("$1.21/mi < $1.50").
    public var reasons: [String]
    public var usedModel: Bool
    /// What this trip adds to the week's Prop 22 floor, before tips. It is only paid out as part of a weekly top-up,
    /// when the whole week's non-tip pay ends below the floor.
    public var prop22Floor: Double? = nil

    /// One short spoken sentence.
    public var spoken: String {
        let head: String
        switch kind {
        case .take: head = "Take it"
        case .skip: head = "Skip"
        case .close: head = "Close call"
        }
        let rate = String(format: "%.0f dollars an hour", netPerHour)
        return "\(head). \(rate)." + (reasons.first.map { " \($0)." } ?? "")
    }
}

/// V(o) = Now − Opp − Penalty  (see RESEARCH.md §5). Pure function, no I/O.
public struct ValueModel: Sendable {
    public var table: Prop22Table
    public init(table: Prop22Table = .ca2026) { self.table = table }

    /// Free tier: rules only, fully explainable.
    public func rulesVerdict(_ o: Offer, profile p: DriverProfile) -> Verdict {
        let hours = o.engagedMinutes / 60
        let perHour = o.pay / max(hours, 1.0 / 60)
        let perMile = o.miles.map { o.pay / max($0, 0.1) }
        var fails: [(Double, String)] = []
        var passes: [String] = []
        if let pm = perMile {
            let slack = pm / p.rules.minPerMile - 1
            if slack < 0 { fails.append((slack, String(format: "$%.2f a mile, under $%.2f", pm, p.rules.minPerMile))) }
            else { passes.append(String(format: "$%.2f a mile", pm)) }
        }
        let hs = perHour / p.rules.minPerHour - 1
        if hs < 0 { fails.append((hs, String(format: "$%.0f an hour, under $%.0f", perHour, p.rules.minPerHour))) }
        if let mi = o.miles, mi > p.rules.maxMiles {
            fails.append((p.rules.maxMiles / mi - 1, String(format: "%.1f miles, over %.0f", mi, p.rules.maxMiles)))
        }
        if o.pay < p.rules.minPay {
            fails.append((o.pay / p.rules.minPay - 1, String(format: "pay under $%.0f", p.rules.minPay)))
        }
        let worst = fails.map { $0.0 }.min() ?? min(hs, perMile.map { $0 / p.rules.minPerMile - 1 } ?? hs)
        let kind: Verdict.Kind = fails.isEmpty ? (worst < 0.1 ? .close : .take) : (worst > -0.1 ? .close : .skip)
        let reasons = fails.sorted { $0.0 < $1.0 }.map { $0.1 } + passes
        return Verdict(kind: kind, value: worst, netPerHour: perHour, payPerMile: perMile, reasons: reasons,
                       usedModel: false)
    }

    /// Chance the week ends below the floor: the driver's own answer wins; otherwise the forecast, if there is one.
    public static func regimeAProbability(_ p: DriverProfile, forecast: Double?) -> Double {
        guard p.prop22 else { return 0 }
        switch p.weekMode ?? .auto {
        case .below: return 1
        case .above: return 0
        case .auto: return forecast ?? 0
        }
    }

    /// Pro tier: the full value function with opportunity cost, Prop 22 regime and account metrics.
    public func verdict(_ o: Offer, profile p: DriverProfile, context c: MarketContext) -> Verdict {
        let engagedH = o.engagedMinutes / 60
        let miles = o.miles ?? (o.engagedMinutes - 8) / 3.2
        let totalMiles = miles * (1 + p.returnShare)
        let returnH = miles * p.returnShare * 3.2 / 60
        let waitH = c.storeWaitMinutes / 60
        let totalH = engagedH + returnH + waitH
        let cost = totalMiles * p.costPerMile

        // Tip estimate: what the card shows above the floor for this engagement, scaled by honesty history.
        let floorHere = table.floor(engagedHours: engagedH, engagedMiles: miles, city: p.city)
        let tipShown = o.includesTip ? max(0, o.pay - floorHere) : 0
        let tipExpected = tipShown * c.tipRatio
        let payCalibrated = o.pay - tipShown + tipExpected

        let nowB = payCalibrated - cost
        // Regime A: the platform tops base pay up to the floor, so time and miles are what earn. A higher base only
        // replaces part of that top-up, so of the pay above the floor only the tip share is extra money.
        let nowA = p.prop22 ? floorHere + tipExpected * c.tipShareAboveFloor - cost : nowB
        let pA = p.prop22 ? min(max(c.regimeAProbability, 0), 1) : 0
        let now = pA * nowA + (1 - pA) * nowB

        let opp = c.opportunityPerHour * totalH
        let penalty = c.lateRisk * c.lateCost
        let declineBonus = c.declineCost   // declining costs this much, so accepting "earns" it
        let v = now - opp - penalty + declineBonus

        var reasons: [(Double, String)] = []
        reasons.append((abs(now - opp), String(format: "nets $%.2f vs $%.2f expected if you wait", now, opp)))
        if pA > 0.5 { reasons.append((pA * 3, String(format: "Prop 22 week: about $%.0f plus tips", floorHere))) }
        if pA > 0.5, c.tipShareAboveFloor < 0.7, tipShown > 2 { reasons.append((pA * 2.5, "part of this pay may only replace your weekly top-up")) }
        if c.storeWaitMinutes >= 8 { reasons.append((c.storeWaitMinutes / 4, String(format: "store usually adds %.0f min", c.storeWaitMinutes))) }
        if c.tipRatio < 0.8, tipShown > 0 { reasons.append((tipShown - tipExpected, String(format: "tips here often drop (%.0f%% kept)", c.tipRatio * 100))) }
        if c.declineCost > 0.5 { reasons.append((c.declineCost, "acceptance rate is near your tier line")) }

        let kind: Verdict.Kind = v > p.margin ? .take : (v < -p.margin ? .skip : .close)
        return Verdict(kind: kind, value: v, netPerHour: now / max(totalH, 1.0 / 60),
                       payPerMile: o.miles.map { o.pay / max($0, 0.1) },
                       reasons: reasons.sorted { $0.0 > $1.0 }.map { $0.1 }, usedModel: true,
                       prop22Floor: p.prop22 ? floorHere : nil)
    }
}
