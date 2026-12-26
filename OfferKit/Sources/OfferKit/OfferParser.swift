import Foundation

/// Turns OCR'd lines (top to bottom) into an `Offer`.
/// It looks for tokens and labels instead of fixed screen positions, so a moved or restyled card still parses.
/// The phone needs no network for this; an optional cloud fallback for odd screens lives behind `CloudGate`.
public struct OfferParser: Sendable {
    public init() {}

    public struct Result: Equatable, Sendable {
        public var offer: Offer
        /// 0...1, how sure the parser is that this screen is an offer card.
        public var confidence: Double
        /// The card's own Accept/Match button was read, or it is the kind of card that is tapped as a whole. Without it, dollars and minutes may be the day's earnings plus navigation.
        public var hasButton: Bool
    }

    private static let buttons: Set<String> = ["accept", "match", "decline", "reject", "tap to accept", "swipe to accept",
                                               "accept order", "accept offer", "accept trip", "accept all"]
    private static let promoWords = ["boost", "promo", "surge", "peak", "bonus", "extra", "quest", "challenge"]
    private static let totalWords = ["incl", "includes", "including", "guaranteed", "total", "est", "estimated"]
    private static let noiseWords: Set<String> = [
        "accept", "match", "decline", "reject", "delivery", "deliveries", "exclusive", "request", "new request",
        "offer", "new offer", "add a delivery", "batched delivery", "order", "orders", "pickup", "pick up", "drop off", "dropoff", "tap to accept",
        "swipe to accept", "includes expected tip", "incl. expected tip", "total", "shop & deliver", "shop and deliver",
        "deliver by", "guaranteed", "details", "see details", "close", "back", "customer dropoff", "customer drop-off",
        "retail pickup", "new offer", "food delivery", "accept offer", "reject offer", "and", "cash on delivery", "doordash pay",
        "heavy pay", "store pickup", "verified", "boost included", "earnings estimate", "estimate is based on:",
    ]

    /// - Parameters:
    ///   - lines: recognised text lines, top to bottom.
    ///   - platform: which app is in front (from the driver's active-apps setting or a learned layout hint).
    ///   - now: the time used to resolve a "deliver by 7:42 PM" deadline.
    public func parse(lines rawLines: [String], platform: Platform, now: Date = Date(),
                      calendar: Calendar = .current) -> Result? {
        let lines = Self.joinColumns(rawLines.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })
        guard !lines.isEmpty else { return nil }
        let lower = lines.map { $0.lowercased() }

        guard !Self.isPastTrip(lower), !EarningsReader.isEarningsPage(lower) else { return nil }

        // Pay: score every dollar amount and keep the best.
        let anchor = lower.lastIndex { Self.minutes(in: $0) != nil || Self.miles([$0]) != nil || $0.contains("deliver by") } ?? lines.count
        var best: (score: Int, value: Double, index: Int)?
        let extra = Self.extraPayLine(lines, lower)
        for (i, line) in lines.enumerated() {
            let l = lower[i]
            for v in Self.withTip(l) ?? Self.money(in: line) {
                var s = i == extra ? 9 : 0
                if Self.isMostlyMoney(line) { s += 3 }
                if Self.totalWords.contains(where: { l.contains($0) }) { s += 2 }
                if Self.promoWords.contains(where: { l.contains($0) }) || l.hasPrefix("+") { s -= 3 }
                if l.contains("/hr") || l.contains("per hour") || l.contains("/mi") || l.contains("per mile") { s -= 4 }
                // On a tie the amount closest above the time/distance line wins: the day's total sits higher up.
                if best == nil || s > best!.score || (s == best!.score && i > best!.index && i < anchor) {
                    best = (s, v, i)
                }
            }
        }
        guard let pay = best, pay.value > 0, pay.value < 1000 else { return nil }

        let includesTip = lower.contains { ($0.contains("incl") || $0.contains("includ")) && $0.contains("tip") }
            || lower.contains { $0.contains("guaranteed") && $0.contains("tip") }
            || lower.contains { $0.range(of: #"\+ \$[\d.]+ tip"#, options: .regularExpression) != nil }

        let minutes = Self.firstPreferringTotal(lower) { Self.minutes(in: $0) }
        let miles = Self.miles(lower)
        let stops = lower.compactMap { Self.stops(in: $0) }.max() ?? 1
        let deliverBy = lower.compactMap { Self.deliverBy(in: $0, now: now, calendar: calendar) }.first

        // Store: first plain-text line after the pay line that is not a label.
        func isStoreLike(_ i: Int) -> Bool {
            var l = lower[i]
            for p in ["pickup:", "pick up:", "from "] where l.hasPrefix(p) { l = String(l.dropFirst(p.count)) }
            l = l.trimmingCharacters(in: .whitespaces)
            // Only a line with a branch in brackets may hold digits, "7-Eleven (1090 N Oak St)", or a name that starts like it.
            let name = Self.withoutBranch(l)
            let digits = name == l && l.range(of: #"^\W*\d{1,2}-[a-z]{3}[^0-9$]*$"#, options: .regularExpression) == nil ? "[0-9$]" : "[$]|^[0-9]+$"
            l = name
            return !Self.noiseWords.contains(l) && Self.minutes(in: l) == nil && Self.miles([l]) == nil
                && l.range(of: digits, options: .regularExpression) == nil
                && l.count >= 3 && l.count <= 40
                && !Self.totalWords.contains(where: { l.hasPrefix($0) })
                && !l.contains("tip") && !l.contains("incl") && !l.contains("uaranteed") && !l.contains("pickup")
                && !l.contains("verify id") && l.range(of: #"^\W*\d+ items?$"#, options: .regularExpression) == nil
        }
        let order = Array(lines.indices.dropFirst(pay.index + 1)) + Array(lines.indices.prefix(pay.index))
        // Two layouts name the store in a fixed place: above "Customer dropoff", or above its street address.
        let above = lower.indices.dropFirst().first { lower[$0].hasPrefix("customer drop") }
            ?? (order.prefix(lines.count - pay.index - 1).contains(where: isStoreLike) ? nil
                : lower.indices.dropFirst().first { lower[$0].range(of: #"^\d{2,6} [a-z]"#, options: .regularExpression) != nil && Self.miles([lower[$0]]) == nil && isStoreLike($0 - 1) })
        // A store pickup names no store, only where it is.
        let store: String? = lower.contains("store pickup") ? nil : (above.map { $0 - 1 }.flatMap { isStoreLike($0) ? $0 : nil } ?? order.first(where: isStoreLike)).map { i in
            var s = lines[i]
            for p in ["Pickup:", "Pick up:", "From "] where s.hasPrefix(p) { s = String(s.dropFirst(p.count)) }
            return Self.withoutBranch(s).trimmingCharacters(in: .whitespaces)
        }

        var confidence = 0.4
        if minutes != nil || deliverBy != nil { confidence += 0.2 }
        if miles != nil { confidence += 0.2 }
        let hasButton = lower.contains(where: Self.isButton) || Self.isTapCard(lower)
        if hasButton { confidence += 0.2 }
        guard miles != nil || minutes != nil || deliverBy != nil else { return nil }

        var offer = Offer(platform: platform, pay: pay.value, includesTip: includesTip, minutes: minutes,
                          miles: miles, stops: stops, store: store, deliverByMinutes: deliverBy, seenAt: now)
        if pay.index == extra || lower.contains(where: { $0.contains("add a delivery") && $0.count <= 20 }) { offer.isExtra = true }
        if lower.contains(where: { Self.isShopLine($0) || $0.contains("batch earnings") }) {
            offer.isShop = true
            offer.items = lower.lazy.compactMap { Self.capture(#"(\d+) items?(?![a-z])"#, $0).flatMap { Int($0[0]) } }.first
        }
        return Result(offer: offer, confidence: min(1, confidence), hasButton: hasButton)
    }

    /// A finished trip in the driver app's history also shows pay, time and miles, but it is not an offer.
    public static func isPastTrip(_ lower: [String]) -> Bool {
        let phrases = ["trip details", "trip earnings", "point earned", "points earned", "you were expected to earn"]
        if lower.contains(where: { l in phrases.contains(where: { l.contains($0) }) }) { return true }
        // A full calendar date ("Dec 3, 2026"): offers only ever show a time.
        if lower.contains(where: { capture(#"\b([a-z]{3,9}\.? \d{1,2}, 20\d\d)\b"#, $0) != nil }) { return true }
        return lower.contains("duration") && lower.contains("distance")
    }

    /// Gigsieve's own pages show pay and minutes too.
    public static func isOwnScreen(_ lower: [String]) -> Bool {
        let marks = ["gigsieve", "close the eye", "open the eye", "after car costs", "an hour, before gas", "learned from you"]
        return lower.contains { l in marks.contains { l.contains($0) } }
    }

    /// Lines of our own panel. Opened, it covers the top of the driver app and shows pay and minutes too.
    static func isPanelText(_ text: String, fromTop: Double) -> Bool {
        guard fromTop < 0.30 else { return false }
        let l = text.lowercased()
        // The panel's own app button would keep switching back to the app it names.
        if Platform.allCases.contains(where: { $0 != .other && l.contains($0.displayName.lowercased()) && l.count <= $0.displayName.count + 4 }) { return true }
        let marks = ["you keep $", "your goal is", "takes you about", "to you, waiting", "prop 22", " a mile", " an hour",
                     "minutes to get there", "minutes away", "already yours", "miles, over", "pay under $", "eye closed", "not watching", "past trip $", "read so far", "not read yet", "whole week read", "counted on its own", " took about "]
        return marks.contains { l.contains($0) } || l.contains("hour") && l.hasSuffix(" block")
            || capture(#"^(\$\d+/h)$"#, l) != nil
    }

    /// Parts of an offer card: worth another look when no whole offer could be made of them.
    public static func hintsAtCard(_ lines: [String]) -> Bool {
        let lower = lines.map { $0.lowercased() }
        guard !isPastTrip(lower) else { return false }
        if lower.contains(where: { isButton($0) || $0 == "exclusive" || $0.contains("expected tip") || $0.contains("add a delivery") || isUberGuarantee($0) || isGuaranteedLine($0) }) { return true }
        return lines.contains { isMostlyMoney($0) && !money(in: $0).isEmpty } && lower.contains { minutes(in: $0) != nil || miles([$0]) != nil }
    }

    /// An accept button and money on one page, for when no offer could be made of it.
    public static func isUnreadOffer(_ lines: [String]) -> Bool {
        lines.contains { isButton($0.lowercased()) } && lines.contains { !money(in: $0).isEmpty }
    }

    /// Some Uber cards have no button: the driver taps the card. These two lines together appear nowhere else.
    static func isTapCard(_ lower: [String]) -> Bool {
        lower.contains { $0.contains("expected tip") || $0.contains("includes expected") }
            && lower.contains { $0.contains("total") && minutes(in: $0) != nil && miles([$0]) != nil || isTimeThenDistance($0) }
            // Here the button may be out of sight or hard to read; no other page has these together.
            || lower.contains(where: isUberGuarantee) && lower.contains(where: isTimeThenDistance)
            || lower.contains { isGuaranteedLine($0) || $0 == "doordash pay" } && lower.contains { miles([$0]) != nil }
                && lower.contains { $0.contains("deliver by") || minutes(in: $0) != nil }
    }

    /// "Guaranteed (incl. tips)"
    static func isGuaranteedLine(_ l: String) -> Bool { l.range(of: #"uaranteed\s*\W?incl\S*\s+t[il1]ps"#, options: .regularExpression) != nil }

    /// "+$13.00" standing where the pay stands, right above the time and distance. A bonus has the pay itself above it.
    static func extraPayLine(_ lines: [String], _ lower: [String]) -> Int? {
        lines.indices.last { i in
            guard lines[i].hasPrefix("+"), isMostlyMoney(lines[i]), money(in: lines[i]).count == 1 else { return false }
            if i > 0, isMostlyMoney(lines[i - 1]), !money(in: lines[i - 1]).isEmpty, !lines[i - 1].hasPrefix("+") { return false }
            let next = lines.indices.filter { $0 > i && $0 <= i + 3 }
            guard let t = next.first(where: { minutes(in: lower[$0]) != nil || miles([lower[$0]]) != nil }) else { return false }
            return !next.contains { $0 < t && !money(in: lines[$0]).isEmpty }
        }
    }

    /// Uber writes "Guaranteed (incl. tip)", with one tip. DoorDash has "tips".
    static func isUberGuarantee(_ l: String) -> Bool { l.range(of: #"uaranteed\s*\W?incl\S*\s+t[il1]p(?!s)"#, options: .regularExpression) != nil }

    /// "20 min • 4.1 mi" and "41 min (6.2 mi) total": how Uber cards show the trip, on one line and time first.
    static func isTimeThenDistance(_ l: String) -> Bool {
        l.range(of: #"\d\s*(min|mins|hr|hrs)\b.*\d\s*(mi|ml|km)\b"#, options: .regularExpression) != nil
    }

    /// An Uber offer, told by its own layout. "Tip" may be read as "tips", and some cards show no line about the tip at all.
    static func isUberCard(_ lower: [String]) -> Bool {
        if lower.contains(where: isUberGuarantee) { return true }
        guard lower.contains(where: isTimeThenDistance) else { return false }
        return lower.contains(where: isGuaranteedLine) || lower.contains(where: isInterested)
            || lower.contains("exclusive") && lower.contains(where: isButton) && lower.contains { !money(in: $0).isEmpty }
    }

    /// "$8.40 batch earnings + $4 tip" is worth both together.
    static func withTip(_ l: String) -> [Double]? {
        guard l.range(of: #"\+\s*\$\s?[\d.]+\s*t[il1]p"#, options: .regularExpression) != nil else { return nil }
        let m = money(in: l)
        return m.count == 2 ? [((m[0] + m[1]) * 100).rounded() / 100] : nil
    }

    /// "Applebee's (Main St)" and "7-Eleven (1090 N Oak St)": the branch in brackets is not part of the name.
    static func withoutBranch(_ s: String) -> String {
        s.replacingOccurrences(of: #"\s*\([^)]*\)?\s*$"#, with: "", options: .regularExpression)
            // The map pin beside the name is read as a letter, the ® after it as a quote mark.
            .replacingOccurrences(of: #"^[Q9O0©®•°] +(?=\S{2})"#, with: "", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: #"['’®°]+$"#, with: "", options: .regularExpression)
    }

    static func isButton(_ l: String) -> Bool {
        // Some buttons count down: "Accept 23", "Accept in 3:59".
        let s = l.replacingOccurrences(of: #"\s+(in\s+)?\d{1,3}(:\d{2})?\W*$"#, with: "", options: .regularExpression)
        return l.hasPrefix("accept in ") || isInterested(l) || buttons.contains(s.trimmingCharacters(in: CharacterSet.alphanumerics.inverted))
    }

    /// "I'm interested": what some Uber cards say instead of "Accept". The I is often read as an l or a 1.
    static func isInterested(_ l: String) -> Bool { l.range(of: #"^\W*[il1|]?\W?\s?m interested\W*$"#, options: .regularExpression) != nil }

    /// "Shop & deliver", "Shop and pay", "1 full-service order"
    static func isShopLine(_ l: String) -> Bool {
        l.range(of: #"\bshop\s*(&|and|\+)\s*(deliver|pay)|\bfull[- ]service order"#, options: .regularExpression) != nil
    }

    // MARK: token helpers

    /// "2.1  34  $8.94" with "miles  minutes  per mile" below: puts each number and its label on one line.
    static func joinColumns(_ lines: [String]) -> [String] {
        let labels: Set<String> = ["mi", "miles", "min", "mins", "minutes", "per mile"]
        guard let first = lines.firstIndex(where: { labels.contains($0.lowercased()) }) else { return lines }
        let count = lines[first...].prefix { labels.contains($0.lowercased()) }.count
        guard count >= 2, first >= count else { return lines }
        let values = lines[(first - count)..<first]
        guard values.allSatisfy({ $0.range(of: #"^\$?\s?\d+(\.\d+)?$"#, options: .regularExpression) != nil }) else { return lines }
        return Array(lines[..<(first - count)]) + zip(values, lines[first...]).map { "\($0) \($1)" } + Array(lines[(first + count)...])
    }

    static func money(in s: String) -> [Double] {
        let pattern = #"\$\s?(\d{1,3}(?:,\d{3})*(?:\.\d{1,2})?|\d+(?:\.\d{1,2})?)"#
        guard let re = try? NSRegularExpression(pattern: pattern) else { return [] }
        let ns = s as NSString
        return re.matches(in: s, range: NSRange(location: 0, length: ns.length)).compactMap {
            Double(ns.substring(with: $0.range(at: 1)).replacingOccurrences(of: ",", with: ""))
        }
    }

    static func isMostlyMoney(_ s: String) -> Bool {
        let stripped = s.replacingOccurrences(of: #"\$\s?[\d,]+(\.\d{1,2})?"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        return stripped.count <= 3
    }

    static func minutes(in l: String) -> Double? {
        if let m = capture(#"(\d+)\s*(?:h|hr|hrs|hour|hours)\b\s*(\d+)?\s*(?:m|min|mins|minutes)?"#, l) {
            return (Double(m[0]) ?? 0) * 60 + (Double(m[1]) ?? 0)
        }
        if let m = capture(#"(\d+)\s*(?:min|mins|minutes)\b"#, l) { return Double(m[0]) }
        return nil
    }

    static func miles(_ lower: [String]) -> Double? {
        func one(_ l: String) -> Double? {
            if let m = capture(#"(\d+(?:\.\d+)?)\s*(?:mi|miles|mile|ml)\b"#, l) { return Double(m[0]) }
            if let m = capture(#"(\d+(?:\.\d+)?)\s*(?:km|kilometers)\b"#, l), let km = Double(m[0]) { return km * 0.621371 }
            return nil
        }
        if let t = lower.first(where: { $0.contains("total") && one($0) != nil }) { return one(t) }
        let all = lower.compactMap(one)
        return all.isEmpty ? nil : all.reduce(0, +)
    }

    static func stops(in l: String) -> Int? {
        if let m = capture(#"\bdeliver(?:y|ies) \((\d)\)"#, l) { return Int(m[0]) }
        if l.contains("batched delivery") { return 2 }
        if let m = capture(#"(\d+)\s*(?:orders|deliveries|drop-offs|dropoffs)\b"#, l) { return Int(m[0]) }
        return nil
    }

    static func deliverBy(in l: String, now: Date, calendar: Calendar) -> Double? {
        guard l.contains("deliver by") || l.contains("arrive by"),
              let m = capture(#"(\d{1,2}):(\d{2})\s*(am|pm)?"#, l),
              var h = Int(m[0]), let min = Int(m[1]) else { return nil }
        if m[2] == "pm", h < 12 { h += 12 }
        if m[2] == "am", h == 12 { h = 0 }
        var c = calendar.dateComponents([.year, .month, .day], from: now)
        c.hour = h; c.minute = min
        guard var due = calendar.date(from: c) else { return nil }
        if due < now { due = due.addingTimeInterval(86400) }
        let mins = due.timeIntervalSince(now) / 60
        return mins > 0 && mins < 240 ? mins : nil
    }

    static func firstPreferringTotal<T>(_ lower: [String], _ f: (String) -> T?) -> T? {
        if let t = lower.first(where: { $0.contains("total") && f($0) != nil }) { return f(t) }
        return lower.lazy.compactMap(f).first
    }

    /// Returns the capture groups of the first match ("" for groups that did not take part).
    static func capture(_ pattern: String, _ s: String) -> [String]? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let m = re.firstMatch(in: s, range: NSRange(location: 0, length: (s as NSString).length))
        else { return nil }
        let ns = s as NSString
        return (1..<max(m.numberOfRanges, 2)).map { i in
            let r = m.range(at: i)
            return r.location == NSNotFound ? "" : ns.substring(with: r).lowercased()
        }
    }
}
