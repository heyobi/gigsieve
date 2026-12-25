import XCTest
@testable import OfferKit
#if canImport(Vision)
import CoreGraphics
import ImageIO
#endif

/// Layouts seen on screenshots drivers published. Every store, street and amount here is made up.
final class RealLayoutTests: XCTestCase {
    private func read(_ lines: [String]) -> OfferParser.Result? { OfferParser().parse(lines: lines, platform: .uberEats) }

    func testCardWithoutAButton() throws {
        let r = try XCTUnwrap(read(["W Alder Ave", "Delivery (2)", "$10.35", "includes expected tip", "41 min (6.2 mi) total",
                                    "Green Fork (9th St & Pine)", "14th St & Cedar St, Springfield"]))
        XCTAssertTrue(r.hasButton)
        XCTAssertEqual(r.offer.pay, 10.35)
        XCTAssertEqual(r.offer.minutes, 41)
        XCTAssertEqual(r.offer.miles, 6.2)
        XCTAssertEqual(r.offer.stops, 2)
        XCTAssertEqual(r.offer.store, "Green Fork")
        XCTAssertTrue(r.offer.includesTip)
    }

    func testBatchedDeliveryAndNamesWithDigits() throws {
        let r = try XCTUnwrap(read(["29", "Batched Delivery", "$13.20", "includes expected tip", "48 min (15.1 mi) total",
                                    "5-Corners (1090 N Oak St)", "Hill Lea & Mill Ct, Springfield", "4 stops"]))
        XCTAssertTrue(r.hasButton)
        XCTAssertEqual(r.offer.stops, 2, "four stops are pickups and drop-offs, not four orders")
        XCTAssertEqual(r.offer.store, "5-Corners")
    }

    func testIconsReadAsLetters() {
        XCTAssertEqual(OfferParser.withoutBranch("Q Green Fork (9th St & Pine)"), "Green Fork")
        XCTAssertEqual(OfferParser.withoutBranch("9 5-Corners (1090 N Oak St)"), "5-Corners")
        XCTAssertEqual(OfferParser.withoutBranch("Molly's' (Oak & Main)"), "Molly's")
        XCTAssertEqual(OfferParser.withoutBranch("Maple Bakery"), "Maple Bakery")
    }

    func testClockIconDoesNotTurnTheTimeIntoAStore() {
        let r = read(["Delivery", "$10.35", "includes expected tip", "© 41 min (6.2 mi) total", "Q Green Fork (9th St & Pine)"])
        XCTAssertEqual(r?.offer.store, "Green Fork")
        XCTAssertEqual(r?.offer.minutes, 41)
    }

    func testUberGuaranteedCardIsNotDoorDash() throws {
        let card = ["W ALDER ST", "BLVD", "110", "Y° Delivery (2)", "Exclusive", "10!", "$13.70‹", "24 min • 4.6 mi", "Guaranteed (incl. tip)",
                    "Taco Barn (1200 W Oak Hwy | 555)", "• S Hill Dr & W Elm St, Springfield", "Accept", "RMAND"]
        let lower = card.map { $0.lowercased() }
        XCTAssertEqual(AppSense.platform(lower), .uberEats)
        XCTAssertEqual(AppSense.platform(lower.map { $0.replacingOccurrences(of: "tip)", with: "tips)") }), .uberEats, "one letter misread")
        XCTAssertEqual(AppSense.platform(lower.filter { !$0.contains("uaranteed") }), .uberEats, "no line about the tip")
        XCTAssertEqual(AppSense.platform(["$8.25", "guaranteed (incl. tips)", "4.2 mi", "deliver by 7:42 pm", "accept"]), .doorDash)
        let r = try XCTUnwrap(read(card))
        XCTAssertEqual(r.offer.pay, 13.70); XCTAssertEqual(r.offer.minutes, 24); XCTAssertEqual(r.offer.miles, 4.6)
        XCTAssertEqual(r.offer.stops, 2); XCTAssertEqual(r.offer.store, "Taco Barn"); XCTAssertTrue(r.offer.includesTip)
        XCTAssertEqual(read(card.filter { $0 != "Accept" })?.hasButton, true, "the button was not read")
    }

    func testNotesOnTheCardAreNotTheStore() throws {
        let id = try XCTUnwrap(read(["Delivery", "Exclusive", "$19.30", "37 min • 13.1 mi", "Includes expected tip", "• Must verify ID",
                                     "Moon & Star Mart", "• N Elm Dr, Springfield", "Accept"]))
        XCTAssertEqual(id.offer.store, "Moon & Star Mart")
        let shop = try XCTUnwrap(read(["Shop & Deliver", "Exclusive", "›n", "$20.60", "34 min • 11.8 mi", "Includes expected tip", "20",
                                       "• 3 items (4 units)", "Corner Drugs (900 N Oak Hwy)", "Pine Dr & Elm Ter, Springfield", "Accept"]))
        XCTAssertEqual(shop.offer.store, "Corner Drugs"); XCTAssertEqual(shop.offer.items, 3); XCTAssertEqual(shop.offer.isShop, true)
    }

    func testCardThatHidesThePay() {
        // Being tried in some cities. Without an amount there is no verdict, and nothing may be made up.
        XCTAssertNil(read(["Delivery", "Exclusive", "12 mins away", "3.8 mi away", "Salt House", "Main Pl & Oak Ave", "Accept"]))
    }

    func testEarningsPagesAreNotOffers() {
        for page in [["Sep 28 - Oct 5", "$1,133.50", "Stats", "Online", "40 h 57 m", "Active", "33 h 14 m", "Trips", "96", "Points", "132",
                      "Breakdown", "Net Fare", "$931.80", "Tip", "$147.80", "Total Earnings", "$1,133.50", "See earnings activity"],
                     ["Weekly breakdown", "$98.60", "43.5 mi", "booked", "3 hr 27 min", "booked", "9", "Tips", "$7.00"],
                     ["Select week", "Mar 20 - Mar 27", "$1,100.00", "20 21 22 23 24 25 26"]] {
            XCTAssertNotEqual(read(page)?.hasButton, true, page[0])
        }
    }

    func testInstacartBatches() throws {
        let r = try XCTUnwrap(read(["$12.40", "5.1 mi", "$8.40 batch earnings + $4 tip", "1 shop-only • 1 shop and deliver • 18 items", "(22 units)", "Accept"]))
        XCTAssertTrue(r.hasButton)
        XCTAssertEqual(r.offer.pay, 12.40); XCTAssertEqual(r.offer.miles, 5.1); XCTAssertEqual(r.offer.isShop, true)
        XCTAssertEqual(r.offer.items, 18); XCTAssertTrue(r.offer.includesTip)
        XCTAssertGreaterThan(r.offer.engagedMinutes, 40, "shopping 18 items is not a 24-minute drive")
        let old = try XCTUnwrap(read(["Earnings Estimate", "$21.30", "Including Tips", "Estimate is based on:", "1 Full-Service orders",
                                      "16 items (19 units)", "Total distance = 7 miles", "$3 Peak Boost included", "Accept in 3:41"]))
        XCTAssertTrue(old.hasButton); XCTAssertEqual(old.offer.pay, 21.30); XCTAssertEqual(old.offer.miles, 7); XCTAssertEqual(old.offer.items, 16)
        XCTAssertEqual(read(["9.1 mi", "$20.50 batch earnings + $3.90 tip", "30 items", "Accept"])?.offer.pay, 24.40, "the big total was cut off")
        XCTAssertNotEqual(read(["Batch items modified", "$31.10 estimated earnings", "40 items (51 units)", "Continue shopping"])?.hasButton, true)
    }

    func testGrubhubCards() throws {
        let r = try XCTUnwrap(read(["Maple Subs", "4200 Hill Rd Ste 9,", "Springfield", "1 order | 11.2 mi total", "$12.35", "Accept", "Reject"]))
        XCTAssertEqual(r.offer.pay, 12.35); XCTAssertEqual(r.offer.miles, 11.2); XCTAssertTrue(r.hasButton); XCTAssertEqual(r.offer.store, "Maple Subs")
        let one = try XCTUnwrap(read(["Plum Tavern", "12 Hill Line Rd, Springfield", "4.6 mi total | $8.20", "Accept offer", "Reject offer"]))
        XCTAssertEqual(one.offer.pay, 8.20); XCTAssertEqual(one.offer.miles, 4.6); XCTAssertEqual(one.offer.store, "Plum Tavern")
        let c = try XCTUnwrap(read(["Reject", "Food delivery", "Harbor Pizza", "$17.60", "$12.40 + $5.20 tip", "2.4", "31", "$7.33", "miles", "minutes", "per mile", "Accept"]))
        XCTAssertEqual(c.offer.pay, 17.60); XCTAssertEqual(c.offer.miles, 2.4); XCTAssertEqual(c.offer.minutes, 31)
        XCTAssertTrue(c.offer.includesTip); XCTAssertEqual(c.offer.store, "Harbor Pizza")
    }

    func testDoorDashCountdownButton() throws {
        let r = try XCTUnwrap(read(["$16.20", "Guaranteed (incl. tips)", "14.1 mi", "Deliver by 8:03 PM", "Pickup", "Hillside Diner", "Customer dropoff", "Accept 23"]))
        XCTAssertTrue(r.hasButton); XCTAssertEqual(r.offer.pay, 16.20); XCTAssertEqual(r.offer.store, "Hillside Diner")
        // The button is out of sight, and the amount runs into the next word.
        let d = try XCTUnwrap(read(["$5.10 G", "uaranteed (incl. tips)", "24.0 mi • 38 min", "Restaurant Pickup", "Lake Subs", "Customer dropoff"]))
        XCTAssertTrue(d.hasButton); XCTAssertEqual(d.offer.pay, 5.10); XCTAssertEqual(d.offer.minutes, 38); XCTAssertEqual(d.offer.store, "Lake Subs")
        XCTAssertNotEqual(read(["4 min", "1.5 mi • 11:19 PM", "Pickup by 11:24 PM", "Heading to Lake Subs", "Directions"])?.hasButton, true)
        XCTAssertEqual(AppSense.platform(["$16.20", "guaranteed (incl. tips)"]), .doorDash)
    }

    func testEstimateOnTheTripPage() {
        XCTAssertEqual(TripReader.estimate(["Your Earnings", "$8.20", "The estimate for this trip, including", "any upfront tip, was $7.90."]), 7.90)
        XCTAssertNil(TripReader.estimate(["Your Earnings", "$8.20"]))
    }

    #if canImport(Vision)
    /// Run by hand (reader-check.yml) over a folder of pictures that never enters the repository.
    func testPicturesInFolder() throws {
        guard let dir = ProcessInfo.processInfo.environment["PICTURES"] else { throw XCTSkip("no pictures given") }
        for f in try FileManager.default.contentsOfDirectory(atPath: dir).sorted() {
            guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: dir).appendingPathComponent(f) as CFURL, nil),
                  let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { print("PICTURE \(f): not an image"); continue }
            let lines = try TextReader.lines(in: img)
            let r = read(lines)
            func n(_ d: Double?) -> String { d.map { String($0) } ?? "-" }
            let lower = lines.map { $0.lowercased() }
            print("PICTURE \(f): app=\(AppSense.platform(lower)?.rawValue ?? "-") earnings=\(EarningsReader.isEarningsPage(lower)) lines=\(lines.count) trip=\(OfferParser.isPastTrip(lines.map { $0.lowercased() }))",
                  "announce=\(r?.hasButton == true && r!.confidence >= 0.6) pay=\(n(r?.offer.pay)) min=\(n(r?.offer.minutes))",
                  "mi=\(n(r?.offer.miles)) orders=\(r?.offer.stops ?? 0) store=\(r?.offer.store ?? "-") items=\(r?.offer.items ?? 0)")
            if r?.hasButton != true { print("PICTURE \(f) TEXT: \(lines.joined(separator: " | ").prefix(500))") }
        }
    }
    #endif
}
