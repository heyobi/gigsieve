import XCTest
@testable import OfferKit

/// Invented stores and amounts.
final class RegionTests: XCTestCase {
    private func day(_ y: Int, _ m: Int, _ d: Int) -> Date {
        var c = DateComponents(); c.year = y; c.month = m; c.day = d; c.hour = 12
        c.timeZone = TimeZone(identifier: "America/Los_Angeles")
        return Calendar(identifier: .gregorian).date(from: c)!
    }

    func testStates() {
        XCTAssertEqual(Region.states.count, 51)
        XCTAssertEqual(Set(Region.states.map(\.code)).count, 51)
        XCTAssertEqual(Region.name("DC"), "District of Columbia"); XCTAssertEqual(Region.name("WV"), "West Virginia"); XCTAssertEqual(Region.name("FL"), "Florida")
        XCTAssertTrue(Region.states.allSatisfy { !$0.name.contains("\n") && $0.code == $0.code.uppercased() })
        XCTAssertTrue(Region.cities("CA").contains("South San Francisco")); XCTAssertEqual(Region.cities("TX"), [])
    }

    func testRatesChangeWithTheYear() {
        XCTAssertEqual(Prop22Table.at(day(2026, 12, 31)).perMile, 0.37); XCTAssertEqual(Prop22Table.at(day(2027, 1, 1)).perMile, 0.38)
        XCTAssertEqual(Prop22Table.ca2027.hourlyFloor(city: "Los Angeles"), 18.42 * 1.2, accuracy: 0.001)
        XCTAssertEqual(Prop22Table.ca2027.hourlyFloor(city: "Oakland"), 17.40 * 1.2, accuracy: 0.001)
        for c in Region.cities("CA") {
            XCTAssertLessThan(Prop22Table.ca2027.hourlyFloor(city: c), 25.2, c)
            XCTAssertGreaterThanOrEqual(Prop22Table.ca2027.hourlyFloor(city: c), Prop22Table.ca2026.hourlyFloor(city: c), c)
        }
    }

    func testMovingTakesTheRulesAlong() throws {
        var p = DriverProfile()
        p.move(to: "TX")
        XCTAssertFalse(p.prop22); XCTAssertNil(p.city); XCTAssertNil(p.payRule); XCTAssertEqual(p.vehicle.gasPrice, 3.10)
        p.vehicle.gasPrice = 2.70
        p.move(to: "WA"); XCTAssertEqual(p.vehicle.gasPrice, 2.70, "the driver's own price stays"); XCTAssertNil(p.payRule)
        p.city = Region.seattle; XCTAssertEqual(p.payRule, .seattle)
        XCTAssertEqual(Region.seattleMinimum(minutes: 20, miles: 4, at: day(2026, 12, 30)), 12.6, accuracy: 0.001)
        XCTAssertEqual(Region.seattleMinimum(minutes: 3, miles: 0.5, at: day(2027, 1, 2)), 5.54, accuracy: 0.001)
        let o = Offer(platform: .uberEats, pay: 15, minutes: 20, miles: 4, seenAt: day(2026, 12, 30))
        XCTAssertTrue(ValueModel().decide(o, profile: p, context: nil).reasons.contains("Seattle minimum: about $12.60 before tips"))
        XCTAssertEqual(ValueModel().decide(o, profile: p, context: MarketContext(opportunityPerHour: 15)).prop22Floor, nil)
        p.move(to: "NY"); p.city = Region.newYorkCity; XCTAssertEqual(p.payRule, .newYorkCity)
        p.move(to: "CA"); XCTAssertEqual(p.payRule, .prop22)
        // A profile saved before there were states still opens.
        let old = try JSONDecoder().decode(DriverProfile.self, from: JSONEncoder().encode(DriverProfile()))
        XCTAssertNil(old.state); XCTAssertTrue(old.prop22)
    }
}

final class InsightsTests: XCTestCase {
    private let t = Date(timeIntervalSince1970: 1_800_000_000)
    private func at(_ minutes: Double) -> Date { t.addingTimeInterval(minutes * 60) }
    private func trip(_ end: Double, _ real: Double, shown: Double?, _ store: String, pay: Double = 10) -> Delivery {
        var d = Delivery(platform: .uberEats, completedAt: at(end), engagedMinutes: real, engagedMiles: 4, base: pay - 4, tip: 4, store: store)
        d.shownMinutes = shown
        return d
    }

    func testStoreMemoryFollowsTheLastOrders() throws {
        var l = Ledger()
        for i in 0..<6 { l.append(.delivered(trip(Double(i) * 100, 20, shown: 20, "Maple Bakery"))) }
        for i in 0..<4 { l.append(.delivered(trip(700 + Double(i) * 100, 34, shown: 20, i % 2 == 0 ? "Taco Barn (Oak St)" : "Taco Barn"))) }
        let s = l.stores(costPerMile: 0.25, now: at(2000))
        XCTAssertEqual(s.map(\.name), ["Maple Bakery", "Taco Barn"]); XCTAssertNil(s[0].note)
        XCTAssertEqual(s[1].note, "Taco Barn: last 4 took about 14 min longer")
        XCTAssertTrue(OfferParser.isPanelText(try XCTUnwrap(s[1].note), fromTop: 0.15))
        var slow = MarketContext(opportunityPerHour: 20); s[1].apply(to: &slow)
        XCTAssertGreaterThan(slow.storeWaitMinutes, 5); XCTAssertLessThan(slow.storeWaitMinutes, 14, "the usual pace is not counted twice")
        let o = Offer(platform: .uberEats, pay: 9, minutes: 20, miles: 4, store: "Taco Barn", seenAt: t)
        let m = ValueModel()
        let with = m.verdict(o, profile: DriverProfile(), context: slow), without = m.verdict(o, profile: DriverProfile(), context: MarketContext(opportunityPerHour: 20))
        XCTAssertLessThan(with.value, without.value); XCTAssertEqual(with.reasons.first, s[1].note)
        // The store gets faster: five quick orders later it is forgiven.
        for i in 0..<5 { l.append(.delivered(trip(1200 + Double(i) * 100, 21, shown: 20, "Taco Barn"))) }
        XCTAssertNil(try XCTUnwrap(l.stores(costPerMile: 0.25, now: at(2000)).first { $0.name == "Taco Barn" }).note)
        XCTAssertTrue(l.stores(costPerMile: 0.25, now: at(200_000)).isEmpty, "long ago")
    }

    func testLastShift() throws {
        var l = Ledger()
        XCTAssertNil(l.lastShift(costPerMile: 0.25, now: t))
        l.append(.online(platforms: [.uberEats], at: at(0))); l.append(.offline(at: at(60)))
        // Ten hours later, with a break of 30 minutes in between.
        l.append(.online(platforms: [.uberEats], at: at(660))); l.append(.offline(at: at(720)))
        l.append(.online(platforms: [.uberEats], at: at(750))); XCTAssertTrue(l.isOnline)
        l.append(.offline(at: at(840))); XCTAssertFalse(l.isOnline)
        l.append(.delivered(trip(30, 20, shown: nil, "Maple Bakery")))
        l.append(.delivered(trip(700, 30, shown: nil, "Maple Bakery", pay: 21))); l.append(.delivered(trip(850, 40, shown: nil, "Taco Barn", pay: 26)))
        l.append(.delivered(Delivery(platform: .amazonFlex, completedAt: at(800), engagedMinutes: 180, engagedMiles: 0, base: 80, tip: 0)))
        let s = try XCTUnwrap(l.lastShift(costPerMile: 0.25, now: at(900)))
        XCTAssertEqual(s.hours, 3, accuracy: 0.001); XCTAssertEqual(s.orders, 2); XCTAssertEqual(s.pay, 47); XCTAssertEqual(s.keep, 45)
        XCTAssertEqual(try XCTUnwrap(s.perHour), 15, accuracy: 0.001); XCTAssertEqual(s.waitingMinutes, 110, accuracy: 0.001)
    }
}
