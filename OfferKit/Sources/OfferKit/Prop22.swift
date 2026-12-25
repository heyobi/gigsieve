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

    /// The rates that hold on a day. A new year needs a new table: until then the last one is used.
    public static func at(_ date: Date) -> Prop22Table { date >= newYear2027 ? .ca2027 : .ca2026 }
    private static let newYear2027: Date = {
        var c = DateComponents(); c.year = 2027; c.month = 1; c.day = 1
        c.timeZone = TimeZone(identifier: "America/Los_Angeles")
        return Calendar(identifier: .gregorian).date(from: c)!
    }()

    /// Per mile: California State Treasurer. Wages: UC Berkeley Labor Center inventory, read 25 Dec 2026, with the rates
    /// of 1 Jul 2026 where a city changes in July. Oakland's 2027 rate was not published yet, so the state's counts there.
    public static let ca2027 = Prop22Table(
        year: 2027, multiplier: 1.2, perMile: 0.38, stateMinimumWage: 17.40,
        cityMinimumWage: [
        "alameda": 17.76, "belmont": 19.60, "berkeley": 19.61, "burlingame": 18.47, "cupertino": 19.25, "daly city": 18.10,
        "east palo alto": 18.50, "el cerrito": 19.36, "emeryville": 20.34, "foster city": 18.36, "fremont": 18.05,
        "half moon bay": 18.52, "hayward": 18.39, "los altos": 19.25, "los angeles": 18.42, "malibu": 17.91,
        "menlo park": 18.05, "milpitas": 18.50, "mountain view": 20.25, "novato": 17.97, "palo alto": 19.25,
        "pasadena": 18.57, "petaluma": 18.93, "redwood city": 19.30, "richmond": 19.61, "san carlos": 18.35,
        "san diego": 18.35, "san francisco": 19.61, "san jose": 19.00, "san mateo": 19.25, "santa clara": 19.25,
        "santa monica": 18.47, "santa rosa": 18.83, "sonoma": 19.10, "south san francisco": 18.75, "sunnyvale": 20.05,
        "west hollywood": 20.94])

    /// Second half of 2026. Santa Rosa, Sonoma, South San Francisco and Sunnyvale are missing: the state's rate counts there.
    public static let ca2026 = Prop22Table(
        year: 2026, multiplier: 1.2, perMile: 0.37, stateMinimumWage: 16.90,
        cityMinimumWage: [
        "alameda": 17.76, "belmont": 18.95, "berkeley": 19.61, "burlingame": 17.86, "cupertino": 18.70, "daly city": 17.50,
        "east palo alto": 17.90, "el cerrito": 18.82, "emeryville": 20.34, "foster city": 17.85, "fremont": 18.05,
        "half moon bay": 17.91, "hayward": 17.79, "los altos": 18.70, "los angeles": 18.42, "malibu": 17.91,
        "menlo park": 17.55, "milpitas": 18.50, "mountain view": 19.70, "novato": 17.46, "oakland": 17.34,
        "palo alto": 18.70, "pasadena": 18.57, "petaluma": 18.31, "redwood city": 18.65, "richmond": 19.18,
        "san carlos": 17.75, "san diego": 17.75, "san francisco": 19.61, "san jose": 18.45, "san mateo": 18.60,
        "santa clara": 18.70, "santa monica": 18.47, "west hollywood": 20.25])

    public func hourlyFloor(city: String?) -> Double {
        let local = city.flatMap { cityMinimumWage[$0.lowercased()] } ?? 0
        return max(stateMinimumWage, local) * multiplier
    }

    /// Floor earned by one engaged segment.
    public func floor(engagedHours: Double, engagedMiles: Double, city: String?) -> Double {
        engagedHours * hourlyFloor(city: city) + engagedMiles * perMile
    }
}
