import XCTest
@testable import OfferKit

/// A driver's report: the app kept believing it was on Amazon Flex and passed over orders. Everything here is made up.
final class WrongAppTests: XCTestCase {
    private let cards = [
        ["Delivery", "Exclusive", "$13.70", "41 min • 4.6 mi", "Taco Barn (1200 W Oak Hwy)", "S Hill Dr & W Elm St, Springfield", "Accept"],
        ["Delivery", "$13.70", "Taco Barn", "41 min", "4.6 mi", "Accept"],
        ["W Alder Ave", "$10.35", "includes expected tip", "41 min (6.2 mi) total", "Green Fork (9th St & Pine)"],
        ["$16", "Accept"],
    ]

    func testTheNameOfTheAppAloneDoesNotSwitchToFlex() {
        XCTAssertNil(AppSense.platform(["fitness", "watch", "amazon flex", "uber driver", "search"]), "the Home Screen")
        XCTAssertNil(AppSense.platform(["amazon flex", "new offers are waiting for you", "now"]), "a notification")
    }

    func testOrderCardsAreNeverBlocks() {
        for c in cards {
            XCTAssertTrue(AppSense.isOrderCard(c), "\(c)")
            XCTAssertFalse(AppSense.isBlockPage(c), "\(c)")
            XCTAssertNotEqual(AppSense.platform(c.map { $0.lowercased() }), .amazonFlex)
        }
    }

    func testBlockPagesAreNotOrderCards() {
        let pages = [SampleCard.flexList.lines.map(\.text),
                     ["Offers", "Refresh"],
                     ["Offer details", "Northtown CA (NXT1) - Same-Day", "13:45 - 14:45", "$28.00", "Schedule", "Decline"],
                     ["$51.00", "Schedule", "Decline"]]
        for p in pages {
            XCTAssertTrue(AppSense.isBlockPage(p), "\(p)")
            XCTAssertFalse(AppSense.isOrderCard(p), "\(p)")
        }
    }

    func testOtherPagesAreNeither() {
        for p in [["$45.20", "Finding trips"], ["12 min", "3.1 mi", "Turn left"], ["Messages", "Today 9:41 AM"]] {
            XCTAssertFalse(AppSense.isBlockPage(p), "\(p)")
            XCTAssertFalse(AppSense.isOrderCard(p), "\(p)")
        }
    }

    func testDowntownIsToldByItsStreets() {
        func at(_ address: String) -> Bool {
            Areas.match(["Delivery", "$9.00", "20 min • 3 mi", "Green Fork", address, "Accept"], areas: [Areas.downtownLA]) != nil
        }
        for a in ["W 7th St & S Hope St, Los Angeles", "S Spring St & W 4th St", "700 S Flower St, Los Angeles", "Green Fork (630 W 6th St)", "Main St, Los Angeles, CA 90014"] {
            XCTAssertTrue(at(a), a)
        }
        for a in ["S Main St & E 4th St, Santa Ana", "9800 S Main St, Los Angeles", "W 85th St & S Hill St, Los Angeles", "Ocean Ave & Pico Blvd, Santa Monica", "3400 W 6th St, Los Angeles"] {
            XCTAssertFalse(at(a), a)
        }
    }

    func testAreasTheDriverNamed() {
        let card = ["Oak Hill Rd", "$9.00", "20 min • 3 mi", "Green Fork", "14th St & Cedar St, Springfield", "Accept"]
        XCTAssertEqual(Areas.match(card, areas: ["Shelbyville", "springfield"]), "springfield")
        XCTAssertNil(Areas.match(card, areas: ["Spring"]), "whole words only")
        XCTAssertNil(Areas.match(card, areas: ["Oak Hill"]), "a street on the map is not where the order goes")
        XCTAssertNil(Areas.match(card, areas: nil))
    }

    func testAnAvoidedAreaMustPayMore() {
        var p = DriverProfile()
        p.goal = .balanced
        var o = Offer(platform: .uberEats, pay: 9.5, includesTip: true, minutes: 20, miles: 3)
        let plain = ValueModel().decide(o, profile: p, context: nil)
        XCTAssertEqual(plain.kind, .take)
        o.avoid = Areas.downtownLA
        let there = ValueModel().decide(o, profile: p, context: nil)
        XCTAssertEqual(there.kind, .skip)
        XCTAssertEqual(there.netPerHour, plain.netPerHour, "the numbers shown stay true")
        XCTAssertTrue(there.reasons[0].contains("$4 more"), there.reasons[0])
        o.pay = 16
        XCTAssertEqual(ValueModel().decide(o, profile: p, context: nil).kind, .take)
    }
}
