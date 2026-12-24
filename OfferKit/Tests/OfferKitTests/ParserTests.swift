import XCTest
@testable import OfferKit

final class ParserTests: XCTestCase {
    let parser = OfferParser()

    func testAllSampleCardsParseFromTheirText() throws {
        for card in SampleCard.all {
            let r = try XCTUnwrap(parser.parse(lines: card.lines.map(\.text), platform: card.platform,
                                               now: SampleCard.referenceNow), card.id)
            assertMatches(r.offer, card)
            XCTAssertGreaterThanOrEqual(r.confidence, 0.8, card.id)
        }
    }

    func testTypicalOCRNoise() throws {
        let r = try XCTUnwrap(parser.parse(lines: ["$ 12.40", "Includes expected tip", "26 mins (7.3 mi) total",
                                                   "Blue Door Pizza", "Match"], platform: .uberEats))
        XCTAssertEqual(r.offer.pay, 12.40, accuracy: 0.001)
        XCTAssertEqual(r.offer.minutes, 26)
        XCTAssertEqual(r.offer.miles!, 7.3, accuracy: 0.001)
        XCTAssertEqual(r.offer.store, "Blue Door Pizza")
    }

    func testPerHourBadgeIsNotPay() throws {
        let r = try XCTUnwrap(parser.parse(lines: ["$31.20/hr est.", "$8.40", "18 min (4.0 mi) total", "Accept"],
                                           platform: .uberEats))
        XCTAssertEqual(r.offer.pay, 8.40, accuracy: 0.001)
    }

    func testEarningsScreenIsNotAnOffer() {
        XCTAssertNil(parser.parse(lines: ["Earnings", "This week", "$412.50", "Trips 48"], platform: .uberEats))
        XCTAssertNil(parser.parse(lines: ["You're online", "Finding requests"], platform: .uberEats))
    }

    /// Seen on a real phone: opening a finished trip in the history produced a verdict.
    func testPastTripPageIsNotAnOffer() {
        let page = ["Trip Details", "Shop and pay • Dec 3, 2026 • 2:10 PM", "$18.40",
                    "You were expected to earn $18.90, including tip.", "Duration", "Distance", "1 hr 12 min", "14.25 mi",
                    "Corner Market", "1 point earned"]
        XCTAssertNil(parser.parse(lines: page, platform: .uberEats))
        // Only part of the page may be read (the band that changed).
        XCTAssertNil(parser.parse(lines: Array(page[1...2]) + ["1 hr 12 min"], platform: .uberEats))
        XCTAssertNil(parser.parse(lines: ["$18.40", "Duration", "Distance", "1 hr 12 min", "14.25 mi"], platform: .uberEats))
    }

    /// Seen on a real phone: the day's earnings at the top of the map were taken for an offer.
    func testDailyEarningsAreNotAnOffer() throws {
        let map = try XCTUnwrap(parser.parse(lines: ["$142.60", "Online", "12 min", "3.4 mi", "Acceptance rate"], platform: .uberEats))
        XCTAssertFalse(map.hasButton, "the watcher only announces cards with their own button")
        let card = try XCTUnwrap(parser.parse(lines: ["$142.60", "Delivery", "$11.75", "Includes expected tip",
                                                      "22 min (6.1 mi) total", "Sunny Noodle Bar", "Accept"], platform: .uberEats))
        XCTAssertTrue(card.hasButton)
        XCTAssertEqual(card.offer.pay, 11.75)
        #if canImport(Vision)
        XCTAssertTrue(TextReader.isEarningsBadge("$142.60", fromTop: 0.09))
        XCTAssertFalse(TextReader.isEarningsBadge("$11.75", fromTop: 0.5))
        XCTAssertFalse(TextReader.isEarningsBadge("Online", fromTop: 0.09))
        #endif
    }

    func testShopOrdersAreRecognised() throws {
        let r = try XCTUnwrap(parser.parse(lines: ["Shop & Deliver", "$21.50", "1 hr (8.0 mi) total", "Accept"], platform: .uberEats))
        XCTAssertEqual(r.offer.isShop, true)
        XCTAssertEqual(r.offer.minutes, 60)
    }

    func testHoursAndKilometres() {
        XCTAssertEqual(OfferParser.minutes(in: "1 hr 5 min (16.2 mi) total"), 65)
        XCTAssertEqual(OfferParser.minutes(in: "2 h"), 120)
        XCTAssertEqual(OfferParser.miles(["19 min (5.0 km) total"])!, 3.107, accuracy: 0.01)
        XCTAssertEqual(OfferParser.miles(["pickup 1.2 mi", "drop-off 3.3 mi"])!, 4.5, accuracy: 0.001)
    }

    func assertMatches(_ o: Offer, _ card: SampleCard, milesTolerance: Double = 0.02,
                       file: StaticString = #filePath, line: UInt = #line) {
        let e = card.expected
        XCTAssertEqual(o.pay, e.pay, accuracy: 0.001, "\(card.id) pay", file: file, line: line)
        XCTAssertEqual(o.includesTip, e.includesTip, "\(card.id) tip", file: file, line: line)
        XCTAssertEqual(o.minutes, e.minutes, "\(card.id) minutes", file: file, line: line)
        if let m = e.miles { XCTAssertEqual(o.miles ?? -1, m, accuracy: milesTolerance, "\(card.id) miles", file: file, line: line) }
        if let d = e.deliverByMinutes { XCTAssertEqual(o.deliverByMinutes ?? -1, d, accuracy: 0.5, "\(card.id) deadline", file: file, line: line) }
        XCTAssertEqual(o.stops, e.stops, "\(card.id) stops", file: file, line: line)
        XCTAssertEqual(o.store, e.store, "\(card.id) store", file: file, line: line)
    }
}
