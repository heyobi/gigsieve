import XCTest
@testable import OfferKit

/// A driver's report: sometimes no answer or a late one. Everything here is made up.
final class FastCardTests: XCTestCase {
    private let t = Date(timeIntervalSince1970: 1_800_000_000)

    private func map(_ shift: Int) -> [UInt8] {
        (0..<FrameSignature.width * FrameSignature.height).map { i in
            let x = i % FrameSignature.width, y = i / FrameSignature.width
            return UInt8(60 + ((x + shift) * 7 + y * 5 + ((x + shift) / 5) * (y / 7) * 11) % 90)
        }
    }
    private func card(over l: [UInt8], tone: UInt8 = 28) -> FrameSignature {
        var l = l
        for y in 64..<122 { for x in 0..<FrameSignature.width { l[y * FrameSignature.width + x] = y % 3 == 0 && x > 6 && x < 34 ? 220 : tone } }
        return FrameSignature(luma: l)
    }

    func testCardIsToldFromMapWithoutReading() {
        XCTAssertLessThan(FrameSignature(luma: map(0)).flatShare, 0.12)
        XCTAssertGreaterThan(card(over: map(0)).flatShare, 0.3)
        XCTAssertGreaterThan(card(over: map(0), tone: 252).flatShare, 0.3, "light mode")
    }

    func testCardIsReadAtOnceOnAHotPhone() {
        var g = ChangeGate(minInterval: 6)
        g.lookInterval = 0.3
        XCTAssertNotNil(g.check(FrameSignature(luma: map(0)), at: t))
        XCTAssertNil(g.check(FrameSignature(luma: map(9)), at: t + 0.3), "a moving map has to wait")
        XCTAssertTrue(g.withheld, "and must not be forgotten")
        let band = g.check(card(over: map(20)), at: t + 0.6)
        XCTAssertEqual(band?.upperBound, 1)
        XCTAssertGreaterThanOrEqual(band?.lowerBound ?? 0, 0.35)
        XCTAssertNil(g.check(card(over: map(20)), at: t + 0.9), "once is enough")
        XCTAssertNotNil(g.check(FrameSignature(luma: map(40)), at: t + 7))
    }

    /// A dark map with few streets is almost as flat as a card.
    func testCardOverAPlainDarkMap() {
        func plain(_ shift: Int) -> [UInt8] {
            (0..<FrameSignature.width * FrameSignature.height).map { i in
                let x = i % FrameSignature.width, y = i / FrameSignature.width
                return (x + shift) % 16 == 0 || (y + shift) % 14 == 0 ? 38 : 64
            }
        }
        let bare = FrameSignature(luma: plain(0)), moved = FrameSignature(luma: plain(5)), up = card(over: plain(5))
        XCTAssertGreaterThan(bare.flatShare, 0.6)
        XCTAssertLessThan(moved.freshShare(over: bare), 0.25)
        XCTAssertGreaterThan(up.freshShare(over: bare), 0.25)
        var g = ChangeGate(minInterval: 6)
        g.lookInterval = 0.3
        XCTAssertNotNil(g.check(bare, at: t))
        XCTAssertNotNil(g.check(up, at: t + 0.3))
    }

    func testStorePickupWithoutAnAcceptButton() throws {
        let page = ["OAK AVE", "Store pickup", "$6.35", "19 mins (3.8 mi) total", "1450 N Example Blvd, North", "Springfield, CA 90000-1234, USA",
                    "4.92", "Verified", "Cedar Ave & N Elm Dr, Springfield", "I'm interested"]
        for button in ["I'm interested", "I’m interested", "l'm interested", "Im interested"] {
            let r = try XCTUnwrap(OfferParser().parse(lines: page.dropLast() + [button], platform: .other), button)
            XCTAssertTrue(r.hasButton, button)
            XCTAssertGreaterThanOrEqual(r.confidence, 0.6)
            XCTAssertEqual(r.offer.pay, 6.35); XCTAssertEqual(r.offer.minutes, 19); XCTAssertEqual(r.offer.miles, 3.8)
            XCTAssertNil(r.offer.store)
        }
        XCTAssertTrue(OfferParser.hintsAtCard(page))
        XCTAssertTrue(AppSense.isOrderCard(page))
        XCTAssertEqual(AppSense.platform(page.map { $0.lowercased() }), .uberEats)
        XCTAssertEqual(Areas.dropOff(page), "Cedar Ave & N Elm Dr, Springfield")
        XCTAssertFalse(OfferParser.isButton("are you interested in more trips?"))
    }

    func testShopCardWhoseButtonWasNotRead() throws {
        let page = ["W OAK BLVD", "Shop & Deliver", "Exclusive", "$6", "28 min • 3.1 mi", "Includes expected tip", "1 item (2 units)",
                    "Corner Drugs (2100 Example Boulevard)", "S Cedar Ave & Elm St, Springfield"]
        for p in [page, page + ["Accept"]] {
            let r = try XCTUnwrap(OfferParser().parse(lines: p, platform: .other))
            XCTAssertTrue(r.hasButton)
            XCTAssertEqual(r.offer.pay, 6); XCTAssertEqual(r.offer.minutes, 28); XCTAssertEqual(r.offer.isShop, true); XCTAssertEqual(r.offer.items, 1)
            XCTAssertEqual(r.offer.store, "Corner Drugs")
        }
    }

    func testLooksStayCheapButFrequent() {
        XCTAssertLessThanOrEqual(ReadingPace.look(lowPower: false, heat: .warm), 0.3)
        XCTAssertLessThanOrEqual(ReadingPace.look(lowPower: true, heat: .tooHot), 1)
    }

    // MARK: the map

    func testDropOffAddress() {
        XCTAssertEqual(Areas.dropOff(["Oak Hill Rd", "$9.00", "20 min • 3 mi", "Green Fork (9th St & Pine)", "14th St & Cedar St, Springfield", "Accept"]), "14th St & Cedar St, Springfield")
        XCTAssertNil(Areas.dropOff(["Oak St & Elm St", "$9.00", "20 min • 3 mi", "Green Fork (9th St & Pine)", "Accept"]))
    }

    func testAQuietEndCountsAgainstAnOrder() {
        var p = DriverProfile()
        p.goal = .balanced
        var o = Offer(platform: .uberEats, pay: 8.4, includesTip: true, minutes: 20, miles: 3)
        XCTAssertEqual(ValueModel().decide(o, profile: p, context: nil).kind, .take)
        o.facts = .init(foodNearby: 1)
        let quiet = ValueModel().decide(o, profile: p, context: nil)
        XCTAssertNotEqual(quiet.kind, .take)
        XCTAssertTrue(quiet.reasons[0].contains("quiet"))
        o.facts = .init(foodNearby: 20)
        XCTAssertEqual(ValueModel().decide(o, profile: p, context: nil).kind, .take)
    }

    func testTheWayToTheStation() {
        let p = DriverProfile()
        var o = Offer(platform: .amazonFlex, pay: 90, minutes: 180)
        XCTAssertEqual(ValueModel().decide(o, profile: p, context: nil).kind, .take)
        o.facts = .init(travel: 35, lateBy: 15)
        let late = ValueModel().decide(o, profile: p, context: nil)
        XCTAssertEqual(late.kind, .skip)
        XCTAssertEqual(late.reasons[0], "35 minutes away: you would be 15 late")
        o.facts = .init(travel: 35, lateBy: 3)
        XCTAssertEqual(ValueModel().decide(o, profile: p, context: nil).kind, .close)
        o.facts = .init(travel: 35, lateBy: -10)
        XCTAssertEqual(ValueModel().decide(o, profile: p, context: nil).kind, .take)
        o.facts = .init(travel: 150)
        XCTAssertEqual(ValueModel().decide(o, profile: p, context: nil).kind, .skip, "too far for the pay")
    }

    func testWhenABlockStarts() throws {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let now = c.date(from: DateComponents(year: 2026, month: 12, day: 30, hour: 9))!
        let page = ["Offer details", "Northtown CA (NXT1) - Same-Day", "100 Example Street, Northtown, CA, US, 90000", "Friday, 1/8",
                    "13:45 - 14:45 • (1 hr)", "$28.00 + tips", "Decline", "Schedule"]
        let b = try XCTUnwrap(BlockReader.blocks(page).first)
        XCTAssertEqual(BlockReader.start(b, in: page, now: now, calendar: c), c.date(from: DateComponents(year: 2027, month: 1, day: 8, hour: 13, minute: 45)))
        XCTAssertNil(BlockReader.start(b, in: page.filter { $0 != "Friday, 1/8" }, now: now, calendar: c), "no date, no claim")
        XCTAssertEqual(BlockReader.address(page), "100 Example Street, Northtown, CA, US, 90000")
        XCTAssertEqual(BlockReader.stationCode(b.place), "NXT1")
        let noon = Block(pay: 60, minutes: 210, window: "11:00 - 2:30 PM")
        XCTAssertEqual(BlockReader.start(noon, in: ["Today", "11:00 - 2:30 PM"], now: now, calendar: c), c.date(from: DateComponents(year: 2026, month: 12, day: 30, hour: 11)))
    }
}
