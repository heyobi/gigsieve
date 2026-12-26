import Foundation

/// Finds the areas a driver would rather avoid in the addresses on an offer card. No map and no network: only the words.
public enum Areas {
    public static let downtownLA = "Downtown Los Angeles"

    /// The first of `areas` that an address on the card lies in. Street names on the map above the pay do not count.
    public static func match(_ lines: [String], areas: [String]?) -> String? {
        guard let areas, !areas.isEmpty else { return nil }
        let start = lines.firstIndex { OfferParser.isMostlyMoney($0) && !OfferParser.money(in: $0).isEmpty } ?? -1
        let addresses = lines.indices.filter { $0 > start || lines[$0].contains(",") }.map { lines[$0].lowercased() }
        return areas.first { area in
            if area == downtownLA { return addresses.contains(where: isDowntownLA) }
            let words = plain(area)
            return words.count >= 3 && addresses.contains { (" " + plain($0) + " ").contains(" " + words + " ") }
        }
    }

    /// Where the order goes: the last address on the card. Nil when only the store is shown.
    public static func dropOff(_ lines: [String]) -> String? {
        guard let start = lines.firstIndex(where: { OfferParser.isMostlyMoney($0) && !OfferParser.money(in: $0).isEmpty }) else { return nil }
        return lines[(start + 1)...].last { l in
            // The store's own address stands in brackets behind its name.
            !l.contains("(") && !l.contains("$") && l.count <= 80
                && l.range(of: #"[A-Za-z0-9] & [A-Za-z0-9]|\b(St|Ave|Blvd|Dr|Rd|Pl|Way|Hwy|Ln|Ct)\b.*, *[A-Z]"#, options: .regularExpression) != nil
        }
    }

    private static func plain(_ s: String) -> String {
        s.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: " ")
    }

    // Between the 110 and Alameda, from Temple down to about Pico.
    private static let across = #"\b(temple|wilshire|olympic|pico|1st|2nd|3rd|4th|5th|6th|7th|8th|9th|11th|12th)\b"#
    private static let along = #"\b(figueroa|flower|hope|grand|olive|hill|broadway|spring|main|los angeles st|maple|wall|san pedro|san julian|francisco)\b"#

    static func isDowntownLA(_ l: String) -> Bool {
        if l.range(of: #"\b(dtla|downtown los angeles|9001[2-57]|90021|90071)\b"#, options: .regularExpression) != nil { return true }
        // The same street names exist in other towns: a town after the comma must be Los Angeles.
        let parts = l.replacingOccurrences(of: #"[()|•]"#, with: ",", options: .regularExpression).components(separatedBy: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
        let isStreet = { (s: String) in s.range(of: #"\d|&|\b(st|ave|blvd|dr|rd|pl|way|hwy|ca|usa|suite|ste|unit)\b"#, options: .regularExpression) != nil }
        for (i, p) in parts.enumerated() {
            guard isDowntownStreet(p) else { continue }
            if let town = parts[(i + 1)...].first(where: { !$0.isEmpty && !isStreet($0) }), town != "los angeles" { continue }
            return true
        }
        return false
    }

    private static func isDowntownStreet(_ p: String) -> Bool {
        func has(_ pattern: String, _ s: String) -> Bool { s.range(of: pattern, options: .regularExpression) != nil }
        let corner = p.components(separatedBy: "&")
        if corner.count == 2 {
            return has(across, corner[0]) && has(along, corner[1]) || has(along, corner[0]) && has(across, corner[1])
        }
        // "700 S Flower St", "630 W 6th St": low numbers only, both streets run on far beyond downtown.
        if let m = OfferParser.capture(#"^(\d{2,5}) s\.? (.+)$"#, p), let n = Int(m[0]) { return n >= 100 && n <= 1400 && has(along, m[1]) }
        if let m = OfferParser.capture(#"^(\d{2,5}) [we]\.? (.+)$"#, p), let n = Int(m[0]) { return n >= 100 && n <= 1100 && has(across, m[1]) }
        return false
    }
}
