import Foundation

/// "If I decline, what do I earn in the next hour?" learned from the driver's own online time,
/// per weekday × hour, including hours that brought nothing (zero-offer gaps are real data).
public struct OpportunityModel: Sendable {
    /// samples[weekday 1...7][hour 0...23] = net $/h of each online hour seen there.
    public private(set) var samples: [[[Double]]] = Array(repeating: Array(repeating: [], count: 24), count: 8)
    public var costPerMile: Double

    public init(costPerMile: Double = 0.25) { self.costPerMile = costPerMile }

    /// Cold-start prior for a large US metro (net $/h). Replaced as soon as the driver has 3+ own samples.
    public static func prior(hour: Int) -> Double {
        switch hour {
        case 11...13: return 22   // lunch rush
        case 17...20: return 25   // dinner rush
        case 21...23: return 17
        case 0...5: return 10
        default: return 14        // dead hours: a $5 no-tip offer can be right
        }
    }

    /// Rebuilds the samples from the ledger: each clock hour of online time gets the net it actually produced.
    public static func build(from ledger: Ledger, costPerMile: Double = 0.25, calendar: Calendar = .current) -> OpportunityModel {
        var m = OpportunityModel(costPerMile: costPerMile)
        var onlineSince: Date?
        var spans: [(Date, Date)] = []
        for e in ledger.events {
            switch e {
            case .online(_, let d): if onlineSince == nil { onlineSince = d }
            case .offline(let d): if let s = onlineSince { spans.append((s, d)); onlineSince = nil }
            default: break
            }
        }
        let ds = ledger.deliveries.filter { $0.platform != .amazonFlex }
        for (from, to) in spans {
            // Earnings are read by scrolling, newest first. Only between the first and the last order read is an empty
            // hour known to be empty; outside, orders may just not have been read.
            let read = ds.filter { $0.completedAt > from && $0.completedAt <= to.addingTimeInterval(1800) }
            guard let first = read.first, let last = read.last else { continue }
            let s = max(from, first.completedAt.addingTimeInterval(-first.engagedMinutes * 60)), e = min(to, last.completedAt)
            guard s < e else { continue }
            var h = calendar.dateInterval(of: .hour, for: s)!.start
            while h < e {
                let hEnd = h.addingTimeInterval(3600)
                let covered = min(hEnd, e).timeIntervalSince(max(h, s)) / 3600
                if covered >= 0.5 {
                    let net = ds.filter { $0.completedAt >= h && $0.completedAt < hEnd }
                        .reduce(0) { $0 + $1.total - $1.engagedMiles * costPerMile }
                    let wd = calendar.component(.weekday, from: h), hr = calendar.component(.hour, from: h)
                    m.samples[wd][hr].append(net / covered)
                }
                h = hEnd
            }
        }
        return m
    }

    /// Conservative expected $/h for this slot: the median of own samples blended with the prior while data is thin.
    public func perHour(weekday: Int, hour: Int) -> Double {
        let s = samples[max(1, min(7, weekday))][max(0, min(23, hour))].sorted()
        let prior = Self.prior(hour: hour)
        guard !s.isEmpty else { return prior }
        let median = s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2
        let w = min(1, Double(s.count) / 3)
        return w * median + (1 - w) * prior
    }

    /// The hours of the day that brought this driver the most, from at least `minSamples` own hours each.
    public func bestHours(minSamples: Int = 2, limit: Int = 3) -> [(hour: Int, perHour: Double, samples: Int)] {
        (0..<24).compactMap { h -> (Int, Double, Int)? in
            let s = (1...7).flatMap { samples[$0][h] }
            return s.count >= minSamples ? (h, s.reduce(0, +) / Double(s.count), s.count) : nil
        }
        .sorted { $0.1 > $1.1 }.prefix(limit).map { (hour: $0.0, perHour: $0.1, samples: $0.2) }
    }

    /// Share of online hours in this slot that produced nothing ("2 of the last 4 Tuesdays at 2 pm were empty").
    public func emptyShare(weekday: Int, hour: Int) -> Double? {
        let s = samples[weekday][hour]
        guard !s.isEmpty else { return nil }
        return Double(s.filter { $0 <= 0.01 }.count) / Double(s.count)
    }
}

/// Acceptance budget: the dollar cost of one more decline, rising as the projected rate nears the tier cutoff.
public struct AcceptanceBudget: Sendable {
    public var currentRate: Double     // 0...1 over the platform's window
    public var tierCutoff: Double?     // read from the platform's ratings screen; nil = no tier goal
    public var windowSize: Int         // e.g. last 100 offers
    public var perkValuePerWeek: Double

    public init(currentRate: Double, tierCutoff: Double?, windowSize: Int = 100, perkValuePerWeek: Double = 20) {
        self.currentRate = currentRate; self.tierCutoff = tierCutoff; self.windowSize = windowSize
        self.perkValuePerWeek = perkValuePerWeek
    }

    /// 0 when far above the cutoff; grows smoothly to the perk value per remaining decline at the line.
    public var declineCost: Double {
        guard let cut = tierCutoff else { return 0 }
        let headroom = (currentRate - cut) * Double(windowSize)   // declines left before falling under
        if headroom <= 0 { return perkValuePerWeek / 5 }
        return perkValuePerWeek / 5 * exp(-headroom / 3)
    }
}
