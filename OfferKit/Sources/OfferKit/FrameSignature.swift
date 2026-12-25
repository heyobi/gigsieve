import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// A tiny 64×128 grey thumbnail of a screen frame. The watcher compares it with the last one and runs OCR
/// only when the screen really changed, which keeps the phone cool (1–2 checks a second, OCR a few times a minute).
public struct FrameSignature: Equatable, Sendable {
    public static let width = 64
    public static let height = 128
    public var luma: [UInt8]

    public init(luma: [UInt8]) {
        precondition(luma.count == Self.width * Self.height)
        self.luma = luma
    }

    /// Samples a full-resolution luma plane (e.g. plane 0 of a 420f pixel buffer) by nearest pixel.
    public static func sample(luma base: UnsafePointer<UInt8>, width: Int, height: Int, bytesPerRow: Int) -> FrameSignature {
        var out = [UInt8](repeating: 0, count: Self.width * Self.height)
        for y in 0..<Self.height {
            let sy = min(height - 1, (y * height + height / 2) / Self.height)
            let row = base + sy * bytesPerRow
            for x in 0..<Self.width {
                let sx = min(width - 1, (x * width + width / 2) / Self.width)
                out[y * Self.width + x] = row[sx]
            }
        }
        return FrameSignature(luma: out)
    }

    /// Mean absolute difference, 0 (same) … 1 (inverted).
    public func difference(_ other: FrameSignature) -> Double {
        var sum = 0
        for i in 0..<luma.count { sum += abs(Int(luma[i]) - Int(other.luma[i])) }
        return Double(sum) / Double(luma.count * 255)
    }

    /// Rows (0…1 from the top) whose content changed: used to crop OCR to the region that moved (the offer card).
    public func changedBand(from other: FrameSignature, threshold: Int = 24) -> ClosedRange<Double>? {
        var first: Int?, last: Int?
        for y in 0..<Self.height {
            var rowDiff = 0
            for x in 0..<Self.width { rowDiff += abs(Int(luma[y * Self.width + x]) - Int(other.luma[y * Self.width + x])) }
            if rowDiff / Self.width > threshold { if first == nil { first = y }; last = y }
        }
        guard let f = first, let l = last else { return nil }
        return Double(f) / Double(Self.height)...Double(l + 1) / Double(Self.height)
    }

    #if canImport(CoreGraphics)
    public static func from(_ image: CGImage) -> FrameSignature? {
        var out = [UInt8](repeating: 0, count: width * height)
        let ok: Bool = out.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            ctx.interpolationQuality = .low
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return ok ? FrameSignature(luma: out) : nil
    }
    #endif
}

/// Decides when a frame is worth reading. Compares with the last frame that was read, not with the last one looked at:
/// a card that comes up in small steps would otherwise never count as a change.
public struct ChangeGate: Sendable {
    public var minInterval: TimeInterval
    public var threshold: Double
    private var last: FrameSignature?
    private var lastCheck: Date = .distantPast
    private var again = false

    public init(minInterval: TimeInterval = 0.6, threshold: Double = 0.02) {
        self.minInterval = minInterval; self.threshold = threshold
    }

    /// True when enough time passed (cheap) — call before building a signature.
    public func wantsFrame(at now: Date) -> Bool { now.timeIntervalSince(lastCheck) >= minInterval }

    /// The last read may have caught a card that was still being drawn: read the whole screen once it has moved at all.
    public mutating func lookAgain() { again = true }

    /// When the next look is due.
    public var nextLook: Date { lastCheck.addingTimeInterval(minInterval) }

    /// Returns the changed band (or the full frame on the first call) when OCR should run.
    public mutating func check(_ sig: FrameSignature, at now: Date) -> ClosedRange<Double>? {
        lastCheck = now
        guard let prev = last else { last = sig; return 0...1 }
        let d = sig.difference(prev)
        if again, d >= 0.001 { again = false; last = sig; return 0...1 }
        guard d >= threshold else { return nil }
        last = sig
        return sig.changedBand(from: prev) ?? (0...1)
    }
}

/// How long to wait between two looks at the screen. Reading text is what warms the phone and drains it, so heat always
/// comes first: a slow answer is better than a hot phone in a car.
public enum ReadingPace {
    public enum Heat: Sendable { case cool, warm, hot, tooHot }

    /// - Parameters:
    ///   - list: a list of blocks or earnings is open, where rows change or scroll by quickly.
    ///   - misses: looks in a row without anything of interest, such as a moving map.
    public static func interval(base: TimeInterval, list: Bool, misses: Int, lowPower: Bool, heat: Heat) -> TimeInterval {
        switch heat {
        case .tooHot: return 6
        case .hot: return list ? 1.5 : 3
        case .cool, .warm: break
        }
        let saving = lowPower || heat == .warm
        if list { return saving ? 0.9 : 0.5 }
        if saving { return 2 }
        // An offer card stays for ten seconds or more, so a long stretch of map can be looked at less often.
        return misses >= 40 ? base * 2.2 : misses >= 10 ? base * 1.6 : base
    }
}
