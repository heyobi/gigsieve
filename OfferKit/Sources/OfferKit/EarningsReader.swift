import Foundation

/// One thing learned from the driver's own earnings pages.
public enum EarningsItem: Codable, Equatable, Sendable {
    case trip(PastTrip)
    /// The platform's Prop 22 payment, as its own row in the list.
    case prop22(at: Date, amount: Double)
    case block(start: Date, end: Date, amount: Double)
    /// Pay without a block behind it, such as "Manual Adjustment".
    case blockExtra(day: Date, amount: Double)
    /// What the platform says the week has paid so far: everything above must add up to it.
    case weekTotal(start: Date, amount: Double)
}

/// Reads the earnings lists while the driver simply scrolls through them. Rows carry a time but no date: the day stands
/// in a header that scrolls away. A row gets a day only from its header, the date filter, or a row already placed that is
/// still on screen. Anything else is reported as undated and never guessed.
public struct EarningsReader: Sendable {
    public struct Reading: Equatable, Sendable {
        public var items: [EarningsItem] = []
        /// Rows on this page whose day is not known.
        public var undated = 0
    }

    private var days: [String: Date] = [:]
    private var seen: [EarningsItem] = []
    public init() {}

    // MARK: which page is this?

    public static func isEarningsPage(_ lower: [String]) -> Bool {
        isFlexPage(lower) || isActivityList(lower)
            || lower.contains { l in ["your recent sessions", "net fare", "total earnings", "earnings activity"].contains { l.contains($0) } }
            || isWeekPage(lower)
    }

    static func isFlexPage(_ lower: [String]) -> Bool {
        lower.contains { $0.contains("payment sent") } || lower.contains("current balance") && lower.contains("cash out")
            || lower.contains("paid") && lower.contains { dayHeader($0) != nil } && lower.contains { BlockReader.windowMinutes($0) != nil }
    }

    static func isActivityList(_ lower: [String]) -> Bool {
        lower.contains { $0.contains("prop 22 earnings guarantee") && !$0.contains("how we") }
            || lower.contains { row($0) != nil } && lower.contains { clock($0) != nil }
    }

    static func isWeekPage(_ lower: [String]) -> Bool {
        lower.contains { weekRange($0) != nil } && lower.contains("see details") && lower.contains { $0.hasPrefix("active") }
    }

    // MARK: reading

    /// Returns only what this page adds to what was read before.
    public mutating func feed(_ rawLines: [String], at now: Date, calendar: Calendar = .current) -> Reading {
        let lines = rawLines.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        let lower = lines.map { $0.lowercased() }
        var r = Reading()
        if Self.isFlexPage(lower) {
            r.items = Self.flex(lines, lower, now: now, calendar: calendar)
        } else if Self.isWeekPage(lower) {
            if let w = Self.week(lines, lower, now: now, calendar: calendar) { r.items = [w] }
        } else if Self.isActivityList(lower) {
            r = activity(lines, lower, now: now, calendar: calendar)
        }
        r.items = r.items.filter { !seen.contains($0) }
        seen = Array((seen + r.items).suffix(600))
        return r
    }

    /// Uber: "$9.40" + "9:27 AM", "Delivery · 9 min 17 sec · 1.84 mi", maybe "$3.10 Tip", a map, store, drop-off.
    private mutating func activity(_ lines: [String], _ lower: [String], now: Date, calendar: Calendar) -> Reading {
        struct Row { var at: Int; var minute: Int; var amount: Double; var minutes = 0.0; var miles = 0.0
            var tip: Double?; var shop = false; var store: String?; var prop22 = false
            var key: String { prop22 ? "p22|\(minute)|\(amount)" : "\(minute)|\(Int((miles * 100).rounded()))|\(Int((minutes * 60).rounded()))" } }
        let rowAt = lines.indices.filter { Self.row(lower[$0]) != nil || lower[$0].hasPrefix("prop 22 earnings guarantee") }
        var rows: [Row] = []
        for (k, i) in rowAt.enumerated() {
            // Amount and time stand right above the description; the time may be read after it.
            let above = max(k > 0 ? rowAt[k - 1] + 1 : 0, i - 2)..<i
            guard let amount = above.reversed().lazy.filter({ !lower[$0].contains("tip") }).compactMap({ OfferParser.money(in: lines[$0]).first }).first,
                  amount > 0, amount < 1000,
                  let minute = above.reversed().lazy.compactMap({ Self.clock(lower[$0]) }).first
                    ?? (i + 1 < lines.count ? Self.clock(lower[i + 1]) : nil) else { continue }
            var row = Row(at: i, minute: minute, amount: amount)
            if let d = Self.row(lower[i]) {
                row.minutes = d.minutes; row.miles = d.miles
                row.shop = OfferParser.isShopLine(lower[i])
                let below = Array((i + 1)..<(k + 1 < rowAt.count ? rowAt[k + 1] : lines.count))
                row.tip = below.lazy.compactMap { Self.tipLine(lower[$0]) }.first.flatMap { $0 <= amount + 0.005 ? $0 : nil }
                // The drop-off address closes the row. Down to there without a tip line means there was no tip.
                if let end = below.first(where: { lower[$0].hasSuffix(", usa") }) {
                    if row.tip == nil, !below.contains(where: { lower[$0].contains("tip") }) { row.tip = 0 }
                    if end - 1 > i, Self.clock(lower[end - 1]) == nil, Self.tipLine(lower[end - 1]) == nil {
                        row.store = OfferParser.withoutBranch(lines[end - 1])
                    }
                }
            } else { row.prop22 = true }
            rows.append(row)
        }

        let headers = lines.indices.compactMap { i in Self.dayHeader(lower[i]).flatMap { Self.date($0, now: now, calendar: calendar) }.map { (at: i, day: $0) } }
        let filter = Self.filterDay(lower, now: now, calendar: calendar)
        let known = days
        var r = Reading()
        // Rows between two headers share one day.
        for part in 0...headers.count {
            let from = part == 0 ? -1 : headers[part - 1].at, to = part < headers.count ? headers[part].at : lines.count
            let group = rows.filter { $0.at > from && $0.at < to }
            let day = part > 0 ? headers[part - 1].day : filter ?? group.lazy.compactMap { known[$0.key] }.first
            guard let day else { r.undated += group.count; continue }
            for row in group {
                days[row.key] = day
                guard let at = calendar.date(bySettingHour: row.minute / 60, minute: row.minute % 60, second: 0, of: day), at <= now.addingTimeInterval(120) else { continue }
                if row.prop22 { r.items.append(.prop22(at: at, amount: row.amount)); continue }
                var t = PastTrip(completedAt: at, total: row.amount, minutes: row.minutes, miles: row.miles, tip: row.tip, isUber: true)
                t.isShop = row.shop
                t.store = row.store
                r.items.append(.trip(t))
            }
        }
        return r
    }

    /// Amazon Flex: "Sun, Dec 6" + "$75", "18:00 - 21:00", "Paid"; payments to the bank stand between the blocks.
    private static func flex(_ lines: [String], _ lower: [String], now: Date, calendar: Calendar) -> [EarningsItem] {
        lines.indices.compactMap { i in
            let window = times(lower[i])
            guard window != nil || lower[i].contains("adjustment") else { return nil }
            // The row starts after the state of the row above it.
            let near = lines[max(0, i - 3)..<i].indices
            let from = near.last { lower[$0] == "paid" || lower[$0] == "pending" || times(lower[$0]) != nil }.map { $0 + 1 } ?? near.lowerBound
            guard let day = (from..<i).lazy.compactMap({ dayHeader(lower[$0]) }).first.flatMap({ date($0, now: now, calendar: calendar) }),
                  let amount = (from..<i).lazy.filter({ OfferParser.isMostlyMoney(lines[$0]) }).compactMap({ OfferParser.money(in: lines[$0]).first }).first,
                  amount > 0, amount < 1000 else { return nil }
            guard let (start, minutes) = window else { return .blockExtra(day: day, amount: amount) }
            guard let s = calendar.date(bySettingHour: start / 60, minute: start % 60, second: 0, of: day), (30...720).contains(minutes) else { return nil }
            return .block(start: s, end: s.addingTimeInterval(minutes * 60), amount: amount)
        }
    }

    private static func week(_ lines: [String], _ lower: [String], now: Date, calendar: Calendar) -> EarningsItem? {
        guard let i = lower.firstIndex(where: { weekRange($0) != nil }), let r = weekRange(lower[i]),
              let first = date(r, now: now, calendar: calendar),
              let amount = lines[(i + 1)...].prefix(3).lazy.filter({ OfferParser.isMostlyMoney($0) }).compactMap({ OfferParser.money(in: $0).first }).first
        else { return nil }
        return .weekTotal(start: first, amount: amount)
    }

    // MARK: pieces

    struct Day: Equatable { var weekday: Int?; var month: Int; var day: Int }

    /// "Delivery · 9 min 17 sec · 1.84 mi". Offer cards write their total in brackets.
    static func row(_ l: String) -> (minutes: Double, miles: Double)? {
        guard !l.contains("("), !l.contains("total"), !l.contains("away"), !l.contains("$"),
              let m = OfferParser.capture(#"^[a-z][a-z &+]{3,}\W+(?:(\d+)\s*hrs?\b\W*)?(?:(\d+)\s*mins?\b\W*)?(?:(\d+)\s*secs?\b\W*)?(\d+(?:\.\d+)?)\s*mi(?:les?)?$"#, l),
              let miles = Double(m[3]) else { return nil }
        let minutes = (Double(m[0]) ?? 0) * 60 + (Double(m[1]) ?? 0) + (Double(m[2]) ?? 0) / 60
        // Faster than any road allows means a digit was misread.
        guard minutes > 0, minutes < 900, miles / (minutes / 60) < 90 else { return nil }
        return (minutes, miles)
    }

    /// Minutes since midnight for a line that ends in one time of day, with AM or PM.
    static func clock(_ l: String) -> Int? {
        guard !l.contains("$") || OfferParser.money(in: l).count == 1,
              let m = OfferParser.capture(#"^(?:\$\s?[\d.,]+\s+)?(\d{1,2})[:.](\d{2})\s*(am|pm)$"#, l),
              let h = Int(m[0]), let min = Int(m[1]), (1...12).contains(h), min < 60 else { return nil }
        return (h % 12 + (m[2] == "pm" ? 12 : 0)) * 60 + min
    }

    static func tipLine(_ l: String) -> Double? {
        l.range(of: #"\$\s?[\d.,]+\s*tips?$"#, options: .regularExpression) == nil ? nil : OfferParser.money(in: l).last
    }

    private static let weekdays = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"]
    private static let months = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]

    /// "Thu, Dec 3" and nothing else on the line.
    static func dayHeader(_ l: String) -> Day? {
        guard let m = OfferParser.capture(#"^(sun|mon|tue|wed|thu|fri|sat)[a-z]*[,.]?\s*([a-z]{3})[a-z]*\.? (\d{1,2})$"#, l),
              let wd = weekdays.firstIndex(of: m[0]), let mo = months.firstIndex(of: m[1]), let d = Int(m[2]) else { return nil }
        return Day(weekday: wd + 1, month: mo + 1, day: d)
    }

    /// "Nov 30 - Dec 7": weeks run Monday to Monday.
    static func weekRange(_ l: String) -> Day? {
        guard let m = OfferParser.capture(#"^([a-z]{3})[a-z]* (\d{1,2})\s*[-–—]\s*([a-z]{3})[a-z]* (\d{1,2})\W*$"#, l),
              let mo = months.firstIndex(of: m[0]), months.contains(m[2]), let d = Int(m[1]) else { return nil }
        return Day(weekday: 2, month: mo + 1, day: d)
    }

    /// The chosen date in the filter above the list, "12/3". A range or no choice gives nothing.
    static func filterDay(_ lower: [String], now: Date, calendar: Calendar) -> Date? {
        lower.lazy.compactMap { l -> Date? in
            guard let m = OfferParser.capture(#"^\D{0,4}(\d{1,2})/(\d{1,2})\D{0,3}$"#, l), let mo = Int(m[0]), let d = Int(m[1]) else { return nil }
            return date(Day(weekday: nil, month: mo, day: d), now: now, calendar: calendar)
        }.first
    }

    /// The latest such day that is not in the future. The weekday must fit, which catches misread digits.
    static func date(_ d: Day, now: Date, calendar: Calendar) -> Date? {
        let year = calendar.component(.year, from: now)
        for y in [year, year - 1] {
            guard let x = calendar.date(from: DateComponents(year: y, month: d.month, day: d.day)),
                  calendar.component(.day, from: x) == d.day, x <= now else { continue }
            if let w = d.weekday, calendar.component(.weekday, from: x) != w { return nil }
            return x
        }
        return nil
    }

    /// "18:00 - 21:00" or "3:15 PM - 6:45 PM": start (minutes since midnight) and length.
    static func times(_ l: String) -> (Int, Double)? {
        guard let length = BlockReader.windowMinutes(l),
              let m = OfferParser.capture(#"^\W*(\d{1,2}):(\d{2})\s*(am|pm)?\s*(?:-|–|—|to)\s*\d{1,2}:\d{2}\s*(am|pm)?\W*$"#, l),
              let h = Int(m[0]), let min = Int(m[1]), h < 24, min < 60 else { return nil }
        let half = m[2].isEmpty ? m[3] : m[2]
        let start = (half.isEmpty ? h : h % 12 + (half == "pm" ? 12 : 0)) * 60 + min
        return (start, length)
    }
}

/// Which delivery app is in front, from words only that app uses. Nil when the page does not say.
public enum AppSense {
    private static func hasStation(_ l: String) -> Bool { l.range(of: #"\([a-z]{2,4}\d{1,2}\)"#, options: .regularExpression) != nil }

    /// A list or page of delivery blocks. The app chosen before does not count: only what the page itself shows.
    public static func isBlockPage(_ lines: [String]) -> Bool {
        let lower = lines.map { $0.lowercased() }
        return BlockReader.isDetails(lines) || lower.contains { BlockReader.windowMinutes($0) != nil || hasStation($0) }
            || lower.contains("refresh") && lower.contains { $0.contains("offer") }
    }

    /// The card of a single order, in whichever app. It must get its answer even when blocks are what was read last.
    public static func isOrderCard(_ lines: [String]) -> Bool {
        let lower = lines.map { $0.lowercased() }
        guard !isBlockPage(lines), !OfferParser.isPastTrip(lower), !EarningsReader.isEarningsPage(lower) else { return false }
        return OfferParser.isTapCard(lower) || OfferParser.isUnreadOffer(lines)
    }

    public static func platform(_ lower: [String]) -> Platform? {
        // An app's name alone says nothing about Flex: it also stands under the icon on the Home Screen and on notifications.
        // Labels, not sentences: a message or web page that merely mentions an app must not switch to it.
        func has(_ words: [String]) -> Bool { lower.contains { l in words.contains { l.contains($0) && l.count <= $0.count + 4 } } }
        // A scrolled list has lost its heading: only stations with their codes and time windows are left.
        let windows = lower.filter { BlockReader.windowMinutes($0) != nil }.count
        let stations = lower.filter { $0.range(of: #"\([a-z]{2,4}\d{1,2}\)"#, options: .regularExpression) != nil }.count
        if windows >= 1 && (stations >= 1 || lower.contains("offers") && lower.contains("refresh")) { return .amazonFlex }
        if EarningsReader.isFlexPage(lower) || has(["instant offer map", "station location", "scheduled to deliver"])
            || has(["stations ("]) && lower.contains(where: { $0.range(of: #"\d+ of \d+ offers?"#, options: .regularExpression) != nil }) { return .amazonFlex }
        if EarningsReader.isActivityList(lower) || has(["uber eats", "uber pro"]) || OfferParser.isUberCard(lower)
            || lower.contains(where: { $0.contains("expected tip") || $0.contains("opportunities available") }) { return .uberEats }
        if lower.contains(where: OfferParser.isGuaranteedLine) || has(["doordash pay", "end dash"]) { return .doorDash }
        if has(["batch earnings", "available batches"]) || lower.contains(where: { $0.contains("batch earnings") && !OfferParser.money(in: $0).isEmpty }) { return .instacart }
        if has(["grubhub"]) || lower.contains("accept offer") && lower.contains("reject offer") { return .grubhub }
        return nil
    }
}
