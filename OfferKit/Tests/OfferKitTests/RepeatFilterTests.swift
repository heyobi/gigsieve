import XCTest
@testable import OfferKit

final class RepeatFilterTests: XCTestCase {
    func testSameCardIsAnnouncedOnceButNextOfferAlways() {
        var f = RepeatFilter(window: 90)
        let t = Date(timeIntervalSince1970: 1_800_000_055) // the minute changes while the card is up
        let a = Offer(platform: .uberEats, pay: 8.4, includesTip: true, minutes: 18, miles: 4)
        let b = Offer(platform: .uberEats, pay: 9.1, includesTip: true, minutes: 20, miles: 5)
        XCTAssertTrue(f.isNew(a, at: t))
        XCTAssertFalse(f.isNew(a, at: t.addingTimeInterval(10)))
        XCTAssertFalse(f.isNew(a, at: t.addingTimeInterval(80)))
        XCTAssertTrue(f.isNew(b, at: t.addingTimeInterval(85)))
        XCTAssertFalse(f.isNew(b, at: t.addingTimeInterval(86)))
        XCTAssertTrue(f.isNew(b, at: t.addingTimeInterval(300)), "same pay much later is another offer")
    }
}
