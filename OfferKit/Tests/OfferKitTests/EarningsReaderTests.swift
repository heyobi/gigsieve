import XCTest
@testable import OfferKit
#if canImport(Vision) && canImport(CoreText)
import CoreGraphics
import CoreText
#endif

/// Pages laid out like the driver apps' earnings pages. Every amount, store, street and time is invented.
final class EarningsReaderTests: XCTestCase {
    var cal: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "America/Los_Angeles")!; return c }
    /// Thursday 10 December 2026, 8 pm.
    var now: Date { at(10, 20) }
    func at(_ d: Int, _ h: Int, _ m: Int = 0) -> Date { cal.date(from: DateComponents(year: 2026, month: 12, day: d, hour: h, minute: m))! }

    let top = ["Type", "Feature", "Dates", "Clear all", "Thu, Dec 10", "$61.50", "4:05 PM", "Prop 22 earnings guarantee",
               "$8.40", "3:12 PM", "Delivery · 11 min 30 sec · 2.15 mi", "$3.25 Tip", "OAK HILLS", "Harbor Grill (12 N Oak St)", "Pine Ave, Springfield, CA, USA",
               "$7.10", "2:44 PM", "Shop and pay · 31 min 6 sec · 4.02 mi", "MILLTOWN", "Corner Market (Elm)"]
    /// The same list scrolled on: the date is gone, the second order is still there, and yesterday begins.
    let next = ["$7.10", "2:44 PM", "Shop and pay • 31 min 6 sec • 4.02 mi", "Corner Market (Elm)", "Birch Rd, Springfield, CA, USA",
                "$19.80", "1:20 PM", "Shop and pay · 1 hr 12 min · 6.3 mi", "$5.00 Tip", "Plum Garden", "Cedar St, Springfield, CA, USA",
                "Wed, Dec 9", "$6.00", "9:15 PM", "Delivery · 14 min · 3.1 mi"]

    func trips(_ r: EarningsReader.Reading) -> [PastTrip] { r.items.compactMap { if case .trip(let t) = $0 { return t } else { return nil } } }

    func testActivityList() throws {
        var r = EarningsReader()
        let first = r.feed(top, at: now, calendar: cal)
        XCTAssertTrue(first.items.contains(.prop22(at: at(10, 16, 5), amount: 61.50)))
        let t = trips(first)
        XCTAssertEqual(t.count, 2)
        XCTAssertEqual(t[0].completedAt, at(10, 15, 12)); XCTAssertEqual(t[0].total, 8.40); XCTAssertEqual(t[0].tip, 3.25)
        XCTAssertEqual(t[0].minutes, 11.5, accuracy: 0.01); XCTAssertEqual(t[0].miles, 2.15); XCTAssertEqual(t[0].store, "Harbor Grill")
        XCTAssertEqual(t[1].isShop, true)
        XCTAssertNil(t[1].tip, "the card is cut off: a tip may still follow")

        let second = r.feed(next, at: now, calendar: cal)
        XCTAssertEqual(second.undated, 0)
        let u = trips(second)
        XCTAssertEqual(u.map(\.completedAt), [at(10, 14, 44), at(10, 13, 20), at(9, 21, 15)])
        XCTAssertEqual(u[0].tip, 0, "the whole card was on screen without a tip")
        XCTAssertEqual(u[1].minutes, 72); XCTAssertEqual(u[1].tip, 5)
        XCTAssertEqual(r.feed(next, at: now, calendar: cal).items, [], "nothing new on the same page")
    }

    func testNoDateNoRecord() {
        var r = EarningsReader()
        let page = Array(next.prefix(5))
        XCTAssertEqual(r.feed(page, at: now, calendar: cal), .init(items: [], undated: 1))
        XCTAssertEqual(trips(r.feed(["Type", "12/8 v", "Clear all"] + page, at: now, calendar: cal)).first?.completedAt, at(8, 14, 44))
        XCTAssertNil(EarningsReader.dayHeader("thu, dec 10").flatMap { EarningsReader.date(.init(weekday: 4, month: $0.month, day: $0.day), now: now, calendar: cal) },
                     "a weekday that does not fit means a misread date")
        XCTAssertEqual(EarningsReader.date(.init(weekday: nil, month: 12, day: 30), now: now, calendar: cal).map { cal.component(.year, from: $0) }, 2025)
    }

    func testListWeekAndLedgerAddUp() throws {
        var r = EarningsReader(), l = Ledger()
        for page in [top, next, top, next] {
            for t in trips(r.feed(page, at: now, calendar: cal)) { l.record(Delivery(platform: .uberEats, trip: t, pickupCity: "Los Angeles")) }
        }
        XCTAssertEqual(l.deliveries.count, 4, "however often the pages are scrolled")
        XCTAssertEqual(l.weekTotals(group: "uber", weekOf: now, calendar: cal).unknownTips, 1)
        l.append(.prop22Adjustment(group: "uber", weekStart: at(10, 16, 5), amount: 61.50))
        let week = r.feed(["Dec 7 - Dec 14", "$110.80", "M T W T F S S", "Online", "9 h 5 m", "Active", "6 h 2 m", "See details", "Activity"], at: now, calendar: cal)
        XCTAssertEqual(week.items, [.weekTotal(start: at(7, 0), amount: 110.80)])
        XCTAssertTrue(l.setPlatformWeek(group: "uber", weekStart: at(7, 0), amount: 110.80, readAt: now))
        XCTAssertEqual(try XCTUnwrap(l.coverage(group: "uber", weekOf: now, calendar: cal)).missing, 8.0, accuracy: 0.001)
        XCTAssertTrue(l.setPlatformWeek(group: "uber", weekStart: at(7, 0), amount: 120, readAt: now.addingTimeInterval(60)))
        XCTAssertEqual(l.coverage(group: "uber", weekOf: now, calendar: cal)?.paid, 120)
    }

    func testSameMinuteOrdersStayApartAndLateTipsReplace() {
        var l = Ledger()
        func d(_ total: Double, _ min: Double, _ mi: Double, tip: Double) -> Delivery {
            Delivery(platform: .uberEats, trip: PastTrip(completedAt: at(10, 14), total: total, minutes: min, miles: mi, tip: tip), pickupCity: nil)
        }
        l.record(d(8, 12, 2, tip: 0)); l.record(d(6.5, 25, 3.6, tip: 0))
        XCTAssertEqual(l.deliveries.count, 2)
        l.record(d(11, 12, 2, tip: 3))
        XCTAssertEqual(l.deliveries.count, 2); XCTAssertEqual(l.deliveries.map(\.total).reduce(0, +), 17.5)
    }

    let flex = ["Current balance", "$0.00", "Cash out", "December", "Payment sent", "$140", "Wed, Dec 9", "Paid",
                "Tue, Dec 8", "$66.50", "16:15 - 19:15", "Paid", "Tue, Dec 8", "$73.50", "06:30 - 09:30", "Paid",
                "Payment sent", "$41", "Tue, Dec 8", "Paid", "Mon, Dec 7", "$41", "Manual Adjustment", "Paid"]

    func testFlexEarnings() {
        var r = EarningsReader()
        XCTAssertEqual(r.feed(flex, at: now, calendar: cal).items, [
            .block(start: at(8, 16, 15), end: at(8, 19, 15), amount: 66.50),
            .block(start: at(8, 6, 30), end: at(8, 9, 30), amount: 73.50),
            .blockExtra(day: at(7, 0), amount: 41)])
        XCTAssertEqual(BlockReader.blocks(flex), [], "paid blocks are not offers")
        XCTAssertEqual(r.feed(["19:30 - 22:00", "Paid", "Payment sent", "$88", "Mon, Dec 7", "Paid"], at: now, calendar: cal).items, [], "a row without its date")
        XCTAssertEqual(BlockReader.blocks(["TODAY", "Start", "Pay", "15:45", "$91", "End by", "19:15", "Station location", "UPCOMING OFFERS"]), [])
    }

    func testPagesThatAreNeitherOfferNorHistory() {
        for page in [["You're offline", "Opportunities", "$22.10", "Delivery", "Maple Bakery", "2:03 PM", "Go Online"],
                     ["Filters", "Date", "Delivery", "Trip Requests", "2:25 PM", "5 stops", "74 min", "$ 14.10", "See All", "21 opportunities available. Terms apply"],
                     ["Satisfaction rate", "90%", "On-time rate", "85%", "Gold"],
                     ["Your recent sessions", "$48.10", "Dec 9, 6:34 AM – Dec 9, 11:00 AM", "Quest", "See what's available"]] {
            var r = EarningsReader()
            XCTAssertNotEqual(OfferParser().parse(lines: page, platform: .uberEats)?.hasButton, true, page[0])
            XCTAssertEqual(r.feed(page, at: now, calendar: cal).items, [], page[0])
        }
        XCTAssertFalse(EarningsReader.isEarningsPage(["delivery", "$10.35", "includes expected tip", "41 min (6.2 mi) total", "accept"]))
    }

    func testTheAppInFrontIsRecognised() {
        XCTAssertEqual(AppSense.platform(flex.map { $0.lowercased() }), .amazonFlex)
        XCTAssertEqual(AppSense.platform(["instant offer map", "filter", "3 of 9 offers"]), .amazonFlex)
        XCTAssertEqual(AppSense.platform(top.map { $0.lowercased() }), .uberEats)
        XCTAssertNil(AppSense.platform(["messages", "today 9:41 am"]))
    }

    #if canImport(Vision) && canImport(CoreText)
    /// The drawn page in light and dark must read the same.
    func testDrawnPagesInLightAndDark() throws {
        for dark in [false, true] {
            var uber = EarningsReader()
            let a = try TextReader.lines(in: draw(uberPage, dark: dark))
            let r = uber.feed(a, at: now, calendar: cal)
            XCTAssertEqual(trips(r).map(\.total), [8.40, 7.10], "dark=\(dark): \(a)")
            XCTAssertEqual(trips(r).map(\.completedAt), [at(10, 15, 12), at(10, 14, 44)], "dark=\(dark): \(a)")
            XCTAssertEqual(trips(r).first?.tip, 3.25, "dark=\(dark): \(a)")
            XCTAssertTrue(r.items.contains(.prop22(at: at(10, 16, 5), amount: 61.50)), "dark=\(dark): \(a)")
            var amazon = EarningsReader()
            let b = try TextReader.lines(in: draw(flexPage, dark: dark))
            XCTAssertEqual(amazon.feed(b, at: now, calendar: cal).items, [
                .block(start: at(8, 16, 15), end: at(8, 19, 15), amount: 66.50),
                .block(start: at(8, 6, 30), end: at(8, 9, 30), amount: 73.50)], "dark=\(dark): \(b)")
        }
    }

    typealias Text = (String, x: CGFloat, y: CGFloat, size: CGFloat, grey: Bool)
    // Positions on a 507 × 1100 page.
    let uberPage: [Text] = [
        ("Earnings Activity", 176, 105, 20, false), ("Type", 33, 171, 17, false), ("Feature", 135, 171, 17, false), ("Dates", 284, 171, 17, false), ("Clear all", 393, 171, 16, false),
        ("Thu, Dec 10", 19, 245, 19, true), ("$61.50", 71, 306, 19, false), ("4:05 PM", 420, 304, 16, true), ("Prop 22 earnings guarantee", 71, 329, 16, true),
        ("$8.40", 71, 390, 19, false), ("3:12 PM", 420, 388, 16, true), ("Delivery · 11 min 30 sec · 2.15 mi", 71, 412, 16, true), ("$3.25 Tip", 47, 453, 16, false),
        ("Harbor Grill (12 N Oak St)", 47, 642, 16, true), ("Pine Ave, Springfield, CA, USA", 47, 673, 16, true),
        ("$7.10", 71, 734, 19, false), ("2:44 PM", 420, 733, 16, true), ("Shop and pay · 31 min 6 sec · 4.02 mi", 71, 757, 16, true),
        ("Corner Market (Elm)", 47, 965, 16, true), ("Home", 30, 1037, 14, true), ("Earnings", 226, 1037, 14, false)]
    let flexPage: [Text] = [
        ("Earnings", 213, 96, 20, false), ("December", 19, 429, 18, false), ("Payment sent", 75, 490, 17, false), ("$140", 444, 491, 18, false), ("Wed, Dec 9", 75, 515, 17, false), ("Paid", 75, 536, 12, true),
        ("Tue, Dec 8", 75, 598, 17, false), ("$66.50", 436, 598, 17, false), ("16:15 - 19:15", 75, 620, 13, true), ("Paid", 75, 639, 12, true),
        ("Tue, Dec 8", 75, 701, 17, false), ("$73.50", 436, 701, 17, false), ("06:30 - 09:30", 75, 723, 13, true), ("Paid", 75, 742, 12, true)]

    func draw(_ page: [Text], dark: Bool) throws -> CGImage {
        let k: CGFloat = 1170 / 507, h: CGFloat = 1100
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 1170, height: Int(h * k), bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.setFillColor(gray: dark ? 0.07 : 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: 1170, height: h * k))
        for t in page {
            let font = CTFontCreateUIFontForLanguage(.system, t.size * k, nil)!
            let color = CGColor(gray: dark ? (t.grey ? 0.68 : 1) : (t.grey ? 0.38 : 0.05), alpha: 1)
            let s = NSAttributedString(string: t.0, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font,
                                                                NSAttributedString.Key(kCTForegroundColorAttributeName as String): color])
            ctx.textPosition = CGPoint(x: t.x * k, y: (h - t.y) * k - t.size * k * 0.35)
            CTLineDraw(CTLineCreateWithAttributedString(s), ctx)
        }
        return try XCTUnwrap(ctx.makeImage())
    }
    #endif
}
