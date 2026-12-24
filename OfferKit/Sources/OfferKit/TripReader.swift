import Foundation

/// A finished trip as the driver app's history page shows it.
public struct PastTrip: Codable, Equatable, Sendable {
    public var completedAt: Date
    public var total: Double
    public var minutes: Double
    public var miles: Double
    /// Nil until the pay breakdown with a tip line has been on screen.
    public var tip: Double?
    /// The page mentions Uber, so it is that platform whatever the driver selected.
    public var isUber: Bool
    /// "You were expected to earn $18.90": the pay the offer card showed.
    public var expected: Double?
    public var isShop: Bool?
    public var store: String?

    public init(completedAt: Date, total: Double, minutes: Double, miles: Double, tip: Double? = nil, isUber: Bool = false) {
        self.completedAt = completedAt; self.total = total; self.minutes = minutes; self.miles = miles
        self.tip = tip; self.isUber = isUber
    }
}

/// Reads finished trips while the driver browses their history. The tip sits further down the page, so it is attached
/// when it scrolls into view shortly after the header.
public struct TripReader: Sendable {
    private var open: PastTrip?
    private var openSeen = Date.distantPast
    public init() {}

    /// Returns a trip when something new was learned about it.
    public mutating func feed(_ rawLines: [String], at now: Date, calendar: Calendar = .current) -> PastTrip? {
        let lines = rawLines.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        if var trip = Self.header(lines, calendar: calendar) {
            trip.tip = Self.tip(lines, total: trip.total)
            if let o = open, o.completedAt == trip.completedAt, o.total == trip.total {
                openSeen = now
                guard o.tip == nil, trip.tip != nil else { return nil }
            }
            open = trip; openSeen = now
            return trip
        }
        guard var o = open, o.tip == nil, now.timeIntervalSince(openSeen) < 60,
              let tip = Self.tip(lines, total: o.total) else { return nil }
        o.tip = tip
        open = o
        return o
    }

    static func header(_ lines: [String], calendar: Calendar) -> PastTrip? {
        let lower = lines.map { $0.lowercased() }
        guard OfferParser.isPastTrip(lower),
              let date = lower.lazy.compactMap({ Self.date(in: $0, calendar: calendar) }).first,
              let total = lines.first(where: { OfferParser.isMostlyMoney($0) && !OfferParser.money(in: $0).isEmpty })
                .flatMap({ OfferParser.money(in: $0).first }), total > 0, total < 1000,
              let minutes = lower.lazy.compactMap({ OfferParser.minutes(in: $0) }).first, minutes > 0,
              let miles = lower.lazy.compactMap({ OfferParser.miles([$0]) }).first else { return nil }
        var trip = PastTrip(completedAt: date, total: total, minutes: minutes, miles: miles,
                            isUber: lower.contains { $0.contains("uber") })
        trip.expected = lines.first { $0.lowercased().contains("expected to earn") }.flatMap { OfferParser.money(in: $0).first }
            ?? Self.estimate(lines)
        if lower.contains(where: OfferParser.isShopLine) { trip.isShop = true }
        return trip
    }

    /// "The estimate for this trip, including / any upfront tip, was $7.14."
    static func estimate(_ lines: [String]) -> Double? {
        guard let i = lines.firstIndex(where: { $0.lowercased().contains("estimate for this trip") }) else { return nil }
        return lines[i...].prefix(3).lazy.compactMap { OfferParser.money(in: $0).first }.first
    }

    /// "Dec 3, 2026 • 2:10 PM"
    static func date(in l: String, calendar: Calendar) -> Date? {
        let months = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]
        guard let m = OfferParser.capture(#"\b([a-z]{3})[a-z]*\.? (\d{1,2}), (20\d\d)\D{1,6}(\d{1,2}):(\d{2})\s*(am|pm)"#, l),
              let month = months.firstIndex(of: m[0]), let day = Int(m[1]), let year = Int(m[2]),
              var hour = Int(m[3]), let minute = Int(m[4]) else { return nil }
        if m[5] == "pm", hour < 12 { hour += 12 }
        if m[5] == "am", hour == 12 { hour = 0 }
        return calendar.date(from: DateComponents(year: year, month: month + 1, day: day, hour: hour, minute: minute))
    }

    /// A line that is just "Tip" (or "Customer tip"), with its amount on the same line or the next one.
    static func tip(_ lines: [String], total: Double) -> Double? {
        for (i, line) in lines.enumerated() {
            let label = line.lowercased()
                .replacingOccurrences(of: #"\$\s?[\d,]+(\.\d{1,2})?"#, with: "", options: .regularExpression)
                .trimmingCharacters(in: CharacterSet.whitespaces.union(.punctuationCharacters))
            guard ["tip", "tips", "customer tip", "customer tips"].contains(label) else { continue }
            var amount = OfferParser.money(in: line).first
            if amount == nil, i + 1 < lines.count, OfferParser.isMostlyMoney(lines[i + 1]) {
                amount = OfferParser.money(in: lines[i + 1]).first
            }
            if let a = amount, a <= total + 0.005 { return a }
        }
        return nil
    }
}
