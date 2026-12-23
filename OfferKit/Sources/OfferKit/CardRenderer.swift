#if canImport(CoreText)
import CoreGraphics
import CoreText
import Foundation

/// Draws a synthetic phone screen: a plain night-mode map background with our own neutral offer card at the bottom.
/// CoreGraphics + CoreText only, so the same code runs in the iOS app, the simulator and macOS tests.
public enum CardRenderer {
    /// - Parameters:
    ///   - card: nil draws the empty "waiting for offers" map.
    ///   - size: pixel size (default 1179×2556, an iPhone 6.1" screen).
    public static func screen(_ card: SampleCard?, width: Int = 1179, height: Int = 2556, seed: Int = 0) -> CGImage? {
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let W = CGFloat(width), H = CGFloat(height)
        // Map in night mode (what most drivers use at night): dark blocks, slightly lighter streets.
        ctx.setFillColor(red: 0.16, green: 0.18, blue: 0.20, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: W, height: H))
        ctx.setFillColor(red: 0.27, green: 0.29, blue: 0.32, alpha: 1)
        var x = CGFloat(40 + seed % 60)
        while x < W { ctx.fill(CGRect(x: x, y: 0, width: 26, height: H)); x += 230 }
        var y = CGFloat(80 + seed % 90)
        while y < H { ctx.fill(CGRect(x: 0, y: y, width: W, height: 22)); y += 310 }
        ctx.setFillColor(red: 0.13, green: 0.27, blue: 0.20, alpha: 1)
        ctx.fill(CGRect(x: W * 0.55, y: H * 0.62, width: 260, height: 180))   // a park

        guard let card else { return ctx.makeImage() }

        // Card: white rounded panel, deep teal accent bar (our own colours).
        let lineGap: CGFloat = 28
        let contentH = card.lines.reduce(CGFloat(0)) { $0 + CGFloat($1.size) * 1.25 + lineGap }
        let cardRect = CGRect(x: 36, y: 60, width: W - 72, height: contentH + 120)
        ctx.setShadow(offset: CGSize(width: 0, height: -6), blur: 24, color: CGColor(gray: 0, alpha: 0.25))
        ctx.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        ctx.addPath(CGPath(roundedRect: cardRect, cornerWidth: 44, cornerHeight: 44, transform: nil))
        ctx.fillPath()
        ctx.setShadow(offset: .zero, blur: 0, color: nil)
        ctx.setFillColor(red: 0.07, green: 0.42, blue: 0.45, alpha: 1)
        ctx.fill(CGRect(x: cardRect.minX + 40, y: cardRect.maxY - 30, width: 140, height: 10))

        var baseline = cardRect.maxY - 60
        for line in card.lines {
            let size = CGFloat(line.size)
            baseline -= size * 1.05
            let isButton = line.text == "Accept"
            if isButton {
                let r = CGRect(x: cardRect.minX + 40, y: baseline - size * 0.45, width: cardRect.width - 80, height: size * 1.9)
                ctx.setFillColor(red: 0.07, green: 0.42, blue: 0.45, alpha: 1)
                ctx.addPath(CGPath(roundedRect: r, cornerWidth: 24, cornerHeight: 24, transform: nil))
                ctx.fillPath()
                draw(line.text, size: size, bold: true, color: CGColor(red: 1, green: 1, blue: 1, alpha: 1),
                     centeredIn: r, ctx: ctx)
                baseline -= size * 0.7
            } else {
                draw(line.text, size: size, bold: line.bold, color: CGColor(red: 0.1, green: 0.11, blue: 0.13, alpha: 1),
                     at: CGPoint(x: cardRect.minX + 56, y: baseline), ctx: ctx)
            }
            baseline -= lineGap
        }
        return ctx.makeImage()
    }

    private static func font(_ size: CGFloat, bold: Bool) -> CTFont {
        let base = CTFontCreateUIFontForLanguage(bold ? .emphasizedSystem : .system, size, nil)
            ?? CTFontCreateWithName("Helvetica" as CFString, size, nil)
        return base
    }

    private static func line(_ text: String, size: CGFloat, bold: Bool, color: CGColor) -> CTLine {
        let attrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font(size, bold: bold),
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
        ]
        return CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attrs))
    }

    private static func draw(_ text: String, size: CGFloat, bold: Bool, color: CGColor, at p: CGPoint, ctx: CGContext) {
        ctx.textPosition = p
        CTLineDraw(line(text, size: size, bold: bold, color: color), ctx)
    }

    private static func draw(_ text: String, size: CGFloat, bold: Bool, color: CGColor, centeredIn r: CGRect, ctx: CGContext) {
        let l = line(text, size: size, bold: bold, color: color)
        let w = CTLineGetTypographicBounds(l, nil, nil, nil)
        ctx.textPosition = CGPoint(x: r.midX - CGFloat(w) / 2, y: r.midY - size * 0.35)
        CTLineDraw(l, ctx)
    }
}
#endif
