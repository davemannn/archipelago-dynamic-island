// The moving name banner. The lettering is drawn once per style, then Core Animation scrolls
// the picture, so it costs almost nothing while it moves.
import AppKit
import CoreText
import SwiftUI

enum BannerStyle: String, CaseIterable, Identifiable {
    case cyber, neon, matrix, glitch, pixel, bubble, tag, sticker
    var id: String { rawValue }
    var name: String {
        switch self {
        case .cyber: return "Night City"
        case .neon: return "Neon sign"
        case .matrix: return "Code rain"
        case .bubble: return "Bubble"
        case .tag: return "Tag"
        case .sticker: return "Stickers"
        case .glitch: return "Glitch"
        case .pixel: return "8-bit"
        }
    }
}

enum BannerPaint: String, CaseIterable, Identifiable {
    case cyber, neon, candy, toxic, sunset
    var id: String { rawValue }
    var name: String { rawValue.capitalized }

    /// Top and bottom of the fill, the 3D edge, and the doodles.
    var colors: (top: CGColor, bottom: CGColor, edge: CGColor, accent: CGColor) {
        func rgb(_ hex: Int) -> CGColor {
            CGColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255,
                    blue: CGFloat(hex & 255) / 255, alpha: 1)
        }
        switch self {
        case .cyber: return (rgb(0xFCEE0A), rgb(0xFFB800), rgb(0xFF2A4D), rgb(0x00E5FF))
        case .neon: return (rgb(0x00F0FF), rgb(0x2B6BFF), rgb(0xFF1F8F), rgb(0xF9F871))
        case .candy: return (rgb(0xFFB3E1), rgb(0xFF4FA3), rgb(0x6A3BFF), rgb(0x7CF5FF))
        case .toxic: return (rgb(0xE8FF4A), rgb(0x3DDC3B), rgb(0x7A2BFF), rgb(0xFF6A2B))
        case .sunset: return (rgb(0xFFE14D), rgb(0xFF5A36), rgb(0xB0127B), rgb(0x3FE0C5))
        }
    }
    @MainActor var swatch: NSImage {
        let colors = colors
        return .swatch([colors.top, colors.bottom, colors.edge, colors.accent].compactMap(NSColor.init(cgColor:)))
    }
}

// MARK: - Drawing

enum BannerArt {
    /// The same text always gets the same wobble, drips and splatter.
    private struct Dice {
        var state: UInt64
        init(_ text: String) { state = text.unicodeScalars.reduce(5381) { $0 &* 33 &+ UInt64($1.value) } | 1 }
        mutating func roll(_ low: CGFloat, _ high: CGFloat) -> CGFloat {
            state ^= state << 13; state ^= state >> 7; state ^= state << 17
            return low + (high - low) * CGFloat(state % 1000) / 999
        }
    }

    private struct Letter { let text: String; let path: CGPath?; let advance: CGFloat }

    static func leet(_ text: String) -> String {
        let swaps: [Character: Character] = ["a": "4", "e": "3", "i": "1", "o": "0", "s": "5", "t": "7"]
        return String(text.map { swaps[Character($0.lowercased())] ?? $0 })
    }

    // The last few pictures, so opening the banner again draws nothing.
    @MainActor private static var recent: [(key: String, tile: CGImage)] = []

    @MainActor static func cached(_ text: String, _ style: BannerStyle, _ paint: BannerPaint, height: CGFloat) -> CGImage? {
        let key = "\(text)|\(style.rawValue)|\(paint.rawValue)|\(height)"
        if let hit = recent.first(where: { $0.key == key }) { return hit.tile }
        guard let tile = tile(text, style, paint, height: height) else { return nil }
        recent.append((key, tile))
        if recent.count > 4 { recent.removeFirst() }
        return tile
    }

    /// Draws what the islands need next, away from any animation.
    @MainActor static func prepare() {
        let prefs = Prefs.shared
        for height in [IslandView.bannerHeight, 30] {
            _ = cached(prefs.bannerShown, BannerStyle(rawValue: prefs.bannerStyle) ?? .bubble,
                       BannerPaint(rawValue: prefs.bannerPaint) ?? .neon, height: height)
        }
    }

    /// One repeat of the banner, as wide as it needs to be.
    static func tile(_ text: String, _ style: BannerStyle, _ paint: BannerPaint,
                     height: CGFloat, scale: CGFloat = 2) -> CGImage? {
        let text = String(text.prefix(60))
        var dice = Dice(text + style.rawValue)
        let fontNames: [String]
        let size: CGFloat, tightness: CGFloat
        var shown = text
        switch style {
        case .cyber: fontNames = ["AvenirNextCondensed-Heavy"]; size = 0.78; tightness = 1.12; shown = text.uppercased()
        case .neon: fontNames = ["ArialRoundedMTBold"]; size = 0.70; tightness = 1.1
        case .matrix: fontNames = ["Menlo-Bold"]; size = 0.62; tightness = 1; shown = "~$ " + text
        case .bubble: fontNames = ["ArialRoundedMTBold"]; size = 0.74; tightness = 0.93
        case .tag: fontNames = ["MarkerFelt-Wide"]; size = 0.78; tightness = 1.05
        case .sticker:
            fontNames = ["Impact", "Phosphate-Solid", "Menlo-Bold", "ChalkboardSE-Bold", "Futura-CondensedExtraBold"]
            size = 0.62; tightness = 1; shown = text.uppercased()
        case .glitch: fontNames = ["Menlo-Bold"]; size = 0.62; tightness = 1; shown = "> " + text + "_"
        case .pixel: fontNames = ["Menlo-Bold"]; size = 0.70; tightness = 1; shown = text.uppercased()
        }
        let fonts = fontNames.map { NSFont(name: $0, size: height * size) ?? .boldSystemFont(ofSize: height * size) }
        let letters = shown.enumerated().map { letter(String($1), fonts[$0 % fonts.count]) }
        let pad: CGFloat = style == .sticker ? height * 0.36 : 0
        let isCrisp = style == .pixel && shown.allSatisfy { pixelFont[$0] != nil }
        let textWidth = isCrisp ? CGFloat(shown.count) * 6 * height / 10 + 6
            : letters.reduce(0) { $0 + $1.advance * tightness + pad }
        let doodleWidth = height * (style == .cyber ? 6.4 : 2.6)
        let period: CGFloat = 24          // the background pattern repeats at this width
        let width = max(period, ((textWidth + (style == .cyber ? height : 0) + doodleWidth) / period).rounded(.up) * period)

        guard let context = CGContext(
            data: nil, width: Int(width * scale), height: Int(height * scale), bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.scaleBy(x: scale, y: scale)
        background(context, style, paint, width, height, &dice)

        if isCrisp {
            crispPixels(context, shown, paint, height)
        } else if style == .pixel {
            pixels(context, shown, fonts[0], paint, textWidth, height)
        } else {
            var x: CGFloat = style == .cyber ? height * 0.55 : 4
            var placed: [(Letter, CGAffineTransform)] = []
            for letter in letters {
                let isStraight = [.glitch, .matrix, .cyber, .neon].contains(style)
                let tilt = isStraight ? 0 : dice.roll(-0.12, 0.12)
                let grow = style == .bubble || style == .tag ? dice.roll(0.96, 1.08) : 1
                let baseline = height * (style == .bubble || style == .neon ? 0.25 : style == .cyber ? 0.215 : 0.27) + (isStraight ? 0 : dice.roll(-1, 1))
                placed.append((letter, CGAffineTransform(translationX: x + pad / 2, y: baseline)
                    .rotated(by: tilt).scaledBy(x: grow, y: grow)
                    .concatenatingSkew(style == .cyber ? 0.18 : 0)))
                x += letter.advance * tightness + pad
            }
            switch style {
            case .cyber: cyber(context, placed, paint, height, textWidth)
            case .neon: neon(context, placed, paint, height)
            case .matrix: matrix(context, placed, height)
            case .bubble: bubble(context, placed, paint, height, &dice)
            case .tag: tag(context, placed, paint, height, textWidth, &dice)
            case .sticker: stickers(context, placed, paint, height)
            default: glitch(context, placed, height)
            }
        }
        doodles(context, text, style, paint, NSRect(x: width - doodleWidth + 6, y: 0, width: doodleWidth - 12, height: height))
        return context.makeImage()
    }

    private static func letter(_ text: String, _ font: NSFont) -> Letter {
        let advance = (text as NSString).size(withAttributes: [.font: font]).width
        var units = Array(text.utf16)
        var glyphs = [CGGlyph](repeating: 0, count: units.count)
        // Use whichever font has the character, for example for Gujarati or Hindi.
        let usable = CTFontCreateForString(font, text as CFString, CFRange(location: 0, length: units.count))
        let found = CTFontGetGlyphsForCharacters(usable, &units, &glyphs, units.count)
        let path = found && units.count == 1 ? CTFontCreatePathForGlyph(usable, glyphs[0], nil) : nil
        return Letter(text: text, path: path, advance: advance)
    }

    /// Emoji and combined characters have no outline, so they are drawn as normal text.
    private static func plain(_ context: CGContext, _ letter: Letter, _ place: CGAffineTransform, _ height: CGFloat) {
        guard letter.text != " " else { return }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        (letter.text as NSString).draw(at: NSPoint(x: place.tx, y: place.ty - height * 0.16), withAttributes: [
            .font: NSFont.boldSystemFont(ofSize: height * 0.62), .foregroundColor: NSColor.white])
        NSGraphicsContext.restoreGraphicsState()
    }

    private static func gradient(_ context: CGContext, _ path: CGPath, _ paint: BannerPaint, _ height: CGFloat) {
        let colors = paint.colors
        context.saveGState()
        context.addPath(path)
        context.clip()
        let blend = CGGradient(colorsSpace: nil, colors: [colors.top, colors.bottom] as CFArray, locations: nil)!
        context.drawLinearGradient(blend, start: CGPoint(x: 0, y: height * 0.8), end: CGPoint(x: 0, y: height * 0.2),
                                   options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        context.restoreGState()
    }

    private static func outline(_ context: CGContext, _ path: CGPath, _ color: CGColor, _ width: CGFloat) {
        context.setLineJoin(.round)
        context.setLineCap(.round)
        context.setStrokeColor(color)
        context.setLineWidth(width)
        context.addPath(path)
        context.strokePath()
    }

    // MARK: Cyberpunk styles

    /// Heavy slanted type cut through the middle, on a clipped warning-yellow plate.
    private static func cyber(_ context: CGContext, _ letters: [(Letter, CGAffineTransform)],
                              _ paint: BannerPaint, _ height: CGFloat, _ width: CGFloat) {
        let colors = paint.colors, unit = height / 30
        let ink = CGColor(srgbRed: 0.05, green: 0.04, blue: 0.07, alpha: 1)
        let right = width + height * 0.75
        func plate(_ dx: CGFloat, _ dy: CGFloat) -> CGPath {
            let path = CGMutablePath(), cut = height * 0.28, low = 2.5 * unit, high = height - 2.5 * unit
            path.addLines(between: [CGPoint(x: 3 * unit + dx, y: low + dy), CGPoint(x: right - cut + dx, y: low + dy),
                                    CGPoint(x: right + dx, y: low + cut + dy), CGPoint(x: right + dx, y: high + dy),
                                    CGPoint(x: 3 * unit + cut + dx, y: high + dy),
                                    CGPoint(x: 3 * unit + dx, y: high - cut + dy)])
            path.closeSubpath()
            return path
        }
        // Misprinted edges behind the plate.
        for (color, dx, dy) in [(colors.edge, 2.4, -1.5), (colors.accent, -1.8, 1.4)] as [(CGColor, CGFloat, CGFloat)] {
            context.setFillColor(color)
            context.addPath(plate(dx * unit, dy * unit))
            context.fillPath()
        }
        gradient(context, plate(0, 0), paint, height)
        let whole = CGMutablePath()
        for item in letters { if let path = item.0.path { whole.addPath(path, transform: item.1) } }
        let slices: [(CGFloat, CGFloat, CGFloat)] = [(0, 0.44, 0), (0.44, 0.54, 1.5), (0.56, 1, 0)]
        for (low, high, push) in slices {
            context.saveGState()
            context.clip(to: CGRect(x: 0, y: height * low, width: right, height: height * (high - low)))
            for (color, shift) in [(colors.edge, push + 1.1), (ink, push)] {
                var move = CGAffineTransform(translationX: shift * unit, y: 0)
                context.setFillColor(color)
                if let path = whole.copy(using: &move) { context.addPath(path) }
                context.fillPath()
            }
            context.restoreGState()
        }
        // The cut itself.
        context.setFillColor(ink)
        context.fill(CGRect(x: right * 0.18, y: height * 0.555, width: right * 0.34, height: 0.8 * unit))
        for item in letters where item.0.path == nil { plain(context, item.0, item.1, height) }
    }

    /// Glass tubes: a wide glow, the colour, then a nearly white core.
    private static func neon(_ context: CGContext, _ letters: [(Letter, CGAffineTransform)],
                             _ paint: BannerPaint, _ height: CGFloat) {
        let unit = height / 30, colors = paint.colors
        for (index, item) in letters.enumerated() {
            var place = item.1
            guard let path = item.0.path?.copy(using: &place) else { plain(context, item.0, item.1, height); continue }
            let color = index % 5 == 3 ? colors.accent : index % 2 == 0 ? colors.edge : colors.top
            for blur in [10, 5] as [CGFloat] {
                context.saveGState()
                context.setShadow(offset: .zero, blur: blur * unit, color: color)
                outline(context, path, color, 2 * unit)
                context.restoreGState()
            }
            outline(context, path, CGColor(gray: 1, alpha: 0.92), 0.75 * unit)
        }
    }

    /// Bright terminal text in front of falling code.
    private static func matrix(_ context: CGContext, _ letters: [(Letter, CGAffineTransform)], _ height: CGFloat) {
        let unit = height / 30
        let green = CGColor(srgbRed: 0.35, green: 1, blue: 0.5, alpha: 1)
        let whole = CGMutablePath()
        for item in letters { if let path = item.0.path { whole.addPath(path, transform: item.1) } }
        outline(context, whole, CGColor(srgbRed: 0, green: 0.05, blue: 0.02, alpha: 0.92), 6 * unit)
        context.saveGState()
        context.setShadow(offset: .zero, blur: 6 * unit, color: green)
        context.setFillColor(CGColor(srgbRed: 0.80, green: 1, blue: 0.85, alpha: 1))
        context.addPath(whole)
        context.fillPath()
        context.restoreGState()
        for item in letters where item.0.path == nil { plain(context, item.0, item.1, height) }
    }

    private static func write(_ context: CGContext, _ text: String, _ size: CGFloat, _ color: CGColor, at point: CGPoint) {
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        (text as NSString).draw(at: point, withAttributes: [
            .font: NSFont(name: "Menlo-Bold", size: size) ?? .monospacedSystemFont(ofSize: size, weight: .bold),
            .foregroundColor: NSColor(cgColor: color) ?? .white])
        NSGraphicsContext.restoreGraphicsState()
    }

    /// Hazard stripes, the text as hex and binary, and a barcode of its bytes.
    private static func readout(_ context: CGContext, _ text: String, _ paint: BannerPaint, _ area: CGRect) {
        let colors = paint.colors, height = area.height, unit = height / 30
        context.saveGState()
        let stripes = CGRect(x: area.minX + 6 * unit, y: 5 * unit, width: 34 * unit, height: 20 * unit)
        context.clip(to: stripes)
        context.setFillColor(colors.top)
        for step in stride(from: -20, to: 40, by: 10) as StrideTo<CGFloat> {
            let x = stripes.minX + step * unit
            context.addLines(between: [CGPoint(x: x, y: stripes.minY), CGPoint(x: x + 5 * unit, y: stripes.minY),
                                       CGPoint(x: x + 25 * unit, y: stripes.maxY), CGPoint(x: x + 20 * unit, y: stripes.maxY)])
            context.fillPath()
        }
        context.restoreGState()
        let bytes = Array(text.utf8.prefix(6))
        let left = stripes.maxX + 8 * unit
        write(context, "0x" + bytes.prefix(6).map { String(format: "%02X", $0) }.joined(), 9 * unit, colors.accent,
              at: CGPoint(x: left, y: 14 * unit))
        write(context, bytes.prefix(2).map { String(String($0, radix: 2).suffix(8)) }.joined(separator: " "), 7 * unit,
              colors.edge, at: CGPoint(x: left, y: 4.5 * unit))
        var x = left + 84 * unit
        context.setFillColor(CGColor(gray: 0.95, alpha: 1))
        for byte in bytes.prefix(4) {
            for bit in 0..<8 {
                let wide: CGFloat = byte >> (7 - bit) & 1 == 1 ? 1.6 : 0.7
                context.fill(CGRect(x: x, y: 6 * unit, width: wide * unit, height: 18 * unit))
                x += (wide + 0.8) * unit
                if x > area.maxX - 4 * unit { return }
            }
        }
    }

    // MARK: Street styles

    /// Fat letters with a 3D edge and a shine, like a quick piece on a wall.
    private static func bubble(_ context: CGContext, _ letters: [(Letter, CGAffineTransform)],
                               _ paint: BannerPaint, _ height: CGFloat, _ dice: inout Dice) {
        let unit = height / 30
        let paths = letters.compactMap { item -> CGPath? in
            var place = item.1
            return item.0.path?.copy(using: &place)
        }
        for path in paths {
            for step in stride(from: 3.0, through: 0, by: -0.5) {
                var shift = CGAffineTransform(translationX: step * unit, y: -step * unit * 0.7)
                if let edge = path.copy(using: &shift) { outline(context, edge, paint.colors.edge, 4 * unit) }
            }
        }
        for path in paths { outline(context, path, CGColor(gray: 0.03, alpha: 1), 3.6 * unit) }
        for path in paths {
            outline(context, path, paint.colors.bottom, 1.2 * unit)
            gradient(context, path, paint, height)
            // The shine: a white line that shows only inside the top left of each letter.
            context.saveGState()
            context.addPath(path)
            context.clip()
            var shift = CGAffineTransform(translationX: 1.3 * unit, y: -1.5 * unit)
            if let shine = path.copy(using: &shift) {
                context.addRect(context.boundingBoxOfClipPath.insetBy(dx: -9, dy: -9))
                context.addPath(shine)
                context.setFillColor(CGColor(gray: 1, alpha: 0.85))
                context.fillPath(using: .evenOdd)
            }
            context.restoreGState()
        }
        for item in letters where item.0.path == nil { plain(context, item.0, item.1, height) }
    }

    /// Marker handwriting with drips, spray and a swoosh.
    private static func tag(_ context: CGContext, _ letters: [(Letter, CGAffineTransform)],
                            _ paint: BannerPaint, _ height: CGFloat, _ width: CGFloat, _ dice: inout Dice) {
        let unit = height / 30, colors = paint.colors
        for _ in 0..<Int(width / 5) {            // overspray
            let dot = dice.roll(0.3, 1.3) * unit
            context.setFillColor(colors.edge.copy(alpha: dice.roll(0.25, 0.9))!)
            context.fillEllipse(in: CGRect(x: dice.roll(0, width), y: dice.roll(0, height), width: dot, height: dot))
        }
        let swoosh = CGMutablePath()
        swoosh.move(to: CGPoint(x: 6, y: height * 0.14))
        swoosh.addCurve(to: CGPoint(x: width, y: height * 0.17), control1: CGPoint(x: width * 0.3, y: height * 0.02),
                        control2: CGPoint(x: width * 0.6, y: height * 0.30))
        outline(context, swoosh, colors.edge, 2.4 * unit)
        for item in letters {
            var place = item.1
            guard let path = item.0.path?.copy(using: &place) else { plain(context, item.0, item.1, height); continue }
            context.saveGState()
            context.setShadow(offset: .zero, blur: 7 * unit, color: colors.top)
            outline(context, path, colors.top, 0.9 * unit)
            context.restoreGState()
            gradient(context, path, paint, height)
            let box = path.boundingBoxOfPath
            if !box.isNull, box.width > 2, dice.roll(0, 1) > 0.4 {
                // Start the drip inside the paint, not in the gap of an open letter.
                let candidates = stride(from: box.minX + 1, to: box.maxX - 1, by: 0.7).filter {
                    path.contains(CGPoint(x: $0, y: box.minY + 1.5 * unit))
                }
                if let x = candidates.isEmpty ? nil : candidates[Int(dice.roll(0, CGFloat(candidates.count - 1)))] {
                    let length = dice.roll(3, 7) * unit
                    let drip = CGMutablePath()
                    drip.move(to: CGPoint(x: x, y: box.minY + 1.5 * unit))
                    drip.addLine(to: CGPoint(x: x, y: max(1.2, box.minY - length)))
                    outline(context, drip, colors.bottom, 1.5 * unit)
                }
            }
        }
    }

    /// Every letter is its own slapped-on sticker.
    private static func stickers(_ context: CGContext, _ letters: [(Letter, CGAffineTransform)],
                                 _ paint: BannerPaint, _ height: CGFloat) {
        let colors = paint.colors
        let ink = CGColor(gray: 0.06, alpha: 1)
        let papers: [(CGColor, CGColor)] = [(colors.top, ink), (CGColor(gray: 0.97, alpha: 1), colors.edge),
                                            (colors.edge, CGColor(gray: 1, alpha: 1)), (colors.accent, ink)]
        for (index, item) in letters.enumerated() where item.0.text != " " {
            let (paper, color) = papers[index % papers.count]
            context.saveGState()
            context.concatenate(item.1)
            let card = CGRect(x: -height * 0.13, y: -height * 0.16, width: item.0.advance + height * 0.26,
                              height: height * 0.80)
            context.saveGState()
            context.setShadow(offset: CGSize(width: 1.5, height: -1.5), blur: 1.5, color: CGColor(gray: 0, alpha: 0.9))
            context.setFillColor(CGColor(gray: 1, alpha: 1))
            context.addPath(CGPath(roundedRect: card, cornerWidth: 3, cornerHeight: 3, transform: nil))
            context.fillPath()
            context.restoreGState()
            context.setFillColor(paper)
            context.addPath(CGPath(roundedRect: card.insetBy(dx: 1.2, dy: 1.2), cornerWidth: 2, cornerHeight: 2, transform: nil))
            context.fillPath()
            if let path = item.0.path {
                context.setFillColor(color)
                context.addPath(path)
                context.fillPath()
            }
            context.restoreGState()
            if item.0.path == nil { plain(context, item.0, item.1, height) }
        }
    }

    /// A terminal prompt with its colours knocked out of line.
    private static func glitch(_ context: CGContext, _ letters: [(Letter, CGAffineTransform)], _ height: CGFloat) {
        let layers: [(CGFloat, CGFloat, CGColor)] = [
            (-1.8, 0.4, CGColor(srgbRed: 0, green: 1, blue: 1, alpha: 0.85)),
            (1.8, -0.4, CGColor(srgbRed: 1, green: 0, blue: 0.55, alpha: 0.85)),
            (0, 0, CGColor(gray: 1, alpha: 1)),
        ]
        let whole = CGMutablePath()
        for item in letters { if let path = item.0.path { whole.addPath(path, transform: item.1) } }
        // Three slices, the middle one pushed sideways.
        for (low, high, push) in [(0, 0.40, 0), (0.40, 0.52, 2.4), (0.54, 1, 0)] as [(CGFloat, CGFloat, CGFloat)] {
            context.saveGState()
            context.clip(to: CGRect(x: 0, y: height * low, width: 100_000, height: height * (high - low)))
            for (x, y, color) in layers {
                var shift = CGAffineTransform(translationX: x + push, y: y)
                context.setFillColor(color)
                if let path = whole.copy(using: &shift) { context.addPath(path) }
                context.fillPath()
            }
            context.restoreGState()
        }
        for item in letters where item.0.path == nil { plain(context, item.0, item.1, height) }
    }

    /// Five by seven dots per character, top row first, one bit per dot.
    private static let pixelFont: [Character: [Int]] = {
        let rows = """
            A0E11111F111111 B1E11111E11111E C0E11101010110E D1E11111111111E E1F10101E10101F
            F1F10101E101010 G0E11101711110F H1111111F111111 I0E04040404040E J0702020202120C
            K11121418141211 L1010101010101F M111B1515111111 N11111915131111 O0E11111111110E
            P1E11111E101010 Q0E11111115120D R1E11111E141211 S0F10100E01011E T1F040404040404
            U1111111111110E V11111111110A04 W1111111515150A X11110A040A1111 Y1111110A040404
            Z1F01020408101F 00E11131519110E 1040C040404040E 20E11010204081F 31F02040201110E
            402060A121F0202 51F101E0101110E 60608101E11110E 71F010204080808 80E11110E11110E
            90E11110F01020C .00000000000C0C !04040404000004 ?0E110102040004 -0000001F000000
            _0000000000001F '0C040800000000 ,00000000060408 :000C0C000C0C00 @0E11010D15150E
            #0A0A1F0A1F0A0A &0C12140815120D /00010204081000 +0004041F040400
            """
        var font: [Character: [Int]] = [" ": [Int](repeating: 0, count: 7)]
        for entry in rows.split(whereSeparator: \.isWhitespace) {
            let digits = Array(entry.dropFirst())
            font[entry.first!] = stride(from: 0, to: 14, by: 2).map { Int(String(digits[$0...$0 + 1]), radix: 16) ?? 0 }
        }
        return font
    }()

    private static func crispPixels(_ context: CGContext, _ text: String, _ paint: BannerPaint, _ height: CGFloat) {
        let dot = height / 10, colors = paint.colors
        for (color, shift) in [(colors.edge, dot * 0.5), (nil, 0)] as [(CGColor?, CGFloat)] {
            for (index, character) in text.enumerated() {
                for (row, bits) in (pixelFont[character] ?? []).enumerated() {
                    context.setFillColor(color ?? (row < 3 ? colors.top : colors.bottom))
                    for column in 0..<5 where bits & (16 >> column) != 0 {
                        context.fill(CGRect(x: 4 + CGFloat(index * 6 + column) * dot + shift,
                                            y: height - CGFloat(row + 2) * dot - dot * 0.4 - shift,
                                            width: dot - 0.4, height: dot - 0.4))
                    }
                }
            }
        }
    }

    /// For text the pixel font lacks: draws it tiny, then enlarges every dot into a square.
    private static func pixels(_ context: CGContext, _ text: String, _ font: NSFont, _ paint: BannerPaint,
                               _ width: CGFloat, _ height: CGFloat) {
        let rows = 18, dot = height / CGFloat(rows)
        let columns = Int(width / dot) + 2
        guard let small = CGContext(data: nil, width: columns, height: rows, bitsPerComponent: 8, bytesPerRow: columns,
                                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
        else { return }
        small.setShouldAntialias(true)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: small, flipped: false)
        let smallFont = NSFont(descriptor: font.fontDescriptor, size: font.pointSize / dot) ?? font
        (text as NSString).draw(at: NSPoint(x: 1, y: 1), withAttributes: [.font: smallFont, .foregroundColor: NSColor.white])
        NSGraphicsContext.restoreGraphicsState()
        guard let data = small.data?.assumingMemoryBound(to: UInt8.self) else { return }
        let colors = paint.colors
        for (color, shift) in [(colors.edge, dot), (nil, 0)] as [(CGColor?, CGFloat)] {
            for row in 0..<rows {
                context.setFillColor(color ?? (row < rows / 2 ? colors.top : colors.bottom))
                for column in 0..<columns where data[row * small.bytesPerRow + column] > 105 {
                    context.fill(CGRect(x: CGFloat(column) * dot + shift, y: height - CGFloat(row + 1) * dot - shift,
                                        width: dot - 0.25, height: dot - 0.25))
                }
            }
        }
    }

    // MARK: Background and doodles

    private static func background(_ context: CGContext, _ style: BannerStyle, _ paint: BannerPaint,
                                   _ width: CGFloat, _ height: CGFloat, _ dice: inout Dice) {
        context.setFillColor(CGColor(srgbRed: 0.055, green: 0.05, blue: 0.075, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(CGColor(gray: 1, alpha: 0.09))
        switch style {
        case .cyber, .neon, .bubble, .tag:       // circuit board
            let unit = height / 30
            for index in 0..<Int(width / (9 * unit)) {
                let color = (index % 3 == 0 ? paint.colors.edge : paint.colors.accent).copy(alpha: 0.30)!
                let length = dice.roll(14, 60) * unit
                let x = dice.roll(3, max(4, width - length - 14 * unit)), y = dice.roll(2, 28) * unit
                let bend = (y > height / 2 ? -1 : 1) * dice.roll(4, 9) * unit
                let trace = CGMutablePath()
                trace.addLines(between: [CGPoint(x: x, y: y), CGPoint(x: x + length * 0.6, y: y),
                                         CGPoint(x: x + length * 0.6 + abs(bend), y: y + bend),
                                         CGPoint(x: x + length, y: y + bend)].sorted { $0.x < $1.x })
                outline(context, trace, color, 0.7 * unit)
                context.setFillColor(color)
                context.fillEllipse(in: CGRect(x: x - 1.5 * unit, y: y - 1.5 * unit, width: 3 * unit, height: 3 * unit))
            }
        case .matrix:                            // falling code
            let signs = Array("ｱｲｳｴｵｶｷｸｹｺｻｼｽｾｿﾀﾁﾂﾃﾄﾅﾆﾇﾈﾉ0123456789<>/{}[]=+*")
            let size = height / 4.2
            for x in stride(from: 1, to: width - size * 0.6, by: size * 0.8) {
                let head = Int(dice.roll(0, 4.99))
                for row in 0..<5 {
                    let behind = row - head
                    guard behind >= 0 else { continue }
                    let sign = String(signs[Int(dice.roll(0, CGFloat(signs.count - 1)))])
                    let color = behind == 0 ? CGColor(srgbRed: 0.75, green: 1, blue: 0.8, alpha: 0.95)
                        : CGColor(srgbRed: 0.1, green: 0.95, blue: 0.35, alpha: 0.75 - CGFloat(behind) * 0.16)
                    write(context, sign, size * 0.85, color, at: CGPoint(x: x, y: CGFloat(row) * size - size * 0.2))
                }
            }
        case .sticker:                           // halftone dots
            for x in stride(from: 0, to: width, by: 6) {
                for y in stride(from: 1, to: height, by: 6) {
                    let size = 0.8 + 2.4 * (1 - y / height)
                    context.fillEllipse(in: CGRect(x: x, y: y, width: size, height: size))
                }
            }
        case .glitch:                            // scan lines
            for y in stride(from: 0, to: height, by: 3) { context.fill(CGRect(x: 0, y: y, width: width, height: 1)) }
        case .pixel:
            break
        }
    }

    private static func doodles(_ context: CGContext, _ text: String, _ style: BannerStyle, _ paint: BannerPaint, _ area: CGRect) {
        let accent = paint.colors.accent, edge = paint.colors.edge
        let side = area.height * 0.52
        let first = CGRect(x: area.minX + 2, y: area.midY - side / 2, width: side, height: side)
        let second = first.offsetBy(dx: area.width / 2, dy: 0)
        func shape(_ points: [(CGFloat, CGFloat)], in box: CGRect, close: Bool = true) -> CGPath {
            let path = CGMutablePath()
            path.addLines(between: points.map { CGPoint(x: box.minX + $0.0 * box.width, y: box.minY + $0.1 * box.height) })
            if close { path.closeSubpath() }
            return path
        }
        switch style {
        case .cyber:
            readout(context, text, paint, area)
        case .matrix:
            break
        case .glitch:
            outline(context, shape([(0.35, 0.95), (0, 0.5), (0.35, 0.05)], in: first, close: false), accent, 2)
            outline(context, shape([(0.55, 0), (0.85, 1)], in: first, close: false), accent, 2)
            outline(context, shape([(1.05, 0.95), (1.4, 0.5), (1.05, 0.05)], in: first, close: false), accent, 2)
        case .pixel:                             // a small space invader
            let rows = ["00100100", "00111100", "01011010", "11111111", "10111101", "00100100"]
            let dot = area.height / 18 * 1.25
            context.setFillColor(accent)
            for (row, line) in rows.enumerated() {
                for (column, mark) in line.enumerated() where mark == "1" {
                    context.fill(CGRect(x: area.midX - 4 * dot + CGFloat(column) * dot,
                                        y: area.midY + 2 * dot - CGFloat(row) * dot, width: dot, height: dot))
                }
            }
        default:
            // A chip, then a lightning bolt.
            let core = first.insetBy(dx: side * 0.18, dy: side * 0.18)
            for step in [0.25, 0.5, 0.75] as [CGFloat] {
                let x = core.minX + core.width * step, y = core.minY + core.height * step
                outline(context, shape([(0, 0), (0, 1)], in: CGRect(x: x, y: first.minY, width: 0, height: side), close: false), accent, 1.3)
                outline(context, shape([(0, 0), (1, 0)], in: CGRect(x: first.minX, y: y, width: side, height: 0), close: false), accent, 1.3)
            }
            context.setFillColor(CGColor(gray: 0.05, alpha: 1))
            context.fill(core)
            outline(context, CGPath(rect: core, transform: nil), accent, 1.8)
            context.setFillColor(edge)
            context.fill(core.insetBy(dx: core.width * 0.3, dy: core.height * 0.3))
            let bolt = shape([(0.6, 1), (0.1, 0.42), (0.45, 0.42), (0.3, 0), (0.85, 0.6), (0.5, 0.6)], in: second)
            outline(context, bolt, CGColor(gray: 0.03, alpha: 1), 4)
            context.setFillColor(edge)
            context.addPath(bolt)
            context.fillPath()
        }
    }
}

private extension CGAffineTransform {
    /// Leans the letter without moving where it stands.
    func concatenatingSkew(_ amount: CGFloat) -> CGAffineTransform {
        CGAffineTransform(a: 1, b: 0, c: amount, d: 1, tx: 0, ty: 0).concatenating(self)
    }
}

// MARK: - Moving view

/// Fills its width with the banner and scrolls it. Tap it for the next style.
final class BannerView: NSView {
    private let strip = CALayer()
    private var made = ""                // what the current picture was made from
    private var tileWidth: CGFloat = 0

    /// Replaces "next style" when set.
    var tap: (() -> Void)?
    /// What holding offers on the Touch Bar.
    private(set) lazy var touches: HoldTouches = {
        let touches = HoldTouches(on: self)
        touches.tapped = { [weak self] in self?.tapped() }
        return touches
    }()
    override func touchesBegan(with event: NSEvent) { touches.began(event) }
    override func touchesMoved(with event: NSEvent) { touches.moved(event) }
    override func touchesEnded(with event: NSEvent) { touches.ended(event) }
    override func touchesCancelled(with event: NSEvent) { touches.cancelled() }

    /// False shows a still picture. Set it once whatever holds the banner has finished opening.
    private(set) var isMoving: Bool

    func startMoving() {
        guard !isMoving else { return }
        isMoving = true
        if tileWidth > 0 { move() }
    }

    init(isMoving: Bool = true) {
        self.isMoving = isMoving
        super.init(frame: NSRect(x: 0, y: 0, width: 300, height: 30))
        wantsLayer = true
        layer?.masksToBounds = true
        layer?.cornerRadius = 6
        strip.anchorPoint = .zero
        layer?.addSublayer(strip)
        allowedTouchTypes = [.direct]
        addGestureRecognizer(NSClickGestureRecognizer(target: self, action: #selector(tapped)))      // the pointer
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        NotificationCenter.default.addObserver(self, selector: #selector(update), name: Prefs.changed, object: nil)
    }
    required init?(coder: NSCoder) { nil }

    override func layout() { super.layout(); update() }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow()
        // SwiftUI moves the view while it closes. Only start over if the movement was lost.
        if strip.animation(forKey: "scroll") == nil { made = "" }
        update()
    }
    override func accessibilityPerformPress() -> Bool { tapped(); return true }

    @objc private func tapped() { if let tap { tap() } else { nextStyle() } }

    private func nextStyle() {
        let all = BannerStyle.allCases, prefs = Prefs.shared
        let now = all.firstIndex { $0.rawValue == prefs.bannerStyle } ?? 0
        prefs.bannerStyle = all[(now + 1) % all.count].rawValue
        update()                             // don't wait for the settings notice
    }

    @objc private func update() {
        guard window != nil, bounds.width > 1, bounds.height > 1 else { return }
        let prefs = Prefs.shared
        let text = prefs.bannerShown
        let key = "\(text)|\(prefs.bannerStyle)|\(prefs.bannerPaint)|\(prefs.bannerSpeed)|\(bounds.size)"
        guard key != made else { return }
        made = key
        let style = BannerStyle(rawValue: prefs.bannerStyle) ?? .bubble
        let paint = BannerPaint(rawValue: prefs.bannerPaint) ?? .neon
        guard let tile = BannerArt.cached(text, style, paint, height: bounds.height) else { return }
        setAccessibilityLabel(tap == nil ? "Banner: \(text). Tap for another style" : "Banner: \(text)")
        tileWidth = CGFloat(tile.width) / 2

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        strip.sublayers?.forEach { $0.removeFromSuperlayer() }
        for index in 0..<(Int(bounds.width / tileWidth) + 3) {
            let copy = CALayer()
            copy.contents = tile
            copy.contentsScale = 2
            copy.frame = CGRect(x: CGFloat(index) * tileWidth, y: 0, width: tileWidth, height: bounds.height)
            strip.addSublayer(copy)
        }
        strip.position = .zero
        CATransaction.commit()
        if isMoving { move() }
    }

    private func move() {
        let style = BannerStyle(rawValue: Prefs.shared.bannerStyle) ?? .bubble
        let speed = max(10, CGFloat(Prefs.shared.bannerSpeed))
        strip.removeAllAnimations()
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let scroll = CAKeyframeAnimation(keyPath: "position.x")
        scroll.duration = Double(tileWidth / speed)
        scroll.repeatCount = .infinity
        scroll.isRemovedOnCompletion = false
        if style == .pixel {                     // steps, like an LED sign
            let step = bounds.height / 20      // half a dot
            scroll.values = stride(from: 0, to: tileWidth, by: step).map { -$0 }
            scroll.calculationMode = .discrete
        } else {
            // Picks up speed first, then carries on from there without a jump.
            let ramp = 0.8, start = min(speed * CGFloat(ramp) / 2, tileWidth)
            let ease = CABasicAnimation(keyPath: "position.x")
            ease.fromValue = 0
            ease.toValue = -start
            ease.duration = ramp
            ease.timingFunction = CAMediaTimingFunction(controlPoints: 1 / 3, 0, 2 / 3, 1 / 3)
            strip.add(ease, forKey: "ease")
            scroll.values = [-start, -start - tileWidth]
            scroll.beginTime = strip.convertTime(CACurrentMediaTime(), from: nil) + ramp
        }
        strip.add(scroll, forKey: "scroll")
        if style == .glitch {                    // a small, slow twitch; no flashing
            let twitch = CAKeyframeAnimation(keyPath: "position.y")
            twitch.values = [0, 0, 1.5, -1, 0, 0, -1.5, 0]
            twitch.keyTimes = [0, 0.55, 0.57, 0.60, 0.62, 0.9, 0.92, 0.94, 1]
            twitch.calculationMode = .discrete
            twitch.duration = 2.6
            twitch.repeatCount = .infinity
            twitch.isRemovedOnCompletion = false
            strip.add(twitch, forKey: "twitch")
        }
    }
}

struct Banner: NSViewRepresentable {
    var isMoving = true
    func makeNSView(context: Context) -> BannerView { BannerView(isMoving: isMoving) }
    func updateNSView(_ view: BannerView, context: Context) { if isMoving { view.startMoving() } }
}
