import Foundation

/// Where the driver works. The verdict is the same everywhere; only a few places add a pay rule of their own.
public enum Region {
    public struct State: Identifiable, Hashable, Sendable {
        public var code: String
        public var name: String
        public var id: String { code }
    }

    public static let states: [State] = """
        AL Alabama|AK Alaska|AZ Arizona|AR Arkansas|CA California|CO Colorado|CT Connecticut|DE Delaware|DC District of Columbia|\
        FL Florida|GA Georgia|HI Hawaii|ID Idaho|IL Illinois|IN Indiana|IA Iowa|KS Kansas|KY Kentucky|LA Louisiana|ME Maine|\
        MD Maryland|MA Massachusetts|MI Michigan|MN Minnesota|MS Mississippi|MO Missouri|MT Montana|NE Nebraska|NV Nevada|\
        NH New Hampshire|NJ New Jersey|NM New Mexico|NY New York|NC North Carolina|ND North Dakota|OH Ohio|OK Oklahoma|OR Oregon|\
        PA Pennsylvania|RI Rhode Island|SC South Carolina|SD South Dakota|TN Tennessee|TX Texas|UT Utah|VT Vermont|VA Virginia|\
        WA Washington|WV West Virginia|WI Wisconsin|WY Wyoming
        """.split(separator: "|").map { State(code: String($0.prefix(2)), name: String($0.dropFirst(3))) }

    public static func name(_ code: String?) -> String? { states.first { $0.code == code }?.name }

    /// Cities whose own rules or wages change something. Everywhere else in the state counts as the same.
    public static func cities(_ state: String?) -> [String] {
        switch state {
        case "CA": return Set(Prop22Table.ca2026.cityMinimumWage.keys).union(Prop22Table.ca2027.cityMinimumWage.keys).map(\.capitalized).sorted()
        case "NY": return [newYorkCity]
        case "WA": return [seattle]
        default: return []
        }
    }

    public static let newYorkCity = "New York City"
    public static let seattle = "Seattle"

    /// A rough starting value for the gas price in Settings. The driver sets the real one.
    public static func gasGuess(_ state: String?) -> Double {
        switch state {
        case nil, "CA", "HI": return 4.50
        case "WA": return 4.20
        case "OR", "NV", "AK": return 3.80
        default: return 3.10
        }
    }

    public enum PayRule: Sendable, Equatable { case prop22, seattle, newYorkCity }

    /// Seattle: the least an app must pay for one order, before tips, by the minutes and miles it takes.
    /// Seattle Office of Labor Standards. The 2027 rate per mile was not set yet on 25 Dec 2026: the 2026 one is used.
    public static func seattleMinimum(minutes: Double, miles: Double, at date: Date) -> Double {
        let new = Prop22Table.at(date).year >= 2027
        return max(minutes * (new ? 0.48 : 0.47) + miles * 0.80, new ? 5.54 : 5.34)
    }

    /// New York City: an hour's minimum before tips since 1 April 2026.
    public static let newYorkCityHour = 22.13
}

extension DriverProfile {
    public var payRule: Region.PayRule? {
        if prop22 { return .prop22 }
        if state == "WA", city == Region.seattle { return .seattle }
        if state == "NY", city == Region.newYorkCity { return .newYorkCity }
        return nil
    }

    /// Moving to another state takes its rules along, and the gas price unless the driver has set one.
    public mutating func move(to code: String?) {
        guard code != state else { return }
        if vehicle.gasPrice == Region.gasGuess(state) { vehicle.gasPrice = Region.gasGuess(code) }
        state = code
        prop22 = code == "CA"
        city = nil
    }
}
