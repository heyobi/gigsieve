import Foundation

/// Synthetic offer cards we design ourselves: neutral colours, invented stores, no platform look or logo.
/// They drive the demo mode, the store screenshots and the OCR golden tests.
public struct SampleCard: Sendable, Identifiable {
    public struct Line: Sendable {
        public var text: String
        public var size: Double
        public var bold: Bool
        public init(_ text: String, size: Double = 40, bold: Bool = false) { self.text = text; self.size = size; self.bold = bold }
    }
    public struct Expected: Sendable {
        public var pay: Double
        public var includesTip: Bool
        public var minutes: Double?
        public var miles: Double?
        public var deliverByMinutes: Double?
        public var stops: Int
        public var store: String
    }

    public var id: String
    public var platform: Platform
    public var lines: [Line]
    public var expected: Expected

    /// The clock the deadline-style cards are written against (Tue 22 Dec 2026, 18:00 local).
    public static var referenceNow: Date {
        var c = DateComponents(); c.year = 2026; c.month = 12; c.day = 22; c.hour = 18; c.minute = 0
        return Calendar.current.date(from: c)!
    }

    /// Three blocks, only the last worth taking (PanelTests).
    public static let flexList = SampleCard(id: "flex-list", platform: .amazonFlex, lines: [
        .init("Instant offer map", size: 40), .init("3 of 3 offers", size: 34),
        .init("Northtown (NXT1) - Parcels", size: 40, bold: true), .init("14:00 - 17:00", size: 36), .init("$51.00", size: 40, bold: true),
        .init("Hillview (ABC2) - Parcels", size: 40, bold: true), .init("15:00 - 18:00", size: 36), .init("$55.50", size: 40, bold: true),
        .init("Harborside (HXT2) - Parcels", size: 40, bold: true), .init("16:30 - 20:00", size: 36), .init("$108.00", size: 40, bold: true),
    ], expected: .init(pay: 108, includesTip: false, minutes: 210, miles: nil, deliverByMinutes: nil, stops: 1, store: "Harborside (HXT2) - Parcels"))

    public static let all: [SampleCard] = [
        SampleCard(id: "good", platform: .uberEats, lines: [
            .init("Delivery", size: 34), .init("$11.75", size: 96, bold: true), .init("Includes expected tip", size: 32),
            .init("22 min (6.1 mi) total", size: 40), .init("Sunny Noodle Bar", size: 40, bold: true), .init("Accept", size: 44, bold: true),
        ], expected: .init(pay: 11.75, includesTip: true, minutes: 22, miles: 6.1, deliverByMinutes: nil, stops: 1, store: "Sunny Noodle Bar")),

        SampleCard(id: "low", platform: .uberEats, lines: [
            .init("Delivery", size: 34), .init("$3.50", size: 96, bold: true), .init("Includes expected tip", size: 32),
            .init("21 min (7.8 mi) total", size: 40), .init("Corner Taco Stand", size: 40, bold: true), .init("Accept", size: 44, bold: true),
        ], expected: .init(pay: 3.50, includesTip: true, minutes: 21, miles: 7.8, deliverByMinutes: nil, stops: 1, store: "Corner Taco Stand")),

        SampleCard(id: "stacked", platform: .uberEats, lines: [
            .init("2 orders", size: 34), .init("$14.20", size: 96, bold: true), .init("Includes expected tip", size: 32),
            .init("38 min (9.4 mi) total", size: 40), .init("Maple Bakery", size: 40, bold: true), .init("Accept", size: 44, bold: true),
        ], expected: .init(pay: 14.20, includesTip: true, minutes: 38, miles: 9.4, deliverByMinutes: nil, stops: 2, store: "Maple Bakery")),

        SampleCard(id: "deadline", platform: .doorDash, lines: [
            .init("$8.25", size: 96, bold: true), .init("Guaranteed (incl. tips)", size: 32), .init("4.2 mi", size: 40),
            .init("Deliver by 6:38 PM", size: 40), .init("Golden Wok", size: 40, bold: true), .init("Accept", size: 44, bold: true),
            .init("Decline", size: 36),
        ], expected: .init(pay: 8.25, includesTip: true, minutes: nil, miles: 4.2, deliverByMinutes: 38, stops: 1, store: "Golden Wok")),

        SampleCard(id: "boost", platform: .uberEats, lines: [
            .init("Delivery", size: 34), .init("$11.40", size: 96, bold: true), .init("+$2.00 Boost", size: 32),
            .init("Includes expected tip", size: 32), .init("1 hr 5 min (16.2 mi) total", size: 40),
            .init("Harbor Grill", size: 40, bold: true), .init("Accept", size: 44, bold: true),
        ], expected: .init(pay: 11.40, includesTip: true, minutes: 65, miles: 16.2, deliverByMinutes: nil, stops: 1, store: "Harbor Grill")),

        SampleCard(id: "metric", platform: .other, lines: [
            .init("New request", size: 34), .init("$7.10", size: 96, bold: true), .init("Includes expected tip", size: 32),
            .init("19 min (5.0 km) total", size: 40), .init("Plum Garden Cafe", size: 40, bold: true), .init("Accept", size: 44, bold: true),
        ], expected: .init(pay: 7.10, includesTip: true, minutes: 19, miles: 5.0 * 0.621371, deliverByMinutes: nil, stops: 1, store: "Plum Garden Cafe")),
    ]
}
