import XCTest
@testable import OfferKit

/// Invented stores and amounts.
final class RouteTrackerTests: XCTestCase {
    private let t = Date(timeIntervalSince1970: 1_800_000_000)
    private func at(_ s: Double) -> Date { t.addingTimeInterval(s) }
    private func order(_ pay: Double, _ min: Double, _ mi: Double, _ store: String, _ s: Double, extra: Bool = false) -> Offer {
        var o = Offer(platform: .uberEats, pay: pay, minutes: min, miles: mi, store: store, seenAt: at(s))
        if extra { o.isExtra = true }
        return o
    }

    func testPlusMeansAnExtraOrder() throws {
        let p = OfferParser()
        for top in [[], ["$142.60"], ["+$2.50", "OAK ST"]] as [[String]] {
            for plus in ["+$13.00", "+ $13.00"] {
                let r = try XCTUnwrap(p.parse(lines: top + ["Delivery", "Exclusive", plus, "7 min • 0.8 mi", "Guaranteed (incl. tip)", "Taco Barn", "Accept"], platform: .uberEats))
                XCTAssertEqual(r.offer.pay, 13); XCTAssertEqual(r.offer.isExtra, true); XCTAssertTrue(r.hasButton)
                XCTAssertEqual(r.offer.store, "Taco Barn")
            }
        }
        let tipFirst = try XCTUnwrap(p.parse(lines: ["+$8.00", "Includes expected tip", "6 min (0.9 mi) total", "Blue Door Pizza", "Accept"], platform: .uberEats))
        XCTAssertEqual(tipFirst.offer.pay, 8); XCTAssertEqual(tipFirst.offer.isExtra, true)
        // The layout seen on a real phone, everything in it made up.
        let real = ["101", "OAK BLVD", "Y1 Add a delivery", "Exclusive", "BL", "+ $12.30", "+ 18 min • + 6.0 mi", "Includes expected tip",
                    "• Must verify ID", "5-Moon Bodega & Beverage", "E 12th Pl & S Elm St, Springfield", "Accept", "25", "m"]
        for lines in [real, real.map { $0.replacingOccurrences(of: "+ $", with: "$") }] {
            let r = try XCTUnwrap(p.parse(lines: lines, platform: .uberEats))
            XCTAssertEqual(r.offer.pay, 12.30); XCTAssertEqual(r.offer.minutes, 18); XCTAssertEqual(r.offer.miles, 6)
            XCTAssertEqual(r.offer.isExtra, true); XCTAssertEqual(r.offer.store, "5-Moon Bodega & Beverage")
        }
        // A bonus under the pay, or a bonus on the map, is no extra order.
        for lines in [["$9.00", "+$2.00", "18 min • 4.0 mi", "Accept"], ["+$2.50", "OAK ST", "$9.00", "18 min • 4.0 mi", "Accept"]] {
            let r = try XCTUnwrap(p.parse(lines: lines, platform: .uberEats))
            XCTAssertEqual(r.offer.pay, 9); XCTAssertNil(r.offer.isExtra)
        }
    }

    func testAcceptedOrderIsKnownByItsStore() {
        var r = RouteTracker()
        XCTAssertNil(r.offer(order(6, 25, 6, "Maple Bakery", 0), at: at(0)))
        XCTAssertNil(r.offer(order(10, 20, 4, "Taco Barn", 60), at: at(60)))
        XCTAssertEqual(r.offer(order(13, 7, 0.8, "Corner Drugs", 70, extra: true), at: at(70))?.pay, 10, "the last whole order, seconds later")
        r = RouteTracker()
        _ = r.offer(order(10, 20, 4, "Taco Barn", 0), at: at(0))
        r.page(["taco barn"], isCard: false, at: at(30)); r.page(["taco barn"], isCard: false, at: at(50))
        _ = r.offer(order(6, 25, 6, "Maple Bakery", 300), at: at(300))
        XCTAssertEqual(r.offer(order(13, 7, 0.8, "Corner Drugs", 330, extra: true), at: at(330))?.pay, 10, "still on the first one")
        r = RouteTracker()
        _ = r.offer(order(6, 25, 6, "Maple Bakery", 0), at: at(0))
        _ = r.offer(order(10, 20, 4, "Taco Barn", 60), at: at(60))
        r.page(["pick up", "taco barn (1200 w oak hwy)"], isCard: false, at: at(90))
        r.page(["taco barn"], isCard: false, at: at(110))
        XCTAssertEqual(r.offer(order(13, 7, 0.8, "Corner Drugs", 200, extra: true), at: at(200))?.pay, 10)
        // The extra was accepted too: the next one is added to both.
        r.page(["corner drugs"], isCard: false, at: at(230)); r.page(["corner drugs"], isCard: false, at: at(250))
        XCTAssertEqual(r.offer(order(4, 5, 1, "Moon Mart", 300, extra: true), at: at(300))?.pay, 23)
    }

    func testDeclinedExtraIsNotCounted() {
        var r = RouteTracker()
        _ = r.offer(order(10, 20, 4, "Taco Barn", 0), at: at(0))
        XCTAssertEqual(r.offer(order(3, 12, 3, "Moon Mart", 100, extra: true), at: at(100))?.pay, 10, "the only order there was")
        r.page(["taco barn"], isCard: false, at: at(130)); r.page(["taco barn"], isCard: false, at: at(150))
        XCTAssertEqual(r.offer(order(13, 7, 0.8, "Corner Drugs", 200, extra: true), at: at(200))?.pay, 10)
    }

    /// A closed store: the order is given back, two new ones are offered and the second is accepted.
    func testCancelledOrderIsNotCounted() {
        for again in [false, true] {
            var r = RouteTracker()
            _ = r.offer(order(12, 21, 4, "Frosty Cone", 0), at: at(0))
            r.page(["you've arrived", "frosty cone", "pick up 1 order"], isCard: false, at: at(200)); r.page(["frosty cone"], isCard: false, at: at(230))
            r.page(["thanks for uploading", "submit and cancel"], isCard: false, at: at(300))
            if again {
                r.page(["frosty cone"], isCard: false, at: at(320)); r.page(["frosty cone"], isCard: false, at: at(340))
            } else {
                _ = r.offer(order(5, 16, 2, "Moon Mart", 400), at: at(400)); _ = r.offer(order(14, 31, 4, "Corner Drugs", 420), at: at(420))
            }
            XCTAssertEqual(r.offer(order(13, 20, 7, "Taco Barn", 440, extra: true), at: at(440))?.pay, again ? 12 : 14)
        }
    }

    func testNothingIsGuessed() {
        var r = RouteTracker()
        _ = r.offer(order(10, 20, 4, "Taco Barn", 0), at: at(0))
        r.page(["finding trips"], isCard: false, at: at(40))
        XCTAssertNil(r.offer(order(13, 7, 0.8, "Corner Drugs", 100, extra: true), at: at(100)), "the first one was declined")
        r = RouteTracker()
        _ = r.offer(order(10, 20, 4, "Taco Barn", 0), at: at(0))
        XCTAssertNil(r.offer(order(13, 7, 0.8, "Corner Drugs", 4000, extra: true), at: at(4000)), "long delivered")
    }

    func testExtraIsJudgedWithTheFirstOrder() {
        let p = DriverProfile(), m = ValueModel()
        let decide: (Offer) -> Verdict = { m.goalVerdict($0, profile: p) }
        let first = order(10, 20, 4, "Taco Barn", 0)
        let good = ValueModel.extraVerdict(order(13, 7, 0.8, "Corner Drugs", 9, extra: true), onto: first, decide: decide)
        XCTAssertEqual(good.kind, .take); XCTAssertEqual(good.realMinutes, 27)
        XCTAssertLessThan(good.netPerHour, 52); XCTAssertGreaterThan(good.netPerHour, 35)
        XCTAssertTrue(good.reasons[0].hasPrefix("With your $10 order: $"), good.reasons[0])
        XCTAssertTrue(OfferParser.isPanelText(good.reasons[0], fromTop: 0.15), "our own line must not be read as an offer")
        XCTAssertEqual(good.compare?.map(\.pay), [13, 10, 23]); XCTAssertEqual(good.compare?.map(\.minutes), [7, 20, 27])
        let bad = ValueModel.extraVerdict(order(2, 15, 4, "Moon Mart", 9, extra: true), onto: order(30, 20, 4, "Taco Barn", 0), decide: decide)
        XCTAssertEqual(bad.kind, .close, "good together, but the extra itself is poor")
        let alone = ValueModel.extraVerdict(order(13, 7, 0.8, "Corner Drugs", 9, extra: true), onto: nil, decide: decide)
        XCTAssertTrue(OfferParser.isPanelText(alone.reasons[0], fromTop: 0.15))
    }
}
