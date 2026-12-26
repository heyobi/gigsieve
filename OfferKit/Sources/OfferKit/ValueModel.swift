import Foundation

/// What the driver tells us once (all on-device).
public struct DriverProfile: Codable, Sendable {
    /// How picky the driver wants to be. `custom`: their own limits (`rules`).
    public enum Goal: String, Codable, Sendable, CaseIterable {
        case easy, balanced, high, custom
        /// Dollars per real hour an offer must leave after car costs.
        public var perHour: Double {
            switch self { case .easy: return 15; case .balanced, .custom: return 20; case .high: return 27 }
        }
    }

    public enum WeekMode: String, Codable, Sendable, CaseIterable { case auto, below, above }

    /// What a mile costs the driver, in the terms they know.
    public struct Vehicle: Codable, Sendable, Equatable {
        public var mpg = 30.0
        /// Dollars per gallon. Not looked up anywhere: the driver sets it.
        public var gasPrice = 4.50
        /// Tires, oil, repairs, lost value.
        public var wearPerMile = 0.10
        public init() {}
        public var costPerMile: Double { gasPrice / max(mpg, 1) + wearPerMile }
    }

    /// Fuel + wear per mile, dollars. Follows `vehicle`.
    public private(set) var costPerMile: Double
    private var car: Vehicle?
    public var vehicle: Vehicle {
        get { car ?? Vehicle() }
        set { car = newValue; costPerMile = newValue.costPerMile }
    }
    /// Two letters, such as "TX". Nil until the driver has said it.
    public var state: String?
    /// Pickup city for the Prop 22 floor (nil = state rate).
    public var city: String?
    /// Is California Prop 22 in force where the driver works?
    public var prop22: Bool
    /// Where the driver says this week stands against the Prop 22 floor. Nil or `.auto`: from their own history.
    public var weekMode: WeekMode?
    /// Nil means `.balanced`.
    public var goal: Goal?
    /// The driver's own estimate of how much longer shopping takes them (1.4 = 40%). Learned trips replace it.
    public var shopPace: Double?
    /// Minutes to reach the station before a block starts paying (nil: 20).
    public var blockTravelMinutes: Double?
    public var stationMinutes: Double { blockTravelMinutes ?? 20 }
    /// Areas the driver would rather not go to, and how much more an order there must pay (nil: $4).
    public var avoidAreas: [String]?
    public var avoidExtra: Double?
    public var areaExtra: Double { avoidExtra ?? 4 }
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
    /// What the last orders from this store were like, in one line.
    public var storeNote: String?
    /// Real time compared with the time on the card, for this kind of offer.
    public var pace = 1.0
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
    /// What stays after car costs, in dollars, and the time we expect it to really take.
    public var keep: Double? = nil
    public var realMinutes: Double? = nil
    /// Off for whole blocks, where the time includes the way to the station.
    public var speaksMinutes = true
    /// For an extra order: the extra alone, the order it is added to, and both.
    public var compare: [Line]? = nil

    public struct Line: Equatable, Sendable {
        public var title: String
        public var pay: Double
        public var minutes: Double
        public var perHour: Double
    }
}

/// V(o) = Now − Opp − Penalty  (see RESEARCH.md §5). Pure function, no I/O.
public struct ValueModel: Sendable {
    /// Nil: the rates of the day the offer was seen.
    public var fixedTable: Prop22Table?
    public init(table: Prop22Table? = nil) { fixedTable = table }

    /// The one entry point. Without `context` it is the free verdict.
    public func decide(_ o: Offer, profile p: DriverProfile, context: MarketContext?, pace: Double = 1) -> Verdict {
        var v = answer(o, profile: p, context: context, pace: pace)
        if let area = o.avoid, o.platform != .amazonFlex {
            // The numbers stay what they are; only the answer asks for more.
            var less = o
            less.pay = max(0.01, o.pay - p.areaExtra)
            let kind = answer(less, profile: p, context: context, pace: pace).kind
            v.reasons.insert(String(format: kind == v.kind ? "%@: counts $%.0f less, as you asked" : "%@: not worth it without $%.0f more", area, p.areaExtra), at: 0)
            v.kind = kind
        }
        if o.platform != .amazonFlex, let n = o.facts?.foodNearby {
            if n <= Self.quietArea {
                // The way back to where orders are is unpaid. Takes the area the driver avoids into account as well.
                var less = o
                less.pay = max(0.01, o.pay - Self.quietCost - (o.avoid == nil ? 0 : p.areaExtra))
                let kind = answer(less, profile: p, context: context, pace: pace).kind
                v.reasons.insert(n == 0 ? "Ends where there are no restaurants nearby" : "Ends in a quiet area, few restaurants nearby", at: 0)
                v.kind = kind
            } else if n >= Self.busyArea { v.reasons.append("Ends near many restaurants") }
        }
        if p.payRule == .seattle, o.platform != .amazonFlex, let miles = o.miles {
            v.reasons.append(String(format: "Seattle minimum: about $%.2f before tips", Region.seattleMinimum(minutes: o.engagedMinutes, miles: miles, at: o.seenAt)))
        }
        return v
    }

    /// Food places within about a kilometre of the drop-off. First guesses, not measured.
    static let quietArea = 3, busyArea = 15
    /// What an empty drive back is taken to cost, dollars.
    static let quietCost = 1.5

    private func answer(_ o: Offer, profile p: DriverProfile, context: MarketContext?, pace: Double) -> Verdict {
        if o.platform == .amazonFlex { return blockVerdict(o, profile: p) }
        if p.goal == .custom {
            let own = rulesVerdict(o, profile: p)
            // Limits the driver set by hand always hold, in Pro too.
            if context == nil || own.kind == .skip { return own }
        }
        guard let context else { return goalVerdict(o, profile: p, pace: pace) }
        return verdict(o, profile: p, context: context)
    }

    /// Dollars per hour a block must pay, with the way to the station counted as time.
    public static func blockBar(_ p: DriverProfile) -> Double {
        p.goal == .custom ? p.rules.minPerHour : (p.goal ?? .balanced).perHour
    }

    public static func blockPerHour(pay: Double, minutes: Double, profile p: DriverProfile, travel: Double? = nil) -> Double {
        pay / max((minutes + (travel ?? p.stationMinutes)) / 60, 0.25)
    }

    private func blockVerdict(_ o: Offer, profile p: DriverProfile) -> Verdict {
        let perHour = Self.blockPerHour(pay: o.pay, minutes: o.engagedMinutes, profile: p, travel: o.facts?.travel), bar = Self.blockBar(p)
        let h = Int(o.engagedMinutes) / 60, m = Int(o.engagedMinutes) % 60
        let length = [h > 0 ? "\(h) hour\(h == 1 ? "" : "s")" : nil, m > 0 ? "\(m) minutes" : nil].compactMap { $0 }.joined(separator: " ")
        var kind: Verdict.Kind = perHour >= bar ? .take : (perHour < bar * 0.9 ? .skip : .close)
        let travel = o.facts?.travel ?? p.stationMinutes
        var reasons = [length + " block"]
        if o.facts?.travel == nil {
            reasons.append(String(format: "Counts %.0f minutes to get there. Gas and extra tips not included", travel))
        } else {
            // A measured way says more than the length, and the panel has room for the first line only.
            reasons.insert(String(format: o.facts?.atStart == true ? "%.0f minutes away with traffic at that hour. Gas and extra tips not included"
                                      : "%.0f minutes away with traffic now. Gas and extra tips not included", travel), at: 0)
        }
        if let late = o.facts?.lateBy {
            if late > 0 {
                // A few minutes can be made up or not; more than that cannot.
                kind = late > 5 || kind == .skip ? .skip : .close
                reasons.insert(String(format: "%.0f minutes away: you would be %.0f late", travel, max(1, late)), at: 0)
            } else if late > -60 { reasons.insert(String(format: "%.0f minutes away: there %.0f minutes early", travel, -late), at: 0) }
        }
        if o.owned == true { reasons[0] = "Already yours. " + reasons[0] }
        return Verdict(kind: kind, value: perHour / bar - 1, netPerHour: perHour, payPerMile: nil, reasons: reasons,
                       usedModel: false, realMinutes: o.engagedMinutes + travel, speaksMinutes: false)
    }

    /// Time and miles in one number: dollars per real hour after car costs, against the chosen goal.
    public func goalVerdict(_ o: Offer, profile p: DriverProfile, pace: Double = 1) -> Verdict {
        let minutes = o.engagedMinutes * pace
        let miles = o.miles ?? max(0, (o.engagedMinutes - 8) / 3.2)
        let keep = o.pay - miles * (1 + p.returnShare) * p.costPerMile
        let perHour = keep / max(minutes / 60, 1.0 / 60)
        let target = (p.goal ?? .balanced).perHour
        let slack = perHour / target - 1
        let kind: Verdict.Kind = slack >= 0.05 ? .take : (slack <= -0.1 ? .skip : .close)
        var reasons = [String(format: "You keep $%.2f for %.0f minutes", keep, minutes)]
        if pace > 1.1 { reasons.append(Self.paceReason(o, minutes)) }
        reasons.append(String(format: "Your goal is $%.0f an hour", target))
        return Verdict(kind: kind, value: slack, netPerHour: perHour, payPerMile: o.miles.map { o.pay / max($0, 0.1) },
                       reasons: reasons, usedModel: false, keep: keep, realMinutes: minutes)
    }

    private static func paceReason(_ o: Offer, _ minutes: Double) -> String {
        String(format: "Takes you about %.0f minutes, not %.0f", minutes, o.engagedMinutes)
    }

    /// The driver's own limits, each checked on its own.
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
                       usedModel: false, keep: o.pay - (o.miles ?? 0) * (1 + p.returnShare) * p.costPerMile,
                       realMinutes: o.engagedMinutes)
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
        let table = fixedTable ?? .at(o.seenAt)
        let engagedH = o.engagedMinutes * c.pace / 60
        let miles = o.miles ?? max(0, (o.engagedMinutes - 8) / 3.2)
        let totalMiles = miles * (1 + p.returnShare)
        let returnH = miles * p.returnShare * 3.2 / 60
        let waitH = c.storeWaitMinutes / 60
        let totalH = engagedH + returnH + waitH
        let cost = totalMiles * p.costPerMile

        // Tip estimate: what the card shows above the floor for this engagement, scaled by honesty history.
        let floorHere = table.floor(engagedHours: engagedH, engagedMiles: miles, city: p.city)
        // The card was priced for the card's time, not for the time it really takes.
        let floorOnCard = table.floor(engagedHours: o.engagedMinutes / 60, engagedMiles: miles, city: p.city)
        let tipShown = o.includesTip ? max(0, o.pay - floorOnCard) : 0
        let tipExpected = tipShown * c.tipRatio
        let payCalibrated = o.pay - tipShown + tipExpected

        let nowB = payCalibrated - cost
        // Regime A: the platform tops base pay up to the floor, so time and miles are what earn. A higher base only
        // replaces part of that top-up, so of the pay above the floor only the tip share is extra money.
        let nowA = p.prop22 ? floorHere + tipExpected * c.tipShareAboveFloor - cost : nowB
        let pA = p.prop22 ? min(max(c.regimeAProbability, 0), 1) : 0
        let now = pA * nowA + (1 - pA) * nowB

        // The goal moves the bar up or down from what this hour usually brings.
        let opp = c.opportunityPerHour * totalH * ((p.goal ?? .balanced).perHour / DriverProfile.Goal.balanced.perHour)
        let penalty = c.lateRisk * c.lateCost
        let declineBonus = c.declineCost   // declining costs this much, so accepting "earns" it
        let v = now - opp - penalty + declineBonus

        var reasons: [(Double, String)] = []
        reasons.append((abs(now - opp), String(format: "Worth $%.2f to you, waiting about $%.2f", now, opp)))
        if pA > 0.5 { reasons.append((pA * 3, String(format: "Counts your likely Prop 22 top-up: about $%.0f plus tips", floorHere))) }
        if pA > 0.5, c.tipShareAboveFloor < 0.7, tipShown > 2 { reasons.append((pA * 2.5, "part of this pay may only replace your weekly top-up")) }
        if c.pace > 1.1 { reasons.append((3, Self.paceReason(o, engagedH * 60))) }
        if c.storeWaitMinutes >= 8, c.storeNote == nil { reasons.append((c.storeWaitMinutes / 4, String(format: "store usually adds %.0f min", c.storeWaitMinutes))) }
        if c.tipRatio < 0.8, tipShown > 0 { reasons.append((tipShown - tipExpected, String(format: "tips here often drop (%.0f%% kept)", c.tipRatio * 100))) }
        if c.declineCost > 0.5 { reasons.append((c.declineCost, "acceptance rate is near your tier line")) }

        let kind: Verdict.Kind = v > p.margin ? .take : (v < -p.margin ? .skip : .close)
        return Verdict(kind: kind, value: v, netPerHour: now / max(engagedH + waitH, 1.0 / 60),
                       payPerMile: o.miles.map { o.pay / max($0, 0.1) },
                       reasons: (c.storeNote.map { [$0] } ?? []) + reasons.sorted { $0.0 > $1.0 }.map { $0.1 }, usedModel: true,
                       prop22Floor: p.prop22 ? floorHere : nil, keep: now, realMinutes: (engagedH + waitH) * 60)
    }
}
