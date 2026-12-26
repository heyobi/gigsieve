import Foundation

/// One scheduled block in a list of blocks (Amazon Flex): fixed pay for a time window, no single order behind it.
public struct Block: Equatable, Sendable {
    /// The lower end when the list shows a range that includes possible tips.
    public var pay: Double
    public var minutes: Double
    /// "3:15 PM - 6:45 PM" as read, if shown.
    public var window: String?
    public var place: String?
    public var miles: Double?

    public init(pay: Double, minutes: Double, window: String? = nil, place: String? = nil, miles: Double? = nil) {
        self.pay = pay; self.minutes = minutes; self.window = window; self.place = place; self.miles = miles
    }

    var key: String { "\(Int((pay * 100).rounded()))|\(Int(minutes))|\(window ?? "")|\(place ?? "")" }

    /// Lines that read back as this same block: what the watcher hands to the app.
    public var lines: [String] {
        [place, window, String(format: "%.0f min", minutes), miles.map { String(format: "%.1f mi", $0) },
         String(format: "$%.2f", pay)].compactMap { $0 }
    }

    public func offer(at now: Date) -> Offer {
        Offer(platform: .amazonFlex, pay: pay, minutes: minutes, miles: miles, store: place, seenAt: now)
    }
}

/// Reads every block of a list. Rows are split at the pay amounts: whatever time stands between two amounts belongs
/// to one of them, so a time is never borrowed from the next row.
public enum BlockReader {
    public static func blocks(_ raw: [String]) -> [Block] {
        let lines = raw.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard isOwn(lines) || !isScheduled(lines), !EarningsReader.isFlexPage(lines.map { $0.lowercased() }) else { return [] }
        let pays = lines.indices.filter { isPay(lines[$0]) }
        let times = lines.indices.filter { duration(lines[$0]) != nil }
        guard let firstPay = pays.first, let firstTime = times.first else { return [] }
        // Either every row starts with its pay, or every row ends with it.
        let payFirst = firstPay < firstTime
        let hasWindows = lines.contains { windowMinutes($0) != nil }
        return pays.indices.compactMap { k in
            let i = pays[k]
            let row: Range<Int> = payFirst ? i..<(k + 1 < pays.count ? pays[k + 1] : lines.count)
                : (k == 0 ? 0 : pays[k - 1] + 1)..<(i + 1)
            let part = Array(lines[row])
            let found = part.compactMap(duration)
            // The window is exact. A written duration may stand below the pay and so belong to the row above:
            // it only counts in lists that show no windows at all.
            guard let pay = OfferParser.money(in: lines[i]).first, pay >= 10, pay < 1000,
                  let minutes = part.lazy.compactMap(windowMinutes).first ?? (hasWindows ? nil : found.first), (30...720).contains(minutes) else { return nil }
            return Block(pay: pay, minutes: minutes, window: part.lazy.compactMap(windowText).first, place: place(part),
                         miles: OfferParser.miles(part.map { $0.lowercased() }))
        }
    }

    /// The answer for each block, in the order of the screen.
    public static func verdicts(_ blocks: [Block], profile: DriverProfile) -> [Verdict.Kind] {
        blocks.map { ValueModel().decide($0.offer(at: Date()), profile: profile, context: nil).kind }
    }

    /// One line about a list: the best block and the driver's goal.
    public static func summary(_ blocks: [Block], profile p: DriverProfile) -> String? {
        func rate(_ b: Block) -> Double { ValueModel.blockPerHour(pay: b.pay, minutes: b.minutes, profile: p) }
        guard let best = blocks.max(by: { rate($0) < rate($1) }) else { return nil }
        // Rounded down, so a block just under the goal never looks as if it had reached it.
        return String(format: "Best: $%.2f, about $%.0f an hour. Your goal is $%.0f.", best.pay, rate(best).rounded(.down), ValueModel.blockBar(p))
    }

    /// Cheap first look: is this the list or the page of a block, and not the map or a message?
    public static func looksLikeOffers(_ raw: [String]) -> Bool {
        raw.contains { s in
            let l = s.lowercased()
            return isPay(s) || windowMinutes(s) != nil || l == "refresh" || l.contains("offer")
        }
    }

    /// "$84.00" or a tip range "$60 - $85".
    static func isPay(_ s: String) -> Bool {
        let n = OfferParser.money(in: s).count
        // The details page writes "$84.00 + tips" on one line.
        let bare = s.replacingOccurrences(of: #"\s*\+\s*tips?$"#, with: "", options: [.regularExpression, .caseInsensitive])
        return n >= 1 && n <= 2 && OfferParser.isMostlyMoney(bare) && !s.hasPrefix("+")
    }

    /// The page of one block the driver tapped. It deserves an answer whatever the answer is.
    public static func isDetails(_ raw: [String]) -> Bool {
        let l = raw.map { $0.lowercased() }
        return l.contains("schedule") && l.contains("decline") || l.contains { $0.contains("offer details") } || isOwn(raw)
    }

    /// The page of one block the driver already has. Opened on purpose, so it is judged too, but never as a new offer.
    public static func isOwn(_ raw: [String]) -> Bool {
        raw.contains { let l = $0.lowercased(); return l == "forfeit block" || l == "schedule details" }
    }

    /// The driver's own schedule: nothing left to decide.
    static func isScheduled(_ raw: [String]) -> Bool {
        raw.contains { let l = $0.lowercased(); return l.contains("forfeit") || l.contains("schedule details") || l.contains("scheduled to deliver") || l == "your schedule" || l.contains("upcoming offers") }
    }

    /// Just the times: the details page adds the length to the same line.
    static func windowText(_ s: String) -> String? {
        guard windowMinutes(s) != nil else { return nil }
        let r = s.range(of: #"\d{1,2}:\d{2}\s*(am|pm)?\s*(-|–|—|to)\s*\d{1,2}:\d{2}(\s*(am|pm))?"#, options: [.regularExpression, .caseInsensitive])
        return r.map { String(s[$0]) }
    }

    /// When a block starts. Nil unless the page shows its date: a block of tomorrow must not count as missed.
    public static func start(_ b: Block, in raw: [String], now: Date, calendar: Calendar = .current) -> Date? {
        guard let w = b.window, let row = raw.firstIndex(where: { windowText($0) == w }),
              let day = raw[...row].reversed().lazy.compactMap({ date($0, now: now, calendar: calendar) }).first,
              let m = OfferParser.capture(#"(\d{1,2}):(\d{2})\s*(am|pm)?\s*(?:-|–|—|to)\s*(\d{1,2}):(\d{2})\s*(am|pm)?"#, w),
              let h = Int(m[0]), let min = Int(m[1]), let h2 = Int(m[3]), let min2 = Int(m[4]) else { return nil }
        func clock(_ h: Int, _ half: String) -> Int { half == "pm" ? h % 12 + 12 : half == "am" ? h % 12 : h }
        var at = clock(h, m[2].isEmpty ? m[5] : m[2]) * 60 + min
        // "11:00 - 2:30 PM": the start was in the morning.
        if m[2].isEmpty, m[5] == "pm", at > clock(h2, "pm") * 60 + min2 { at -= 720 }
        return calendar.date(byAdding: .minute, value: at, to: calendar.startOfDay(for: day))
    }

    /// "Friday, 1/8": the year is the one that puts it nearest to today.
    private static func date(_ s: String, now: Date, calendar: Calendar) -> Date? {
        let l = s.lowercased().trimmingCharacters(in: .whitespaces)
        if l == "today" || l.hasPrefix("today,") { return now }
        guard s.count <= 24, let m = OfferParser.capture(#"^[a-z]+,? (\d{1,2})/(\d{1,2})$"#, l), let month = Int(m[0]), let day = Int(m[1]),
              (1...12).contains(month), (1...31).contains(day) else { return nil }
        let year = calendar.component(.year, from: now)
        return (year - 1...year + 1).compactMap { calendar.date(from: DateComponents(year: $0, month: month, day: day, hour: 12)) }
            .min { abs($0.timeIntervalSince(now)) < abs($1.timeIntervalSince(now)) }
    }

    /// The station's address on the page of a block.
    public static func address(_ raw: [String]) -> String? {
        raw.first { $0.range(of: #"^\d{1,6} .*[A-Za-z].*,.*[A-Za-z]"#, options: .regularExpression) != nil && windowMinutes($0) == nil }
    }

    /// "NXT1" of "Northtown CA (NXT1) - Same-Day".
    public static func stationCode(_ place: String?) -> String? {
        place.flatMap { p in p.range(of: #"\([A-Z]{2,4}\d{1,2}\)"#, options: .regularExpression).map { String(p[$0].dropFirst().dropLast()) } }
    }

    static func duration(_ s: String) -> Double? { windowMinutes(s) ?? OfferParser.minutes(in: s.lowercased()) }

    static func windowMinutes(_ s: String) -> Double? {
        guard let m = OfferParser.capture(#"(\d{1,2}):(\d{2})\s*(am|pm)?\s*(?:-|–|—|to)\s*(\d{1,2}):(\d{2})\s*(am|pm)?"#, s),
              let h1 = Int(m[0]), let m1 = Int(m[1]), let h2 = Int(m[3]), let m2 = Int(m[4]) else { return nil }
        func clock(_ h: Int, _ half: String) -> Int { half == "pm" ? h % 12 + 12 : half == "am" ? h % 12 : h }
        let start = clock(h1, m[2].isEmpty ? m[5] : m[2]) * 60 + m1
        var end = clock(h2, m[5]) * 60 + m2
        if end <= start { end += 1440 }
        // "11:00 - 2:30 PM": the start was in the morning.
        let d = end - start
        return Double(m[2].isEmpty && !m[5].isEmpty && d > 720 ? d - 720 : d)
    }

    static func place(_ part: [String]) -> String? {
        let labels = ["reserved", "offer", "schedule", "today", "tomorrow", "filter", "refresh", "surge", "new offer", "accept", "decline"]
        func named(_ s: String) -> Bool {
            let l = s.lowercased()
            return s.count >= 4 && !l.contains("tips") && s.count <= 60 && s.contains(where: \.isLetter) && duration(s) == nil
                && OfferParser.money(in: s).isEmpty && OfferParser.miles([l]) == nil && !labels.contains { l.hasPrefix($0) }
        }
        // Stations carry a code like "(ABC1)"; on the details page the address and the date stand between it and the time.
        let coded = { (s: String) in s.range(of: #"\([A-Z]{2,4}\d{1,2}\)"#, options: .regularExpression) != nil }
        // The name stands right above the time; the page's own texts are further up.
        let time = part.firstIndex { duration($0) != nil && (windowMinutes($0) != nil || !part.contains { windowMinutes($0) != nil }) } ?? part.count
        return part[..<time].last(where: coded) ?? part.first(where: coded) ?? part[..<time].last(where: named) ?? part[time...].first(where: named)
    }
}

/// Which blocks deserve a sound while the driver keeps refreshing: only good ones, and each only once.
public struct BlockWatcher: Sendable {
    private var announced: [String: Date] = [:]
    public init() {}

    private var open: (key: String, at: Date)?

    /// A block the driver opened gets its answer at once, also when the list already announced it.
    /// The same page read again within a minute stays quiet.
    public mutating func opened(_ b: Block, at now: Date) -> Bool {
        defer { open = (b.key, now) }
        guard let o = open, o.key == b.key else { return true }
        return now.timeIntervalSince(o.at) > 60
    }

    /// The page of the block was left: opening it again asks again.
    public mutating func closed() { open = nil }

    public mutating func best(_ blocks: [Block], profile p: DriverProfile, at now: Date) -> Block? {
        // Back on the list: opening the block again asks again.
        open = nil
        announced = announced.filter { now.timeIntervalSince($0.value) < 600 }
        let fresh = blocks.filter { ValueModel.blockPerHour(pay: $0.pay, minutes: $0.minutes, profile: p) >= ValueModel.blockBar(p) && announced[$0.key] == nil }
        // All of them count as told: the driver is looking at the list and hears about the best one.
        fresh.forEach { announced[$0.key] = now }
        return fresh.max {
            ValueModel.blockPerHour(pay: $0.pay, minutes: $0.minutes, profile: p)
                < ValueModel.blockPerHour(pay: $1.pay, minutes: $1.minutes, profile: p)
        }
    }
}
