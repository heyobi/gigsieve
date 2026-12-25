import Foundation

/// "Will this platform's week end below the Prop 22 floor?" (RESEARCH.md §6)
/// Simulates the driver's remaining hours from their own history and counts how often non-tip pay ends under the floor.
public struct RegimeForecast: Sendable {
    /// One past online hour on this platform: engaged share, engaged miles per engaged hour, non-tip $ per engaged hour.
    public struct HourSample: Sendable, Equatable {
        public var engagedShare: Double
        public var milesPerEngagedHour: Double
        public var nonTipPerEngagedHour: Double
        public init(engagedShare: Double, milesPerEngagedHour: Double, nonTipPerEngagedHour: Double) {
            self.engagedShare = engagedShare; self.milesPerEngagedHour = milesPerEngagedHour
            self.nonTipPerEngagedHour = nonTipPerEngagedHour
        }
    }

    public struct Result: Sendable, Equatable {
        public var probabilityRegimeA: Double
        public var expectedGapAtWeekEnd: Double   // floor − non-tip pay; positive = platform tops up
        public var gapNow: Double
    }

    public var table: Prop22Table
    public var city: String?
    public init(table: Prop22Table? = nil, city: String? = "Los Angeles") { self.table = table ?? .at(Date()); self.city = city }

    /// Typical history when the driver has none yet (deliberately middle-of-the-road).
    public static let coldStartSamples: [HourSample] = [
        .init(engagedShare: 0.55, milesPerEngagedHour: 14, nonTipPerEngagedHour: 16),
        .init(engagedShare: 0.70, milesPerEngagedHour: 15, nonTipPerEngagedHour: 21),
        .init(engagedShare: 0.40, milesPerEngagedHour: 12, nonTipPerEngagedHour: 13),
        .init(engagedShare: 0.80, milesPerEngagedHour: 16, nonTipPerEngagedHour: 24),
    ]

    public func forecast(week: WeekTotals, remainingHours: Double, history: [HourSample],
                         runs: Int = 1000, seed: UInt64 = 42) -> Result {
        let pool = history.isEmpty ? Self.coldStartSamples : history
        let floorPerHour = table.hourlyFloor(city: city)
        var rng = SplitMix64(seed: seed)
        var below = 0
        var gapSum = 0.0
        let wholeHours = Int(remainingHours.rounded(.down))
        let fraction = remainingHours - Double(wholeHours)
        for _ in 0..<max(1, runs) {
            var floor = week.floor, pay = week.nonTipPay
            for i in 0...wholeHours {
                let w = i < wholeHours ? 1.0 : fraction
                guard w > 0 else { continue }
                let s = pool[Int(rng.next() % UInt64(pool.count))]
                let eh = s.engagedShare * w
                floor += eh * floorPerHour + eh * s.milesPerEngagedHour * table.perMile
                pay += eh * s.nonTipPerEngagedHour
            }
            if pay < floor { below += 1 }
            gapSum += floor - pay
        }
        let n = Double(max(1, runs))
        return Result(probabilityRegimeA: Double(below) / n, expectedGapAtWeekEnd: gapSum / n, gapNow: week.gapToFloor)
    }
}

/// Small deterministic RNG so forecasts are reproducible in tests.
public struct SplitMix64: RandomNumberGenerator, Sendable {
    private var state: UInt64
    public init(seed: UInt64) { state = seed }
    public mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}
