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
            print("PICTURE \(f): lines=\(lines.count) trip=\(OfferParser.isPastTrip(lines.map { $0.lowercased() }))",
                  "announce=\(r?.hasButton == true && r!.confidence >= 0.6) pay=\(n(r?.offer.pay)) min=\(n(r?.offer.minutes))",
                  "mi=\(n(r?.offer.miles)) orders=\(r?.offer.stops ?? 0) store=\(r?.offer.store ?? "-")")
        }
    }
    #endif
}
