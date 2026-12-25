import XCTest
@testable import OfferKit

/// Ways an offer could pass unseen.
final class MissedCardTests: XCTestCase {
    private let t = Date(timeIntervalSince1970: 1_800_000_000)
    private func screen(_ rows: [ClosedRange<Int>: UInt8]) -> FrameSignature {
        var l = [UInt8](repeating: 60, count: FrameSignature.width * FrameSignature.height)
        for (r, v) in rows { for y in r { for x in 0..<FrameSignature.width { l[y * FrameSignature.width + x] = v } } }
        return FrameSignature(luma: l)
    }

    func testCardThatWasReadWhileStillBeingDrawn() {
        let map = screen([:]), half = screen([70...120: 28]), done = screen([70...110: 28, 111...116: 120, 117...120: 28])
        XCTAssertLessThan(done.difference(half), 0.02, "the button alone is a small change")
        var g = ChangeGate(minInterval: 1)
        XCTAssertNotNil(g.check(map, at: t)); XCTAssertNotNil(g.check(half, at: t + 1))
        var asked = g
        XCTAssertNil(g.check(done, at: t + 2), "this is how it was missed")
        asked.lookAgain()
        XCTAssertNil(asked.check(half, at: t + 2), "nothing new to read yet")
        XCTAssertEqual(asked.check(done, at: t + 3), 0...1)
        XCTAssertNil(asked.check(done, at: t + 4))
    }

    func testSmallStepsAddUp() {
        var g = ChangeGate(minInterval: 1)
        XCTAssertNotNil(g.check(screen([:]), at: t))
        var read = 0
        for i in 1...10 { if g.check(screen([0...127: UInt8(60 + i * 3)]), at: t + Double(i)) != nil { read += 1 } }
        XCTAssertGreaterThanOrEqual(read, 3)
    }

    func testHints() {
        for l in [["Shop & Deliver", "Exclusive"], ["$11.40", "24 min • 1.8 mi"], ["Accept"], ["Includes expected tip"]] { XCTAssertTrue(OfferParser.hintsAtCard(l), "\(l)") }
        for l in [["You've arrived", "Maple Bakery", "Pick up 1 order", "Verify"], ["12 min", "Oak St"], ["Trip details", "$11.40", "24 min"]] { XCTAssertFalse(OfferParser.hintsAtCard(l), "\(l)") }
    }

    func testSameOfferComingBack() {
        let o = Offer(platform: .uberEats, pay: 8.4, minutes: 18, miles: 4)
        var f = RepeatFilter()
        XCTAssertTrue(f.isNew(o, at: t)); f.gone(at: t + 5); XCTAssertFalse(f.isNew(o, at: t + 6), "one bad read")
        f.gone(at: t + 20); XCTAssertTrue(f.isNew(o, at: t + 30))
    }
}
