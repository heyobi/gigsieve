import XCTest
@testable import OfferKit

/// Invented stations and amounts; `testListWithNameAboveTimeAndPay` follows the real page's order of lines.
final class BlockReaderTests: XCTestCase {
    func testOnlyAnAppsOwnPagesSwitchToIt() {
        for page in [["he asked whether doordash pay is better than uber eats", "you can end dash early in the settings"],
                     ["customer dropoff", "12 min"], ["$9.40 guaranteed, includes surge"], ["amazon flex drivers in the area are busy tonight"]] {
            XCTAssertNil(AppSense.platform(page), page[0])
        }
        XCTAssertEqual(AppSense.platform(["$9.40", "includes expected tip", "guaranteed"]), .uberEats)
        XCTAssertEqual(AppSense.platform(["uaranteed (incl. tips)", "24.0 mi"]), .doorDash)
        XCTAssertEqual(AppSense.platform(["uber eats"]), .uberEats)
        XCTAssertEqual(AppSense.platform(["$8.40 batch earnings + $4 tip"]), .instacart)
        XCTAssertTrue(OfferParser.isPanelText("Amazon Flex", fromTop: 0.16), "the button in our own panel")
        XCTAssertFalse(OfferParser.isPanelText("Amazon Flex", fromTop: 0.5))
    }

    func testTwoOffersWithTheSamePayAreBothTold() {
        var f = RepeatFilter()
        let t = Date()
        func o(_ min: Double?, _ mi: Double?) -> Offer { Offer(platform: .doorDash, pay: 4.25, minutes: min, miles: mi, store: nil, seenAt: t) }
        XCTAssertTrue(f.isNew(o(18, 3.1), at: t))
        XCTAssertFalse(f.isNew(o(17, 3.1), at: t.addingTimeInterval(2)), "the same card")
        XCTAssertFalse(f.isNew(o(nil, nil), at: t.addingTimeInterval(4)), "read only in part")
        XCTAssertTrue(f.isNew(o(18, 5.4), at: t.addingTimeInterval(20)), "another offer")
        XCTAssertTrue(OfferParser.isUnreadOffer(["$4", "Accept"]))
        XCTAssertFalse(OfferParser.isUnreadOffer(["Accept", "Terms of use"]))
    }

    func testScrolledListWithoutItsHeading() {
        var page = ["Offers", "Saturday, 12/5"]
        let rows = [("05:15 - 08:45", "3 hr 30 min", "$88"), ("05:30 - 09:00", "3 hr 30 min", "$88"), ("06:00 - 09:00", "3 hr", "$110"),
                    ("06:00 - 09:30", "3 hr 30 min", "$88"), ("06:15 - 09:15", "3 hr", "$45"), ("06:15 - 09:45", "3 hr 30 min", "$88")]
        for r in rows { page += ["Northtown CA (NXT1) - Sub Same-Day", r.0, r.2, r.1] }
        // The last row is half hidden behind the button.
        page += ["Northtown CA (NXT1) - Sub Same-Day", "Refresh"]
        let b = BlockReader.blocks(page)
        XCTAssertEqual(b.map(\.pay), [88, 88, 110, 88, 45, 88])
        XCTAssertEqual(b.map(\.minutes), [210, 210, 180, 210, 180, 210])
        XCTAssertEqual(BlockReader.verdicts(b, profile: DriverProfile()).firstIndex(of: .skip), 4)
        XCTAssertEqual(AppSense.platform(page.map { $0.lowercased() }), .amazonFlex)
        XCTAssertNil(AppSense.platform(["offers", "10% off groceries", "refresh"]))
    }

    func testListSummaryForAShortBlockUnderTheGoal() {
        let page = ["Instant offer map", "You're offline", "Filter", "0 of 1 offer", "Orders (Any)", "Stations (4)", "Length (2)",
                    "We don't have any offers that match your filters. To see more", "offers, try changing your filters.", "Show other offers",
                    "Friday, 12/4", "Hillview (ABC1) - Amazon Now", "19:00 - 19:30", "$15.50", "30 min", "+ tips", "Refresh"]
        let b = BlockReader.blocks(page)
        XCTAssertEqual(b.count, 1)
        XCTAssertEqual(b.first?.minutes, 30); XCTAssertEqual(b.first?.pay, 15.50)
        XCTAssertEqual(BlockReader.summary(b, profile: DriverProfile()), "Best: $15.50, about $18 an hour. Your goal is $20.")
        let more = b + [Block(pay: 50, minutes: 180), Block(pay: 110, minutes: 210)]
        XCTAssertEqual(BlockReader.verdicts(more, profile: DriverProfile()), [.close, .skip, .take], "in the order of the screen")
        XCTAssertNil(BlockReader.summary([], profile: DriverProfile()))
        XCTAssertEqual(AppSense.platform(["0 of 1 offer", "stations (4)"]), .amazonFlex)
    }

    func testListWithNameAboveTimeAndPay() {
        let page = ["13:05", "Offers", "Instant offer map", "You're offline", "Filter", "0 of 2 offers", "Orders (Any)", "Stations (3)",
                    "Show other offers", "Friday, 1/8", "Northtown CA (NXT1) - Same-Day", "13:45 - 14:45", "$28.00", "1 hr", "+ tips",
                    "Harborside (HXT2) - Quick", "14:30 - 15:00", "$16.50", "30 min", "+ tips", "Refresh"]
        let b = BlockReader.blocks(page)
        XCTAssertEqual(b.map(\.pay), [28, 16.5])
        XCTAssertEqual(b.map(\.minutes), [60, 30])
        XCTAssertEqual(b.map(\.place), ["Northtown CA (NXT1) - Same-Day", "Harborside (HXT2) - Quick"])
        // The second window could not be read: better no block than the first one's hour.
        XCTAssertEqual(BlockReader.blocks(page.filter { $0 != "14:30 - 15:00" }).map(\.pay), [28])
    }

    func testHeatAndMapsSlowTheReadingDown() {
        func t(list: Bool = false, misses: Int = 0, low: Bool = false, _ h: ReadingPace.Heat = .cool) -> TimeInterval {
            ReadingPace.interval(base: 1, list: list, misses: misses, lowPower: low, heat: h)
        }
        XCTAssertLessThan(t(list: true), 1)
        XCTAssertGreaterThan(t(misses: 40), t(misses: 10)); XCTAssertGreaterThan(t(misses: 10), t())
        for list in [true, false] {
            XCTAssertLessThan(t(list: list), t(list: list, .warm)); XCTAssertLessThan(t(list: list, .warm), t(list: list, .hot))
            XCTAssertLessThan(t(list: list, .hot), t(list: list, .tooHot))
        }
        XCTAssertFalse(BlockReader.looksLikeOffers(["Turn right", "Oak St", "0.3 mi", "12 min", "ETA 5:10 PM"]))
        XCTAssertTrue(BlockReader.looksLikeOffers(["No offers available.", "Refresh"]))
        XCTAssertTrue(BlockReader.looksLikeOffers(["15:00 - 18:00"]))
    }

    func testDetailsPageAndOwnSchedule() throws {
        let details = ["Offer details", "Northtown CA (NXT1) - Same-Day", "100 Example Street, Northtown, CA, US, 90000", "Friday, 1/8",
                       "13:45 - 14:45 • (1 hr)", "$28.00 + tips", "Amazon's contribution is $28.00 for delivering", "this block.",
                       "For tip-eligible orders, customers have 24 hours to", "Decline", "Schedule"]
        let b = BlockReader.blocks(details)
        XCTAssertEqual(b, [Block(pay: 28, minutes: 60, window: "13:45 - 14:45", place: "Northtown CA (NXT1) - Same-Day")])
        XCTAssertTrue(BlockReader.isDetails(details))
        var w = BlockWatcher()
        XCTAssertTrue(w.opened(b[0], at: Date()))
        XCTAssertFalse(w.opened(b[0], at: Date()), "one answer while the page is open")
        XCTAssertNil(w.best([Block(pay: 40, minutes: 180)], profile: DriverProfile(), at: Date()))
        XCTAssertTrue(w.opened(b[0], at: Date()), "opened again from the list")
        // A block already on the driver's schedule is not an offer.
        let own = ["Your Schedule", "Friday, 12/4", "Northtown (NXT1)-", "Scheduled to deliver", "Parcels", "07:00 - 10:00", "$78", "3 hr",
                   "Harborside (HXT2)", "Scheduled to deliver", "- Parcels", "16:00 - 19:30", "$119.50", "3 hr 30 min"]
        XCTAssertTrue(BlockReader.blocks(own).isEmpty)
        XCTAssertTrue(BlockReader.blocks(Array(own.dropFirst())).isEmpty, "our panel covers the title")
        XCTAssertEqual(AppSense.platform(own.map { $0.lowercased() }), .amazonFlex)
        XCTAssertTrue(BlockReader.blocks(["TODAY", "Start", "Pay", "15:45", "$110.00", "End by", "19:15", "Station location",
                                          "Harborside (HXT2) - Parcels", "Schedule"]).isEmpty)
    }

    func testScheduledBlocksAndOurOwnScreenAreIgnored() {
        // The page of one own block is judged when opened; the schedule itself is not.
        let own = ["Schedule Details", "Harborside (HXT2)-Amazon.com", "100 N. Example Way, Harborside, CA, US, 90000", "Friday, 1/8",
                   "05:15 - 08:45 • (3 hr 30 min)", "$110.00", "Amazon's contribution is $110.00 for delivering this",
                   "block. This block is not eligible for in-app customer tips.", "Forfeit block"]
        XCTAssertEqual(BlockReader.blocks(own), [Block(pay: 110, minutes: 210, window: "05:15 - 08:45", place: "Harborside (HXT2)-Amazon.com")])
        XCTAssertTrue(BlockReader.isOwn(own)); XCTAssertTrue(BlockReader.isDetails(own))
        XCTAssertEqual(BlockReader.address(own), "100 N. Example Way, Harborside, CA, US, 90000")
        XCTAssertEqual(AppSense.platform(own.map { $0.lowercased() }), .amazonFlex)
        XCTAssertFalse(AppSense.isOrderCard(own)); XCTAssertFalse(EarningsReader.isEarningsPage(own.map { $0.lowercased() }))
        XCTAssertFalse(BlockReader.isOwn(["Offer details", "Harborside (HXT2)", "05:15 - 08:45", "$110.00", "Decline", "Schedule"]))
        var o = Offer(platform: .amazonFlex, pay: 110, minutes: 210)
        o.owned = true
        o.facts = .init(travel: 30, atStart: true)
        let v = ValueModel().decide(o, profile: DriverProfile(), context: nil)
        XCTAssertTrue(v.reasons[0].hasPrefix("Already yours. 30 minutes away with traffic at that hour"))
        XCTAssertTrue(OfferParser.isPanelText(v.reasons[0], fromTop: 0.15))
        // Seen on a real phone: our own card was read back and grew by the travel time.
        XCTAssertTrue(OfferParser.isOwnScreen(["gigsieve", "$110.00", "take", "$30", "an hour, before gas", "230 min"]))
        XCTAssertFalse(OfferParser.isOwnScreen(["harborside (hxt2) - parcels", "15:45 - 19:15", "$110.00"]))
        XCTAssertTrue(BlockReader.isDetails(["Harborside (HXT2)", "13:45 - 14:45", "$28.00 + tips", "Decline", "Schedule"]))
        XCTAssertFalse(BlockReader.isDetails(["Harborside (HXT2)", "13:45 - 14:45", "$28.00", "Schedule"]))
        #if canImport(Vision)
        XCTAssertTrue(TextReader.isStatusArea(0.09))
        XCTAssertFalse(TextReader.isStatusArea(0.146))
        #endif
    }

    func testOurPanelOverTheDriverAppIsIgnored() {
        for t in ["You keep $9.77 for 22 minutes", "$27/h", "3 hours 30 minutes block", "Prop 22: $31 + tips", "Your goal is $20 an hour"] {
            XCTAssertTrue(OfferParser.isPanelText(t, fromTop: 0.15), t)
            XCTAssertFalse(OfferParser.isPanelText(t, fromTop: 0.6), t)
        }
        for t in ["Harborside (HXT2) - Parcels", "15:45 - 19:15 • (3 hr 30 min)", "$110.00", "22 min (6.1 mi) total"] {
            XCTAssertFalse(OfferParser.isPanelText(t, fromTop: 0.2), t)
        }
    }

    func testPayAtTheEndOfEachRow() {
        let b = BlockReader.blocks(["Offers", "Tomorrow", "North Depot (NDX1)", "3:15 PM - 6:45 PM", "3 hr 30 min", "$84.00",
                                    "Harbor Depot (HDX2)", "11:00 AM - 2:00 PM", "3 hr", "12.4 mi", "$54.00"])
        XCTAssertEqual(b.map(\.pay), [84, 54])
        XCTAssertEqual(b.map(\.minutes), [210, 180])
        XCTAssertEqual(b[1].miles, 12.4)
        XCTAssertEqual(b[1].place, "Harbor Depot (HDX2)")
    }

    func testPayAtTheStartOfEachRowAndTipRanges() {
        let b = BlockReader.blocks(["$60 - $85", "North Market", "2 hr", "$97.50", "Harbor Depot", "3 hr 15 min"])
        XCTAssertEqual(b.map(\.pay), [60, 97.5], "the lower end of a range counts")
        XCTAssertEqual(b.map(\.minutes), [120, 195])
    }

    func testWindows() {
        XCTAssertEqual(BlockReader.windowMinutes("10:30 PM - 1:30 AM"), 180)
        XCTAssertEqual(BlockReader.windowMinutes("11:00 - 2:30 PM"), 210)
        XCTAssertEqual(BlockReader.windowMinutes("15:15 – 18:45"), 210)
        XCTAssertNil(BlockReader.windowMinutes("12:35"))
    }

    func testOnlyNewGoodBlocksMakeASoundWhileRefreshing() {
        var w = BlockWatcher()
        let p = DriverProfile()
        let now = Date()
        let good = Block(pay: 105, minutes: 210, window: "a"), ok = Block(pay: 72, minutes: 210, window: "b")
        XCTAssertEqual(w.best([ok, good], profile: p, at: now), good)
        XCTAssertNil(w.best([ok, good], profile: p, at: now.addingTimeInterval(2)))
        let better = Block(pay: 120, minutes: 180, window: "c")
        XCTAssertEqual(w.best([good, better], profile: p, at: now.addingTimeInterval(4)), better)
        XCTAssertTrue(BlockReader.blocks(["No offers available", "Refresh"]).isEmpty)
    }

    func testBlockVerdictAndHandOver() throws {
        let b = Block(pay: 105, minutes: 210, window: "3:15 PM - 6:45 PM", place: "North Depot", miles: 9)
        XCTAssertEqual(BlockReader.blocks(b.lines), [b])
        let p = DriverProfile()
        let v = ValueModel().decide(b.offer(at: Date()), profile: p, context: MarketContext(opportunityPerHour: 60))
        XCTAssertEqual(v.kind, .take)
        XCTAssertEqual(v.netPerHour, 105 / (230.0 / 60), accuracy: 0.001)
        // The same rate per block hour is worth less when the block is short: the way there is the same.
        let short = ValueModel().decide(Block(pay: 15, minutes: 30).offer(at: Date()), profile: p, context: nil)
        XCTAssertEqual(short.netPerHour, 18, accuracy: 0.001)
        XCTAssertNotEqual(short.kind, .take)
        XCTAssertLessThan(short.netPerHour, v.netPerHour)
        XCTAssertNil(v.prop22Floor)
    }
}
