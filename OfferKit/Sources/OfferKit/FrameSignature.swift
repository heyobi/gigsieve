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
    public static func sample(luma base: UnsafePointer<UInt8>, width: Int, height: Int, bytesPerRow: Int, pixelStride: Int = 1) -> FrameSignature {
        var out = [UInt8](repeating: 0, count: Self.width * Self.height)
        for y in 0..<Self.height {
            let sy = min(height - 1, (y * height + height / 2) / Self.height)
            let row = base + sy * bytesPerRow
            for x in 0..<Self.width {
                let sx = min(width - 1, (x * width + width / 2) / Self.width)
                out[y * Self.width + x] = row[sx * pixelStride]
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

    /// How much of the lower half is made of rows in one flat tone, as on a card or a list. A map has hardly any
    /// (0…0.11 on real screens, cards 0.33 and more), so an offer card shows itself without any text being read.
    public var flatShare: Double {
        Double(tones.filter(\.flat).count) / Double(tones.count)
    }

    /// The middle tone of each row of the lower half, and whether the row is all in that tone.
    private var tones: [(tone: Int, flat: Bool)] {
        let columns = 4..<60
        return (58..<122).map { y in
            let row = luma[(y * Self.width + columns.lowerBound)..<(y * Self.width + columns.upperBound)]
            let middle = Int(row.sorted()[columns.count / 2])
            return (middle, row.filter { abs(Int($0) - middle) <= 4 }.count * 5 >= columns.count * 4)
        }
    }

    /// How much of the lower half turned into rows of one flat tone that were of another tone before. A dark map with few
    /// streets is flat itself (up to 0.76), so there a card shows only by its tone. Moving the map does not change that.
    public func freshShare(over other: FrameSignature) -> Double {
        let now = tones
        return Double(zip(now, other.tones).filter { $0.flat && abs($0.tone - $1.tone) > 8 }.count) / Double(now.count)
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
    /// Between two reads of text, unless a card has just come up.
    public var minInterval: TimeInterval
    /// Between two looks at the thumbnail, which cost next to nothing. Nil: the same.
    public var lookInterval: TimeInterval?
    public var threshold: Double
    /// The last look saw a change but it was too early to read it: the frame must be looked at again.
    public private(set) var withheld = false
    private var lastRead: Date = .distantPast
    private var last: FrameSignature?
    private var lastCheck: Date = .distantPast
    private var again = false

    public init(minInterval: TimeInterval = 0.6, threshold: Double = 0.02) {
        self.minInterval = minInterval; self.threshold = threshold
    }

    /// True when enough time passed (cheap) — call before building a signature.
    public func wantsFrame(at now: Date) -> Bool { now.timeIntervalSince(lastCheck) >= (lookInterval ?? minInterval) }

    /// The last read may have caught a card that was still being drawn: read the whole screen once it has moved at all.
    public mutating func lookAgain() { again = true }

    /// When the next look is due.
    public var nextLook: Date { lastCheck.addingTimeInterval(lookInterval ?? minInterval) }

    /// Returns the changed band (or the full frame on the first call) when OCR should run.
    public mutating func check(_ sig: FrameSignature, at now: Date) -> ClosedRange<Double>? {
        lastCheck = now
        withheld = false
        guard let prev = last else { last = sig; lastRead = now; return 0...1 }
        let d = sig.difference(prev)
        if again, d >= 0.001 { again = false; last = sig; lastRead = now; return 0...1 }
        guard d >= threshold else { return nil }
        let flat = sig.flatShare
        // A card came up over the map: read it now, however warm the phone is and however long nothing happened.
        if flat >= 0.25, flat - prev.flatShare >= 0.12 || sig.freshShare(over: prev) >= 0.25 {
            last = sig
            lastRead = now
            return max(sig.changedBand(from: prev)?.lowerBound ?? 0, 0.35)...1
        }
        // Another card in the place of the last one looks just as flat.
        let wait = flat >= 0.25 ? min(minInterval, 1.5) : minInterval
        guard now.timeIntervalSince(lastRead) >= wait - 0.01 else { withheld = true; return nil }
        last = sig
        lastRead = now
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
        // A card that comes up is read at once in any case (`ChangeGate`), so a long stretch of map needs few reads.
        return misses >= 40 ? base * 3 : misses >= 10 ? base * 2 : base
    }

    /// Between two looks at the thumbnail: this is what decides how soon a new card is seen.
    public static func look(lowPower: Bool, heat: Heat) -> TimeInterval {
        switch heat {
        case .tooHot: return 1
        case .hot: return 0.6
        case .cool, .warm: return lowPower ? 0.5 : 0.3
        }
    }
}
