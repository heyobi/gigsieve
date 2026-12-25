import XCTest
@testable import OfferKit

final class TripReaderTests: XCTestCase {
    var cal: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "America/Los_Angeles")!; return c }
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let header = ["Trip Details", "Shop and pay • Dec 3, 2026 • 2:10 PM", "$18.40",
                  "You were expected to earn $18.90, including tip.", "Uber covers customer tip reductions.",
                  "Duration", "Distance", "1 hr 12 min", "14.25 mi", "Corner Market"]

    func testHeaderThenTipAfterScrolling() throws {
        var r = TripReader()
        let t = try XCTUnwrap(r.feed(header, at: now, calendar: cal))
        XCTAssertEqual(t.total, 18.40); XCTAssertEqual(t.minutes, 72); XCTAssertEqual(t.miles, 14.25)
        XCTAssertNil(t.tip); XCTAssertTrue(t.isUber)
        XCTAssertEqual(t.expected, 18.90); XCTAssertEqual(t.isShop, true)
        let c = cal.dateComponents([.year, .month, .day, .hour, .minute], from: t.completedAt)
        XCTAssertEqual([c.year, c.month, c.day, c.hour, c.minute], [2026, 12, 3, 14, 10])
        XCTAssertNil(r.feed(header, at: now.addingTimeInterval(1), calendar: cal), "same page again teaches nothing")
        XCTAssertEqual(r.feed(["Fare", "$12.40", "Tip", "$6.00"], at: now.addingTimeInterval(5), calendar: cal)?.tip, 6)
    }

    func testOffersAndLateTipsAreIgnored() {
        var r = TripReader()
        XCTAssertNil(r.feed(["$12.40", "Includes expected tip", "26 min (7.3 mi) total", "Accept"], at: now, calendar: cal))
        XCTAssertNil(r.feed(["Tip", "$6.00"], at: now, calendar: cal), "a tip without a trip")
        _ = r.feed(header, at: now, calendar: cal)
        XCTAssertNil(r.feed(["$9.00", "Includes expected tip", "20 min (3 mi) total"], at: now.addingTimeInterval(3), calendar: cal))
        XCTAssertNil(r.feed(["Tip", "$60.00"], at: now.addingTimeInterval(4), calendar: cal), "more than the trip paid")
        XCTAssertNil(r.feed(["Tip", "$6.00"], at: now.addingTimeInterval(300), calendar: cal))
    }

    func testRecordingTheSameTripTwiceUpdatesIt() {
        var l = Ledger()
        let at = TripReader.date(in: "dec 3, 2026 • 2:10 pm", calendar: cal)!
        func d(_ total: Double, tip: Double?) -> Delivery {
            Delivery(platform: .uberEats, trip: PastTrip(completedAt: at, total: total, minutes: 72, miles: 14.25, tip: tip),
                     pickupCity: "Los Angeles")
        }
        XCTAssertTrue(l.record(d(18.40, tip: nil)))
        XCTAssertEqual(l.weekTotals(group: "uber", weekOf: at, calendar: cal).unknownTips, 1)
        XCTAssertTrue(l.record(d(18.40, tip: 6)))
        XCTAssertFalse(l.record(d(18.40, tip: nil)), "an unknown tip never replaces a known one")
        let t = l.weekTotals(group: "uber", weekOf: at, calendar: cal)
        XCTAssertEqual(t.deliveries, 1); XCTAssertEqual(t.unknownTips, 0)
        XCTAssertEqual(t.nonTipPay, 12.40, accuracy: 0.001); XCTAssertEqual(t.tips, 6, accuracy: 0.001)
        XCTAssertTrue(l.record(d(20.40, tip: 8)), "a tip added later replaces the row instead of doubling it")
        XCTAssertEqual(l.deliveries.count, 1)
    }

    /// In a week below the guarantee, extra base pay only replaces the weekly top-up; only the tip is extra.
    func testHighBaseInALowWeekIsNotTreatedAsTip() {
        let o = Offer(platform: .uberEats, pay: 30, includesTip: true, minutes: 30, miles: 5)
        func v(_ share: Double, _ pA: Double) -> Double {
            ValueModel().verdict(o, profile: DriverProfile(), context: MarketContext(
                opportunityPerHour: 14, regimeAProbability: pA, tipShareAboveFloor: share)).value
        }
        XCTAssertLessThan(v(0.2, 1), v(1, 1) - 5)
        XCTAssertEqual(v(0.2, 0), v(1, 0), accuracy: 0.001, "above the guarantee the shown pay is what you keep")
    }

    func testShoppingPaceIsLearnedFromOffersAndTrips() {
        var l = Ledger()
        for i in 0..<3 {
            let seen = now.addingTimeInterval(Double(i) * 86400)
            var o = Offer(platform: .uberEats, pay: 21.50 + Double(i), includesTip: true, minutes: 60, miles: 8, seenAt: seen)
            o.isShop = true
            l.append(.offerSeen(o))
            var t = PastTrip(completedAt: seen.addingTimeInterval(5400), total: 22.89 + Double(i), minutes: 85, miles: 8, tip: 5)
            t.expected = 21.50 + Double(i); t.isShop = true
            var d = Delivery(platform: .uberEats, trip: t, pickupCity: nil)
            XCTAssertEqual(l.offer(for: t)?.pay, t.expected)
            d.shownMinutes = l.offer(for: t)?.minutes
            XCTAssertNil(l.pace(shop: true))
            l.record(d)
        }
        XCTAssertEqual(l.pace(shop: true)?.factor ?? 0, 85.0 / 60, accuracy: 0.001)
        XCTAssertNil(l.pace(shop: false))
    }

    func testTipShareIsLearnedFromOwnTrips() {
        var l = Ledger()
        for i in 0..<5 {
            let at = now.addingTimeInterval(Double(i) * 7200)
            l.record(Delivery(platform: .uberEats, completedAt: at, engagedMinutes: 30, engagedMiles: 5, base: 20, tip: 2,
                              pickupCity: "Los Angeles"))
        }
        // Floor 12.95 with the rates of January 2027, total 22: only 2 of the 9.05 above the floor was tip.
        XCTAssertEqual(l.tipShareAboveFloor(group: "uber"), 2 / 9.048, accuracy: 0.001)
        XCTAssertEqual(l.tipShareAboveFloor(group: "doorDash"), 1)
    }
}
