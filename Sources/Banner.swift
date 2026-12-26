// The moving name banner. Each style is drawn once, then Core Animation moves the pictures, so it
// costs almost nothing. The styles with moving parts are in BannerScenes.swift.
import AppKit
import CoreText
import SwiftUI

enum BannerStyle: String, CaseIterable, Identifiable {
    case chrome, aurora, flap, hud, synth, brutal, blood      // with moving parts
    case cyber, matrix, glitch, pixel
    var id: String { rawValue }
    var name: String {
        switch self {
        case .chrome: return "Liquid chrome"
        case .aurora: return "Aurora"
        case .flap: return "Split-flap"
        case .hud: return "Hologram"
        case .synth: return "Synthwave"
        case .brutal: return "Brutalist"
        case .blood: return "Blood bath"
        case .cyber: return "Night City"
        case .matrix: return "Code rain"
        case .glitch: return "Glitch"
        case .pixel: return "8-bit"
        }
    }
}

enum BannerPaint: String, CaseIterable, Identifiable {
    case original, cyber, neon, candy, toxic, sunset
    var id: String { rawValue }
    var name: String { rawValue.capitalized }

    typealias Colors = (top: CGColor, bottom: CGColor, edge: CGColor, accent: CGColor)

    private static func rgb(_ hex: Int) -> CGColor {
        CGColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255,
                blue: CGFloat(hex & 255) / 255, alpha: 1)
    }

    /// Top and bottom of the fill, the edge, and the details. "Original" is what suits the style best.
    func colors(for style: BannerStyle) -> Colors {
        let rgb = Self.rgb
        switch self {
        case .original:
            switch style {
            case .chrome: return (rgb(0xDCE9FF), rgb(0x7C8FB0), rgb(0x0E1420), rgb(0x9FC9FF))
            case .aurora: return (rgb(0x3CFFB0), rgb(0x18B6FF), rgb(0x9A5CFF), rgb(0xC8FFE9))
            case .flap: return (rgb(0xFFF6DF), rgb(0xE9E2CF), rgb(0xFFB300), rgb(0x59E38B))
            case .hud: return (rgb(0x6DF3FF), rgb(0x149BD0), rgb(0xFF9A3D), rgb(0xC9FCFF))
            case .synth: return (rgb(0xFFE45C), rgb(0xFF3D9A), rgb(0x7A2BFF), rgb(0x2DE2FF))
            case .brutal: return (rgb(0xFFE600), rgb(0xFF6B9A), rgb(0x3D5BFF), rgb(0x1EE39A))
            case .blood: return (rgb(0xFF2A2A), rgb(0x9C0009), rgb(0x3A0004), rgb(0xFF8A80))
            case .pixel: return BannerPaint.sunset.colors(for: style)
            default: return BannerPaint.cyber.colors(for: style)
            }
        case .cyber: return (rgb(0xFCEE0A), rgb(0xFFB800), rgb(0xFF2A4D), rgb(0x00E5FF))
        case .neon: return (rgb(0x00F0FF), rgb(0x2B6BFF), rgb(0xFF1F8F), rgb(0xF9F871))
        case .candy: return (rgb(0xFFB3E1), rgb(0xFF4FA3), rgb(0x6A3BFF), rgb(0x7CF5FF))
        case .toxic: return (rgb(0xE8FF4A), rgb(0x3DDC3B), rgb(0x7A2BFF), rgb(0xFF6A2B))
        case .sunset: return (rgb(0xFFE14D), rgb(0xFF5A36), rgb(0xB0127B), rgb(0x3FE0C5))
        }
    }
    @MainActor var swatch: NSImage {
        let colors = colors(for: BannerStyle(rawValue: Prefs.shared.bannerStyle) ?? .chrome)
        return .swatch([colors.top, colors.bottom, colors.edge, colors.accent].compactMap(NSColor.init(cgColor:)))
    }
}

// MARK: - Drawing

enum BannerArt {
    /// The same text always gets the same wobble, drips and splatter.
    struct Dice {
        var state: UInt64
        init(_ text: String) { state = text.unicodeScalars.reduce(5381) { $0 &* 33 &+ UInt64($1.value) } | 1 }
        mutating func roll(_ low: CGFloat, _ high: CGFloat) -> CGFloat {
            state ^= state << 13; state ^= state >> 7; state ^= state << 17
            return low + (high - low) * CGFloat(state % 1000) / 999
        }
    }

    struct Letter { let text: String; let path: CGPath?; let advance: CGFloat }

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
        if BannerStyle(rawValue: prefs.bannerStyle)?.hasScene ?? true { return }
        for height in [IslandView.bannerHeight, 30] {
            _ = cached(prefs.bannerShown, BannerStyle(rawValue: prefs.bannerStyle) ?? .chrome,
                       BannerPaint(rawValue: prefs.bannerPaint) ?? .original, height: height)
        }
    }

    /// One repeat of the banner, as wide as it needs to be.
    static func tile(_ text: String, _ style: BannerStyle, _ paint: BannerPaint,
                     height: CGFloat, scale: CGFloat = 2) -> CGImage? {
        let text = String(text.prefix(60)), colors = paint.colors(for: style)
        var dice = Dice(text + style.rawValue)
        let fontNames: [String]
        let size: CGFloat, tightness: CGFloat
        var shown = text
        switch style {
        case .cyber: fontNames = ["AvenirNextCondensed-Heavy"]; size = 0.78; tightness = 1.12; shown = text.uppercased()
        case .matrix: fontNames = ["Menlo-Bold"]; size = 0.62; tightness = 1; shown = "~$ " + text
        case .glitch: fontNames = ["Menlo-Bold"]; size = 0.62; tightness = 1; shown = "> " + text + "_"
        default: fontNames = ["Menlo-Bold"]; size = 0.70; tightness = 1; shown = text.uppercased()
        }
        let fonts = fontNames.map { NSFont(name: $0, size: height * size) ?? .boldSystemFont(ofSize: height * size) }
        let letters = shown.enumerated().map { letter(String($1), fonts[$0 % fonts.count]) }
        let isCrisp = style == .pixel && shown.allSatisfy { pixelFont[$0] != nil }
        let textWidth = isCrisp ? CGFloat(shown.count) * 6 * height / 10 + 6
            : letters.reduce(0) { $0 + $1.advance * tightness }
        let doodleWidth = height * (style == .cyber ? 6.4 : 2.6)
        let period: CGFloat = 24          // the background pattern repeats at this width
        let width = max(period, ((textWidth + (style == .cyber ? height : 0) + doodleWidth) / period).rounded(.up) * period)

        guard let context = CGContext(
            data: nil, width: Int(width * scale), height: Int(height * scale), bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.scaleBy(x: scale, y: scale)
        background(context, style, width, height, &dice)

        if isCrisp {
            crispPixels(context, shown, colors, height)
        } else if style == .pixel {
            pixels(context, shown, fonts[0], colors, textWidth, height)
        } else {
            var x: CGFloat = style == .cyber ? height * 0.55 : 4
            var placed: [(Letter, CGAffineTransform)] = []
            for letter in letters {
                let baseline = height * (style == .cyber ? 0.215 : 0.27)
                placed.append((letter, CGAffineTransform(translationX: x, y: baseline).concatenatingSkew(style == .cyber ? 0.18 : 0)))
                x += letter.advance * tightness
            }
            switch style {
            case .cyber: cyber(context, placed, colors, height, textWidth)
            case .matrix: matrix(context, placed, height)
            default: glitch(context, placed, height)
            }
        }
        doodles(context, text, style, colors, NSRect(x: width - doodleWidth + 6, y: 0, width: doodleWidth - 12, height: height))
        return context.makeImage()
    }

    static func letter(_ text: String, _ font: NSFont) -> Letter {
        let advance = (text as NSString).size(withAttributes: [.font: font]).width
        return Letter(text: text, path: outline(of: text, font), advance: advance)
    }

    /// macOS picks a font that has the character, and joins its parts, for example in Gujarati or Hindi.
    private static func outline(of text: String, _ font: NSFont) -> CGPath? {
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font]))
        let whole = CGMutablePath()
        for run in CTLineGetGlyphRuns(line) as? [CTRun] ?? [] {
            guard let used = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName] as? NSFont,
                  !CTFontGetSymbolicTraits(used).contains(.traitColorGlyphs) else { return nil }
            let count = CTRunGetGlyphCount(run), all = CFRange(location: 0, length: 0)
            var glyphs = [CGGlyph](repeating: 0, count: count), places = [CGPoint](repeating: .zero, count: count)
            CTRunGetGlyphs(run, all, &glyphs)
            CTRunGetPositions(run, all, &places)
            for (glyph, place) in zip(glyphs, places) {
                guard let path = CTFontCreatePathForGlyph(used, glyph, nil) else { continue }
                whole.addPath(path, transform: CGAffineTransform(translationX: place.x, y: place.y))
            }
        }
        return whole.isEmpty ? nil : whole
    }

    /// Emoji have no outline, so they are drawn as normal text.
    static func plain(_ context: CGContext, _ letter: Letter, _ place: CGAffineTransform, _ height: CGFloat) {
        guard letter.text != " " else { return }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        (letter.text as NSString).draw(at: NSPoint(x: place.tx, y: place.ty - height * 0.16), withAttributes: [
            .font: NSFont.boldSystemFont(ofSize: height * 0.62), .foregroundColor: NSColor.white])
        NSGraphicsContext.restoreGraphicsState()
    }

    private static func gradient(_ context: CGContext, _ path: CGPath, _ colors: BannerPaint.Colors, _ height: CGFloat) {
        context.saveGState()
        context.addPath(path)
        context.clip()
        let blend = CGGradient(colorsSpace: nil, colors: [colors.top, colors.bottom] as CFArray, locations: nil)!
        context.drawLinearGradient(blend, start: CGPoint(x: 0, y: height * 0.8), end: CGPoint(x: 0, y: height * 0.2),
                                   options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        context.restoreGState()
    }

    static func outline(_ context: CGContext, _ path: CGPath, _ color: CGColor, _ width: CGFloat) {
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
                              _ colors: BannerPaint.Colors, _ height: CGFloat, _ width: CGFloat) {
        let unit = height / 30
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
        gradient(context, plate(0, 0), colors, height)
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

    static func write(_ context: CGContext, _ text: String, _ size: CGFloat, _ color: CGColor, at point: CGPoint) {
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        (text as NSString).draw(at: point, withAttributes: [
            .font: NSFont(name: "Menlo-Bold", size: size) ?? .monospacedSystemFont(ofSize: size, weight: .bold),
            .foregroundColor: NSColor(cgColor: color) ?? .white])
        NSGraphicsContext.restoreGraphicsState()
    }

    /// Hazard stripes, the text as hex and binary, and a barcode of its bytes.
    private static func readout(_ context: CGContext, _ text: String, _ colors: BannerPaint.Colors, _ area: CGRect) {
        let height = area.height, unit = height / 30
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

    private static func crispPixels(_ context: CGContext, _ text: String, _ colors: BannerPaint.Colors, _ height: CGFloat) {
        let dot = height / 10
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
    private static func pixels(_ context: CGContext, _ text: String, _ font: NSFont, _ colors: BannerPaint.Colors,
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

    private static func background(_ context: CGContext, _ style: BannerStyle,
                                   _ width: CGFloat, _ height: CGFloat, _ dice: inout Dice) {
        context.setFillColor(CGColor(srgbRed: 0.055, green: 0.05, blue: 0.075, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(CGColor(gray: 1, alpha: 0.09))
        switch style {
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
        case .glitch:                            // scan lines
            for y in stride(from: 0, to: height, by: 3) { context.fill(CGRect(x: 0, y: y, width: width, height: 1)) }
        default: break
        }
    }

    private static func doodles(_ context: CGContext, _ text: String, _ style: BannerStyle, _ colors: BannerPaint.Colors, _ area: CGRect) {
        let accent = colors.accent
        let side = area.height * 0.52
        let first = CGRect(x: area.minX + 2, y: area.midY - side / 2, width: side, height: side)
        func shape(_ points: [(CGFloat, CGFloat)], in box: CGRect, close: Bool = true) -> CGPath {
            let path = CGMutablePath()
            path.addLines(between: points.map { CGPoint(x: box.minX + $0.0 * box.width, y: box.minY + $0.1 * box.height) })
            if close { path.closeSubpath() }
            return path
        }
        switch style {
        case .cyber:
            readout(context, text, colors, area)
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
        default: break
        }
    }
}

extension CGAffineTransform {
    /// Leans the letter without moving where it stands.
    func concatenatingSkew(_ amount: CGFloat) -> CGAffineTransform {
        CGAffineTransform(a: 1, b: 0, c: amount, d: 1, tx: 0, ty: 0).concatenating(self)
    }
}

// MARK: - Moving view

/// Fills its width with the banner and scrolls it. Tap it for the next style.
final class BannerView: NSView {
    private var stage: BannerStage?
    private var made = ""                // what the current picture was made from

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
        stage?.start(speed: CGFloat(Prefs.shared.bannerSpeed))
    }

    init(isMoving: Bool = true) {
        self.isMoving = isMoving
        super.init(frame: NSRect(x: 0, y: 0, width: 300, height: 30))
        wantsLayer = true
        layer?.masksToBounds = true
        layer?.cornerRadius = 6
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
        if stage?.isMoving != true { made = "" }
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
        let style = BannerStyle(rawValue: prefs.bannerStyle) ?? .chrome
        let paint = BannerPaint(rawValue: prefs.bannerPaint) ?? .original
        guard let new = BannerStage(text, style, paint, size: bounds.size) else { return }
        setAccessibilityLabel(tap == nil ? "Banner: \(text). Tap for another style" : "Banner: \(text)")
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        stage?.root.removeFromSuperlayer()
        layer?.addSublayer(new.root)
        stage = new
        CATransaction.commit()
        if isMoving { new.start(speed: CGFloat(prefs.bannerSpeed)) }
    }
}

struct Banner: NSViewRepresentable {
    var isMoving = true
    func makeNSView(context: Context) -> BannerView { BannerView(isMoving: isMoving) }
    func updateNSView(_ view: BannerView, context: Context) { if isMoving { view.startMoving() } }
}
