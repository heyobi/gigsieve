#if canImport(Vision)
import CoreGraphics
import CoreVideo
import Foundation
import ImageIO
import Vision

/// On-device OCR with Apple's Vision framework. Returns lines top to bottom. Nothing leaves the phone.
public enum TextReader {
    /// - Parameters:
    ///   - fast: `.fast` recognition (lighter, used in the 50 MB broadcast extension); otherwise `.accurate`.
    ///   - band: vertical part of the frame to read, 0 = top … 1 = bottom (from `FrameSignature.changedBand`).
    public static func lines(in image: CGImage, fast: Bool = false, band: ClosedRange<Double> = 0...1) throws -> [String] {
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        return try run(handler, fast: fast, band: band)
    }

    public static func lines(in buffer: CVPixelBuffer, orientation: CGImagePropertyOrientation = .up, fast: Bool = true,
                             band: ClosedRange<Double> = 0...1) throws -> [String] {
        let handler = VNImageRequestHandler(cvPixelBuffer: buffer, orientation: orientation, options: [:])
        return try run(handler, fast: fast, band: band)
    }

    /// Accurate recognition needs the Neural Engine/GPU; where it is missing (virtual Macs in CI, some low-memory
    /// moments) Vision throws, and we fall back to fast recognition instead of losing the offer.
    private static func run(_ handler: VNImageRequestHandler, fast: Bool, band: ClosedRange<Double>) throws -> [String] {
        if fast { return try recognize(handler, fast: true, band: band) }
        do { return try recognize(handler, fast: false, band: band) } catch {
            return try recognize(handler, fast: true, band: band)
        }
    }

    private static func recognize(_ handler: VNImageRequestHandler, fast: Bool, band: ClosedRange<Double>) throws -> [String] {
        let req = VNRecognizeTextRequest()
        req.recognitionLevel = fast ? .fast : .accurate
        req.usesLanguageCorrection = false
        req.recognitionLanguages = ["en-US"]
        // Vision's region of interest is normalised with the origin at the bottom left.
        let lo = max(0, min(1, 1 - band.upperBound)), hi = max(0, min(1, 1 - band.lowerBound))
        if hi - lo < 0.999 { req.regionOfInterest = CGRect(x: 0, y: lo, width: 1, height: max(0.05, hi - lo)) }
        try handler.perform([req])
        let obs = (req.results ?? []).sorted {
            abs($0.boundingBox.midY - $1.boundingBox.midY) > 0.01 ? $0.boundingBox.midY > $1.boundingBox.midY
                : $0.boundingBox.minX < $1.boundingBox.minX
        }
        return obs.compactMap { o in
            guard let text = o.topCandidates(1).first?.string else { return nil }
            // Boxes are relative to the region that was read; turn them back into the whole screen.
            let fromTop = 1 - (lo + o.boundingBox.midY * (hi - lo))
            return isStatusArea(fromTop) || OfferParser.isPanelText(text, fromTop: fromTop) || isEarningsBadge(text, fromTop: fromTop) ? nil : text
        }
    }

    /// Status bar and Dynamic Island: our own verdict opens there and must not be read back as part of the page.
    static func isStatusArea(_ fromTop: Double) -> Bool { fromTop < 0.12 }

    /// Driver apps show today's earnings as a big amount at the very top of the map. It is never the offer.
    static func isEarningsBadge(_ text: String, fromTop: Double) -> Bool {
        fromTop < 0.14 && OfferParser.isMostlyMoney(text) && !OfferParser.money(in: text).isEmpty
    }
}
#endif
