import Foundation

/// California Proposition 22 earnings floor, as data (rates change every year and by city).
/// Floor for a pay period = Σ engaged hours × 120% × minimum wage of the pickup city + engaged miles × per-mile rate.
/// Tips do not count toward the floor. Sources and status are in RESEARCH.md §4 (LA rate not confirmed officially).
public struct Prop22Table: Codable, Sendable {
    public var year: Int
    public var multiplier: Double
    public var perMile: Double
    public var stateMinimumWage: Double
    /// Local minimum wages higher than the state rate, keyed by lower-cased city name.
    public var cityMinimumWage: [String: Double]

    public init(year: Int, multiplier: Double, perMile: Double, stateMinimumWage: Double,
                cityMinimumWage: [String: Double]) {
        self.year = year; self.multiplier = multiplier; self.perMile = perMile
        self.stateMinimumWage = stateMinimumWage; self.cityMinimumWage = cityMinimumWage
    }

    /// 2026 values. `perMile` 0.37 and state wage 16.90 are official; Los Angeles 18.42 (from 1 Jul 2026)
    /// and West Hollywood come from secondary sources and must be re-checked before release.
    public static let ca2026 = Prop22Table(
        year: 2026, multiplier: 1.2, perMile: 0.37, stateMinimumWage: 16.90,
        cityMinimumWage: ["los angeles": 18.42, "west hollywood": 20.25])

    public func hourlyFloor(city: String?) -> Double {
        let local = city.flatMap { cityMinimumWage[$0.lowercased()] } ?? 0
        return max(stateMinimumWage, local) * multiplier
    }

    /// Floor earned by one engaged segment.
    public func floor(engagedHours: Double, engagedMiles: Double, city: String?) -> Double {
        engagedHours * hourlyFloor(city: city) + engagedMiles * perMile
    }
}
