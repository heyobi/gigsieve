#if canImport(Vision) && canImport(CoreText)
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import OfferKit

/// Renders every synthetic card to a full phone screen, reads it with Vision, parses it and checks the numbers.
/// Set OCR_ARTIFACTS=<dir> to also save each screen as PNG with the recognised text (CI uploads them).
final class OCRGoldenTests: XCTestCase {
    func testDrawnFlexListReads() throws {
        for fast in [false, true] {
            let lines = try TextReader.lines(in: XCTUnwrap(CardRenderer.screen(SampleCard.flexList)), fast: fast)
            print("flex list, fast=\(fast): \(lines)")
            XCTAssertEqual(AppSense.platform(lines.map { $0.lowercased() }), .amazonFlex, "\(lines)")
            XCTAssertEqual(BlockReader.verdicts(BlockReader.blocks(lines), profile: DriverProfile()), [.skip, .skip, .take], "\(lines)")
        }
    }

    func testAccurateOCRReadsEveryCard() throws {
        try run(fast: false, requireAll: true)
    }

    /// The broadcast extension uses fast OCR to stay under its memory limit. Pay must still be right.
    func testFastOCRReadsPay() throws {
        try run(fast: true, requireAll: false)
    }

    func run(fast: Bool, requireAll: Bool) throws {
        let parser = OfferParser()
        var payOK = 0
        var report = ""
        for (i, card) in SampleCard.all.enumerated() {
            let img = try XCTUnwrap(CardRenderer.screen(card, seed: i * 37))
            let lines = try TextReader.lines(in: img, fast: fast)
            let parsed = parser.parse(lines: lines, platform: card.platform, now: SampleCard.referenceNow)
            report += "## \(card.id) (\(fast ? "fast" : "accurate"))\n" + lines.joined(separator: "\n") + "\n\n"
            save(img, name: "\(card.id).png")
            if let o = parsed?.offer, abs(o.pay - card.expected.pay) < 0.001 { payOK += 1 }
            if requireAll {
                let o = try XCTUnwrap(parsed?.offer, "\(card.id): not parsed from \(lines)")
                let e = card.expected
                XCTAssertEqual(o.pay, e.pay, accuracy: 0.001, card.id)
                XCTAssertEqual(o.includesTip, e.includesTip, card.id)
                XCTAssertEqual(o.minutes, e.minutes, card.id)
                if let m = e.miles { XCTAssertEqual(o.miles ?? -1, m, accuracy: 0.02, card.id) }
                if let d = e.deliverByMinutes { XCTAssertEqual(o.deliverByMinutes ?? -1, d, accuracy: 0.5, card.id) }
                XCTAssertEqual(o.stops, e.stops, card.id)
            }
        }
        saveText(report, name: fast ? "ocr-fast.txt" : "ocr-accurate.txt")
        print("OCR \(fast ? "fast" : "accurate"): pay correct on \(payOK)/\(SampleCard.all.count) cards")
        XCTAssertGreaterThanOrEqual(payOK, requireAll ? SampleCard.all.count : SampleCard.all.count - 1)
    }

    func testFrameGateSeesTheCardArrive() throws {
        let empty = try XCTUnwrap(CardRenderer.screen(nil))
        let withCard = try XCTUnwrap(CardRenderer.screen(SampleCard.all[0]))
        let a = try XCTUnwrap(FrameSignature.from(empty)), b = try XCTUnwrap(FrameSignature.from(withCard))
        XCTAssertEqual(a.difference(a), 0)
        var gate = ChangeGate()
        let t0 = Date()
        XCTAssertEqual(gate.check(a, at: t0), 0...1)                       // first frame: read everything
        XCTAssertNil(gate.check(a, at: t0.addingTimeInterval(1)))          // nothing changed: no OCR
        let band = try XCTUnwrap(gate.check(b, at: t0.addingTimeInterval(2)))
        XCTAssertGreaterThan(band.lowerBound, 0.4)                         // the card is in the lower part
        XCTAssertGreaterThan(band.upperBound, 0.9)
        // Reading only the changed band still finds the offer.
        let lines = try TextReader.lines(in: withCard, band: band)
        XCTAssertNotNil(OfferParser().parse(lines: lines, platform: .uberEats))
    }

    private var outDir: URL? {
        ProcessInfo.processInfo.environment["OCR_ARTIFACTS"].map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    private func save(_ img: CGImage, name: String) {
        guard let dir = outDir else { return }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        guard let dest = CGImageDestinationCreateWithURL(dir.appendingPathComponent(name) as CFURL,
                                                         UTType.png.identifier as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(dest, img, nil)
        CGImageDestinationFinalize(dest)
    }

    private func saveText(_ s: String, name: String) {
        guard let dir = outDir else { return }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? s.write(to: dir.appendingPathComponent(name), atomically: true, encoding: .utf8)
    }
}
#endif
