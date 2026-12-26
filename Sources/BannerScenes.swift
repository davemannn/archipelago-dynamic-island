// The banner on its stage: a background that stays, the name that scrolls by, and what passes in front.
// Every picture is drawn once. Core Animation moves them, so the app does nothing meanwhile.
import AppKit
import CoreText

extension BannerStyle {
    /// Drawn here, in parts. The others are one flat picture from BannerArt.
    var hasScene: Bool { ![.cyber, .matrix, .glitch, .pixel].contains(self) }
}

@MainActor
final class BannerStage {
    let root = CALayer()
    private(set) var isMoving = false
    private let style: BannerStyle
    private let size: CGSize
    private let unit: CGFloat                // a point on the Touch Bar, larger on the island
    private let colors: BannerPaint.Colors
    private var dice: BannerArt.Dice
    private let strip = CALayer()
    private var tileWidth: CGFloat = 0
    private var moves: [(layer: CALayer, animation: CAAnimation)] = []
    private nonisolated static let scale: CGFloat = 2

    init?(_ text: String, _ style: BannerStyle, _ paint: BannerPaint, size: CGSize) {
        self.style = style
        self.size = size
        unit = size.height / 30
        colors = paint.colors(for: style)
        dice = BannerArt.Dice(text + style.rawValue)
        root.frame = CGRect(origin: .zero, size: size)
        root.masksToBounds = true
        strip.anchorPoint = .zero
        let text = String(text.prefix(60)), shown = text.uppercased()
        switch style {
        case .chrome: chrome(shown)
        case .aurora: aurora(text)
        case .flap: flap(shown)
        case .hud: hud(shown)
        case .synth: synth(shown)
        case .brutal: brutal(shown)
        case .blood: blood(shown)
        default:
            guard let tile = BannerArt.cached(text, style, paint, height: size.height) else { return nil }
            root.addSublayer(strip)
            repeated(CGFloat(tile.width) / Self.scale) { picture in picture.contents = tile }
        }
        guard tileWidth > 0 else { return nil }
    }

    // MARK: Moving

    func start(speed: CGFloat) {
        guard !isMoving else { return }
        isMoving = true
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        for move in moves { move.layer.add(move.animation, forKey: nil) }
        let speed = max(10, speed), scroll = CAKeyframeAnimation(keyPath: "position.x")
        scroll.duration = Double(tileWidth / speed)
        scroll.repeatCount = .infinity
        scroll.isRemovedOnCompletion = false
        if style == .pixel {                 // steps, like an LED sign
            scroll.values = stride(from: 0, to: tileWidth, by: size.height / 20).map { NSNumber(value: Double(-$0)) }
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
            scroll.values = [NSNumber(value: Double(-start)), NSNumber(value: Double(-start - tileWidth))]
            scroll.beginTime = strip.convertTime(CACurrentMediaTime(), from: nil) + ramp
        }
        strip.add(scroll, forKey: "scroll")
        if style == .glitch {                // a small, slow twitch; no flashing
            let twitch = loop("position.y", [0, 0, 1.5, -1, 0, 0, -1.5, 0], over: 2.6)
            twitch.keyTimes = [0, 0.55, 0.57, 0.60, 0.62, 0.9, 0.92, 0.94, 1]
            twitch.calculationMode = .discrete
            strip.add(twitch, forKey: "twitch")
        }
    }

    private func loop(_ key: String, _ values: [CGFloat], over seconds: Double, delay: Double = 0) -> CAKeyframeAnimation {
        let animation = CAKeyframeAnimation(keyPath: key)
        animation.values = values.map { NSNumber(value: Double($0)) }
        animation.duration = seconds
        animation.timeOffset = delay
        animation.repeatCount = .infinity
        animation.isRemovedOnCompletion = false
        animation.preferredFrameRateRange = CAFrameRateRange(minimum: 24, maximum: 60, preferred: 30)
        return animation
    }

    // MARK: Building blocks

    /// Fills the width with copies of the name, each made the same way.
    private func repeated(_ width: CGFloat, _ make: (CALayer) -> Void) {
        tileWidth = width
        for index in 0..<(Int(size.width / width) + 3) {
            let copy = CALayer()
            copy.contentsScale = Self.scale
            copy.frame = CGRect(x: CGFloat(index) * width, y: 0, width: width, height: size.height)
            make(copy)
            strip.addSublayer(copy)
        }
    }

    private func draw(_ width: CGFloat, _ height: CGFloat, scale: CGFloat = scale, _ paint: (CGContext) -> Void) -> CGImage? {
        guard let context = CGContext(
            data: nil, width: max(1, Int(width * scale)), height: max(1, Int(height * scale)), bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.scaleBy(x: scale, y: scale)
        paint(context)
        return context.makeImage()
    }

    private func sheet(_ image: CGImage?, _ frame: CGRect) -> CALayer {
        let layer = CALayer()
        layer.contents = image
        layer.contentsScale = Self.scale
        layer.frame = frame
        return layer
    }

    private var whole: CGRect { CGRect(origin: .zero, size: size) }

    private func shade(_ stops: [(CGFloat, CGColor)], angle: Bool = false) -> CAGradientLayer {
        let layer = CAGradientLayer()
        layer.frame = whole
        layer.colors = stops.map(\.1)
        layer.locations = stops.map { NSNumber(value: Double($0.0)) }
        layer.startPoint = CGPoint(x: angle ? 0 : 0.5, y: angle ? 0.5 : 1)     // from the top, or from the left
        layer.endPoint = CGPoint(x: angle ? 1 : 0.5, y: angle ? 0.5 : 0)
        return layer
    }

    private nonisolated static func rgb(_ hex: Int, _ alpha: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: alpha)
    }

    private nonisolated static func mix(_ a: CGColor, _ b: CGColor, _ part: CGFloat) -> CGColor {
        let a = parts(a), b = parts(b)
        return CGColor(srgbRed: a.0 + (b.0 - a.0) * part, green: a.1 + (b.1 - a.1) * part, blue: a.2 + (b.2 - a.2) * part, alpha: 1)
    }

    private nonisolated static func parts(_ color: CGColor) -> (CGFloat, CGFloat, CGFloat) {
        guard let c = color.components, c.count > 2 else { let grey = color.components?.first ?? 1; return (grey, grey, grey) }
        return (c[0], c[1], c[2])
    }

    /// The name as one outline, standing in the middle of the height.
    private struct Lettering {
        let path: CGPath
        let loose: [(BannerArt.Letter, CGAffineTransform)]       // emoji, which have no outline
        let left: CGFloat, right: CGFloat, baseline: CGFloat, capHeight: CGFloat
    }

    private func letters(_ text: String, _ font: NSFont?, _ part: CGFloat, spacing: CGFloat = 1, lean: CGFloat = 0,
                         from left: CGFloat, raise: CGFloat = 0) -> Lettering {
        let font = font.flatMap { NSFont(descriptor: $0.fontDescriptor, size: size.height * part) } ?? .systemFont(ofSize: size.height * part, weight: .black)
        let baseline = (size.height - font.capHeight) / 2 + raise, path = CGMutablePath()
        var x = left, loose: [(BannerArt.Letter, CGAffineTransform)] = []
        for character in text {
            let letter = BannerArt.letter(String(character), font)
            let place = CGAffineTransform(translationX: x, y: baseline).concatenatingSkew(lean)
            if let outline = letter.path { path.addPath(outline, transform: place) } else { loose.append((letter, place)) }
            x += letter.advance * spacing
        }
        return Lettering(path: path, loose: loose, left: left, right: x, baseline: baseline, capHeight: font.capHeight)
    }

    private func fill(_ context: CGContext, _ path: CGPath, _ stops: [(CGFloat, CGColor)], from top: CGFloat, to bottom: CGFloat) {
        guard let blend = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: stops.map(\.1) as CFArray, locations: stops.map(\.0)) else { return }
        context.saveGState()
        context.addPath(path)
        context.clip()
        context.drawLinearGradient(blend, start: CGPoint(x: 0, y: top), end: CGPoint(x: 0, y: bottom), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        context.restoreGState()
    }

    private func star(_ points: Int, at middle: CGPoint, _ far: CGFloat, _ near: CGFloat) -> CGPath {
        let path = CGMutablePath()
        path.addLines(between: (0..<points * 2).map { step in
            let angle = CGFloat(step) * .pi / CGFloat(points) + .pi / 2, reach = step % 2 == 0 ? far : near
            return CGPoint(x: middle.x + cos(angle) * reach, y: middle.y + sin(angle) * reach)
        })
        path.closeSubpath()
        return path
    }

    // MARK: Liquid chrome

    /// The letters are a window onto a wavy reflection that flows the other way.
    private func chrome(_ text: String) {
        let u = unit, h = size.height, top = colors.top, bottom = colors.bottom, edge = colors.edge, accent = colors.accent
        root.addSublayer(shade([(0, Self.mix(edge, .black, 0.55)), (0.55, Self.mix(edge, bottom, 0.22)), (1, Self.mix(edge, .black, 0.8))]))
        root.addSublayer(strip)
        let rounded = NSFont.systemFont(ofSize: 20, weight: .black).fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: 20) }
        let name = letters(text, rounded, 0.92, spacing: 1.02, from: 14 * u)
        let width = (name.right + 46 * u).rounded(.up)
        let white = Self.rgb(0xFFFFFF)
        let stops: [(CGFloat, CGColor)] = [(0, Self.mix(bottom, white, 0.25)), (0.16, white), (0.36, top), (0.47, Self.mix(accent, bottom, 0.5)), (0.52, edge),
                                           (0.60, Self.mix(edge, bottom, 0.45)), (0.78, bottom), (0.90, white), (1, top)]
        let period = 150 * u
        let reflection = draw(period, h) { context in
            for x in stride(from: 0, to: period, by: 0.5) {
                let at = x / period * 2 * .pi
                let wave = (sin(at) * 0.11 + sin(at * 3 + 1.3) * 0.055 + sin(at * 5 + 0.4) * 0.02) * h
                fill(context, CGPath(rect: CGRect(x: x, y: 0, width: 0.5, height: h), transform: nil), stops,
                     from: name.baseline + name.capHeight + wave, to: name.baseline + wave)
            }
        }
        let shape = draw(width, h) { context in
            context.addPath(name.path)
            context.fillPath()
        }
        let under = draw(width, h) { context in
            context.setShadow(offset: .zero, blur: 7 * u, color: accent.copy(alpha: 0.55))
            BannerArt.outline(context, name.path, edge, 2.6 * u)
        }
        let rim = draw(width, h) { context in
            // Light from above: bright inside the top edge, dark inside the bottom one.
            for (shift, color) in [(-0.9, white.copy(alpha: 0.95)!), (0.9, edge.copy(alpha: 0.75)!)] as [(CGFloat, CGColor)] {
                context.saveGState()
                context.addPath(name.path)
                context.clip()
                var move = CGAffineTransform(translationX: 0, y: shift * u)
                context.addRect(CGRect(x: 0, y: -h, width: width, height: 3 * h))
                if let inner = name.path.copy(using: &move) { context.addPath(inner) }
                context.setFillColor(color)
                context.fillPath(using: .evenOdd)
                context.restoreGState()
            }
            for item in name.loose { BannerArt.plain(context, item.0, item.1, h) }
        }
        let sparkle = draw(16 * u, 16 * u) { context in
            context.setShadow(offset: .zero, blur: 3 * u, color: accent)
            context.setFillColor(white)
            context.addPath(star(4, at: CGPoint(x: 8 * u, y: 8 * u), 7 * u, 1.1 * u))
            context.fillPath()
        }
        repeated(width) { copy in
            copy.contents = under
            let window = CALayer(), flow = CALayer()
            window.frame = CGRect(x: 0, y: 0, width: width, height: h)
            window.mask = sheet(shape, window.frame)
            for index in 0..<(Int(width / period) + 2) {
                flow.addSublayer(sheet(reflection, CGRect(x: CGFloat(index) * period, y: 0, width: period, height: h)))
            }
            window.addSublayer(flow)
            copy.addSublayer(window)
            moves.append((flow, loop("position.x", [0, -period], over: 7)))
            copy.addSublayer(sheet(rim, window.frame))
            for (index, place) in [CGPoint(x: name.left + (name.right - name.left) * 0.22, y: h * 0.76), CGPoint(x: name.right + 14 * u, y: h * 0.5),
                                   CGPoint(x: name.left + (name.right - name.left) * 0.8, y: h * 0.7)].enumerated() {
                let light = sheet(sparkle, CGRect(x: place.x - 8 * u, y: place.y - 8 * u, width: 16 * u, height: 16 * u))
                copy.addSublayer(light)
                moves.append((light, loop("transform.scale", [0, 0, 1, 0, 0], over: 4.5, delay: Double(index) * 1.4)))
            }
        }
    }

    // MARK: Aurora

    private func aurora(_ text: String) {
        let u = unit, h = size.height, w = size.width, colors = colors
        root.addSublayer(shade([(0, Self.rgb(0x02040F)), (0.7, Self.rgb(0x061430)), (1, Self.mix(Self.rgb(0x04101F), colors.top, 0.12))]))
        var dice = dice
        root.addSublayer(sheet(draw(w, h) { context in
            for _ in 0..<Int(w / (7 * u)) {
                let dot = dice.roll(0.4, 1.2) * u
                context.setFillColor(CGColor(gray: 1, alpha: dice.roll(0.2, 0.85)))
                context.fillEllipse(in: CGRect(x: dice.roll(0, w), y: dice.roll(h * 0.2, h), width: dot, height: dot))
            }
        }, whole))
        for (index, pair) in [(colors.top, colors.bottom), (colors.edge, colors.top), (colors.bottom, colors.edge)].enumerated() {
            let wide = max(w, 260 * u) * 1.5
            let light = sheet(curtain(pair.0, pair.1, seed: CGFloat(index) * 2.1, width: wide), CGRect(x: 0, y: 0, width: wide, height: h))
            light.compositingFilter = "plusL"
            light.opacity = 0.85
            root.addSublayer(light)
            let away = wide - w, middle = wide / 2
            moves.append((light, loop("position.x", index == 1 ? [middle - away, middle, middle - away] : [middle, middle - away, middle], over: 46 + Double(index) * 13)))
            let breath = loop("opacity", [1, 0.6, 1, 0.75, 1], over: 9 + Double(index) * 2.7)
            breath.calculationMode = .cubic
            moves.append((light, breath))
        }
        root.addSublayer(strip)
        let name = letters(text, NSFont(name: "AvenirNext-Medium", size: 20), 0.66, spacing: 1.13, from: 18 * u)
        let width = (name.right + 52 * u).rounded(.up)
        let tile = draw(width, h) { context in
            for (blur, color) in [(9, Self.rgb(0x020814, 0.9)), (5, colors.top.copy(alpha: 0.8)!)] as [(CGFloat, CGColor)] {
                context.saveGState()
                context.setShadow(offset: .zero, blur: blur * u, color: color)
                context.setFillColor(CGColor(gray: 1, alpha: 1))
                context.addPath(name.path)
                context.addPath(star(4, at: CGPoint(x: name.right + 18 * u, y: h / 2), 5.5 * u, 1.2 * u))
                context.fillPath()
                context.restoreGState()
            }
            for item in name.loose { BannerArt.plain(context, item.0, item.1, h) }
        }
        repeated(width) { $0.contents = tile }
    }

    /// Hanging light: bright along a wavy lower edge, with rays that fade upwards. Soft, so few pixels are enough.
    private func curtain(_ low: CGColor, _ high: CGColor, seed: CGFloat, width: CGFloat) -> CGImage? {
        let columns = 640, rows = 40, a = Self.parts(low), b = Self.parts(high)
        guard let context = CGContext(data: nil, width: columns, height: rows, bitsPerComponent: 8, bytesPerRow: columns * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        for column in 0..<columns {
            let x = CGFloat(column) / CGFloat(columns) * 2 * .pi
            let base = 0.16 + 0.13 * sin(x * 2 + seed) + 0.07 * sin(x * 5 + seed * 3)
            let glow = max(0, 0.35 + 0.45 * sin(x * 3 + seed * 2) + 0.3 * sin(x * 7 - seed))
            let ray = 0.72 + 0.28 * sin(x * 46 + 3 * sin(x * 9 + seed)) * sin(x * 17 + seed)
            for row in 0..<rows {
                let y = 1 - (CGFloat(row) + 0.5) / CGFloat(rows), up = y - base
                let fall = up < 0 ? max(0, 1 + up / 0.09) : exp(-up / 0.55)
                let light = min(1, glow * ray * fall * 1.7), part = min(1, max(0, up / 0.7)), at = (row * columns + column) * 4
                data[at] = UInt8(255 * light * (a.0 + (b.0 - a.0) * part))
                data[at + 1] = UInt8(255 * light * (a.1 + (b.1 - a.1) * part))
                data[at + 2] = UInt8(255 * light * (a.2 + (b.2 - a.2) * part))
                data[at + 3] = UInt8(255 * light)
            }
        }
        return context.makeImage()
    }

    // MARK: Split-flap

    /// Every few seconds a ripple runs over the board, and each card flips through other letters back to its own.
    private func flap(_ text: String) {
        let u = unit, h = size.height
        root.addSublayer(shade([(0, Self.rgb(0x2A2B2F)), (0.12, Self.rgb(0x17181B)), (1, Self.rgb(0x0C0D0F))]))
        root.addSublayer(strip)
        let card = CGSize(width: 19 * u, height: 25 * u), step = card.width + 1.8 * u
        let board = [" "] + text.map(String.init) + [" "], signs = "ABCDEFGHIKLMNOPRSTUVWXYZ0123456789".map(String.init)
        let width = (CGFloat(board.count) * step + 74 * u).rounded(.up)
        var pictures: [String: CGImage] = [:]
        func picture(_ top: String, _ bottom: String, _ falling: String? = nil, isLow: Bool = false) -> CGImage? {
            let key = "\(top)\n\(bottom)\n\(falling ?? "")\n\(isLow)"
            if let known = pictures[key] { return known }
            let new = flapCard(card, top, bottom, falling, isLow)
            pictures[key] = new
            return new
        }
        var frames: [[CGImage]] = []
        for own in board {
            var now = own, list: [CGImage?] = [picture(own, own)]
            let between = own == " " && size.height > 40 ? [] : [signs[Int(dice.roll(0, CGFloat(signs.count - 1)))], signs[Int(dice.roll(0, CGFloat(signs.count - 1)))]]
            for next in between + [own] where !(own == " ") {
                list += [picture(next, now, now), picture(next, now, next, isLow: true), picture(next, next)]
                now = next
            }
            frames.append(list.compactMap { $0 })
        }
        let sign = draw(66 * u, h) { context in
            BannerArt.write(context, "GATE 07", 8.5 * u, colors.edge, at: CGPoint(x: 10 * u, y: 14.5 * u))
            BannerArt.write(context, "ON TIME", 8.5 * u, colors.accent, at: CGPoint(x: 10 * u, y: 4 * u))
        }
        let cycle = max(7, 3.5 + Double(board.count) * 0.12)
        repeated(width) { copy in
            for (index, list) in frames.enumerated() {
                let cell = sheet(list.first, CGRect(x: CGFloat(index) * step + 3 * u, y: (h - card.height) / 2, width: card.width, height: card.height))
                copy.addSublayer(cell)
                guard list.count > 1 else { continue }
                let flip = CAKeyframeAnimation(keyPath: "contents"), begin = 1.2 + Double(index) * 0.11, tick = 0.05
                flip.values = list
                flip.calculationMode = .discrete
                flip.keyTimes = [0] + (0..<list.count - 1).map { NSNumber(value: (begin + Double($0) * tick) / cycle) } + [1]
                flip.duration = cycle
                flip.repeatCount = .infinity
                flip.isRemovedOnCompletion = false
                moves.append((cell, flip))
            }
            copy.addSublayer(sheet(sign, CGRect(x: CGFloat(board.count) * step, y: 0, width: 66 * u, height: h)))
        }
    }

    /// Two halves with a gap between them. The falling half is seen at an angle, so it looks shorter.
    private func flapCard(_ card: CGSize, _ top: String, _ bottom: String, _ falling: String?, _ isLow: Bool) -> CGImage? {
        let u = unit, middle = card.height / 2
        return draw(card.width, card.height) { context in
            @MainActor func half(_ text: String, upper: Bool, squeeze: CGFloat = 1, dim: CGFloat = 0) {
                context.saveGState()
                context.translateBy(x: 0, y: middle)
                context.scaleBy(x: 1, y: squeeze)
                context.translateBy(x: 0, y: -middle)
                context.clip(to: CGRect(x: 0, y: upper ? middle + 0.35 * u : 0, width: card.width, height: middle - 0.35 * u))
                let face = CGPath(roundedRect: CGRect(origin: .zero, size: card), cornerWidth: 2.4 * u, cornerHeight: 2.4 * u, transform: nil)
                fill(context, face, upper ? [(0, Self.rgb(0x3B3D42)), (1, Self.rgb(0x2B2C30))] : [(0, Self.rgb(0x1F2023)), (1, Self.rgb(0x2A2B2F))],
                     from: upper ? card.height : middle, to: upper ? middle : 0)
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
                let font = NSFont(name: "HelveticaNeue-CondensedBold", size: 23 * u) ?? .boldSystemFont(ofSize: 20 * u)
                let ink = NSColor(cgColor: upper ? colors.top : colors.bottom) ?? .white
                let line = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: ink]), room = line.size()
                line.draw(at: NSPoint(x: (card.width - room.width) / 2, y: middle - font.capHeight / 2 + font.descender))
                NSGraphicsContext.restoreGraphicsState()
                if dim > 0 {
                    context.setFillColor(CGColor(gray: 0, alpha: dim))
                    context.fill(CGRect(origin: .zero, size: card))
                }
                context.restoreGState()
            }
            half(top, upper: true)
            half(bottom, upper: false)
            if let falling { half(falling, upper: !isLow, squeeze: 0.5, dim: isLow ? 0.12 : 0.3) }
        }
    }

    // MARK: Hologram

    private func hud(_ text: String) {
        let u = unit, h = size.height, w = size.width, c = colors
        root.addSublayer(shade([(0, Self.rgb(0x02070D)), (0.5, Self.mix(Self.rgb(0x02070D), c.bottom, 0.22)), (1, Self.rgb(0x02070D))]))
        root.addSublayer(sheet(draw(w, h) { context in
            context.setFillColor(c.bottom.copy(alpha: 0.20)!)
            for x in stride(from: 0, to: w, by: 15 * u) { context.fill(CGRect(x: x, y: 0, width: 0.5 * u, height: h)) }
            for y in stride(from: 0, to: h, by: 7.5 * u) { context.fill(CGRect(x: 0, y: y, width: w, height: 0.5 * u)) }
        }, whole))
        root.addSublayer(strip)
        let name = letters(text, NSFont(name: "DINCondensed-Bold", size: 20), 0.94, spacing: 1.12, from: 20 * u)
        let end = name.right + 6 * u, width = (end + 128 * u).rounded(.up)
        let codes = Array(text.utf8.prefix(4)).map { String(format: "%02X", $0) }.joined(separator: " ")
        let tile = draw(width, h) { context in
            // Lit lines inside the letters, then the glowing outline.
            context.saveGState()
            context.addPath(name.path)
            context.clip()
            context.setFillColor(c.bottom.copy(alpha: 0.7)!)
            context.fill(CGRect(x: 0, y: 0, width: width, height: h))
            context.setFillColor(c.accent.copy(alpha: 0.85)!)
            for y in stride(from: 0, to: h, by: 2 * u) { context.fill(CGRect(x: 0, y: y, width: width, height: 0.9 * u)) }
            context.restoreGState()
            context.saveGState()
            context.setShadow(offset: .zero, blur: 6 * u, color: c.top)
            BannerArt.outline(context, name.path, c.top, 1.2 * u)
            context.restoreGState()
            for item in name.loose { BannerArt.plain(context, item.0, item.1, h) }
            // Corners around the name.
            let frame = CGRect(x: 10 * u, y: 3 * u, width: end - 8 * u, height: h - 6 * u), arm = 5 * u, corners = CGMutablePath()
            for (x, y, dx, dy) in [(frame.minX, frame.minY, 1, 1), (frame.maxX, frame.minY, -1, 1), (frame.minX, frame.maxY, 1, -1), (frame.maxX, frame.maxY, -1, -1)] as [(CGFloat, CGFloat, CGFloat, CGFloat)] {
                corners.addLines(between: [CGPoint(x: x + arm * dx, y: y), CGPoint(x: x, y: y), CGPoint(x: x, y: y + arm * dy)])
            }
            BannerArt.outline(context, corners, c.edge, 1.3 * u)
            BannerArt.write(context, "TARGET LOCK", 6.5 * u, c.edge, at: CGPoint(x: end + 48 * u, y: 17.5 * u))
            BannerArt.write(context, codes, 6.5 * u, c.top, at: CGPoint(x: end + 48 * u, y: 9 * u))
            for index in 0..<16 {
                context.setFillColor((index < 11 ? c.top : c.bottom).copy(alpha: index < 11 ? 0.9 : 0.4)!)
                context.fill(CGRect(x: end + (48 + CGFloat(index) * 3) * u, y: 4 * u, width: 2 * u, height: 3 * u))
            }
        }
        let side = 26 * u, center = CGPoint(x: side / 2, y: side / 2)
        func ring(_ radius: CGFloat, _ gaps: Int, _ color: CGColor, _ line: CGFloat) -> CGImage? {
            draw(side, side) { context in
                context.setLineWidth(line * u)
                context.setStrokeColor(color)
                for part in 0..<gaps {
                    let start = CGFloat(part) * 2 * .pi / CGFloat(gaps)
                    context.addArc(center: center, radius: radius * u, startAngle: start, endAngle: start + 1.45 * .pi / CGFloat(gaps), clockwise: false)
                    context.strokePath()
                }
            }
        }
        let outer = ring(11.5, 3, c.top, 1.1), inner = ring(7.5, 4, c.edge, 1.5)
        let dot = draw(side, side) { context in
            context.setFillColor(c.accent)
            context.fillEllipse(in: CGRect(x: center.x - 2 * u, y: center.y - 2 * u, width: 4 * u, height: 4 * u))
        }
        repeated(width) { copy in
            copy.contents = tile
            let place = CGRect(x: end + 14 * u, y: (h - side) / 2, width: side, height: side)
            for (image, turn, seconds) in [(outer, 1, 9), (inner, -1, 5)] as [(CGImage?, CGFloat, Double)] {
                let wheel = sheet(image, place)
                copy.addSublayer(wheel)
                moves.append((wheel, loop("transform.rotation.z", [0, 2 * .pi * turn], over: seconds)))
            }
            let light = sheet(dot, place)
            copy.addSublayer(light)
            moves.append((light, loop("opacity", [1, 0.3, 1], over: 1.8)))
        }
        // A scanner that sweeps over everything.
        let beam = shade([(0, c.top.copy(alpha: 0)!), (0.9, c.top.copy(alpha: 0.35)!), (1, c.accent.copy(alpha: 0.9)!)], angle: true)
        beam.frame = CGRect(x: -90 * u, y: 0, width: 90 * u, height: h)
        beam.compositingFilter = "plusL"
        root.addSublayer(beam)
        moves.append((beam, loop("position.x", [-45 * u, w + 90 * u], over: Double(w / u) / 230 + 1.5)))
        root.addSublayer(sheet(draw(w, h) { context in
            context.setFillColor(CGColor(gray: 0, alpha: 0.22))
            for y in stride(from: 0, to: h, by: 2 * u) { context.fill(CGRect(x: 0, y: y, width: w, height: 0.7 * u)) }
        }, whole))
    }

    // MARK: Synthwave

    private func synth(_ text: String) {
        let u = unit, h = size.height, w = size.width, c = colors, floor = 10 * u
        root.addSublayer(shade([(0, Self.rgb(0x0B0221)), (0.4, Self.mix(Self.rgb(0x0B0221), c.edge, 0.45)), (0.66, Self.mix(c.edge, c.bottom, 0.6)), (0.67, Self.rgb(0x10032B)), (1, Self.rgb(0x090118))]))
        var dice = dice
        root.addSublayer(sheet(draw(w, h) { context in
            for _ in 0..<Int(w / (12 * u)) {
                let dot = dice.roll(0.5, 1.1) * u
                context.setFillColor(CGColor(gray: 1, alpha: dice.roll(0.3, 0.9)))
                context.fillEllipse(in: CGRect(x: dice.roll(0, w), y: dice.roll(h * 0.6, h), width: dot, height: dot))
            }
            let hills = CGMutablePath()              // far mountains
            var x: CGFloat = 0
            hills.move(to: CGPoint(x: 0, y: floor))
            while x < w {
                hills.addLine(to: CGPoint(x: x + 9 * u, y: floor + dice.roll(3, 8) * u))
                x += dice.roll(16, 26) * u
                hills.addLine(to: CGPoint(x: x, y: floor + dice.roll(0.5, 2) * u))
            }
            hills.addLine(to: CGPoint(x: w, y: floor))
            hills.closeSubpath()
            context.setFillColor(Self.rgb(0x1A0638))
            context.addPath(hills)
            context.fillPath()
            BannerArt.outline(context, hills, c.accent.copy(alpha: 0.7)!, 0.6 * u)
        }, whole))
        // The grid comes closer, in a few steps that repeat.
        let steps = 10
        let frames = (0..<steps).compactMap { step in
            draw(w, floor, scale: size.height > 40 ? 1 : 2) { context in
                context.setStrokeColor(c.bottom.copy(alpha: 0.95)!)
                context.setLineWidth(0.7 * u)
                for line in 0..<5 {
                    let near = pow((CGFloat(line) + CGFloat(step) / CGFloat(steps)) / 5, 1.9)
                    context.move(to: CGPoint(x: 0, y: floor * (1 - near)))
                    context.addLine(to: CGPoint(x: w, y: floor * (1 - near)))
                }
                let reach = Int(w / 2 / (12 * u)) + 1
                for line in -reach...reach {
                    context.move(to: CGPoint(x: w / 2 + CGFloat(line) * 12 * u, y: floor))
                    context.addLine(to: CGPoint(x: w / 2 + CGFloat(line) * 30 * u, y: 0))
                }
                context.strokePath()
            }
        }
        let grid = sheet(frames.first, CGRect(x: 0, y: 0, width: w, height: floor))
        root.addSublayer(grid)
        let roll = CAKeyframeAnimation(keyPath: "contents")
        roll.values = frames
        roll.calculationMode = .discrete
        roll.duration = 0.9
        roll.repeatCount = .infinity
        roll.isRemovedOnCompletion = false
        moves.append((grid, roll))
        root.addSublayer(strip)
        let name = letters(text, NSFont(name: "AvenirNext-Heavy", size: 20), 0.86, spacing: 1.04, lean: 0.2, from: 12 * u, raise: 0.5 * u)
        let width = (name.right + 54 * u).rounded(.up), high = name.baseline + name.capHeight, low = name.baseline
        let tile = draw(width, h) { context in
            context.saveGState()
            context.setShadow(offset: .zero, blur: 7 * u, color: c.bottom)
            BannerArt.outline(context, name.path, Self.rgb(0x17032E), 4.2 * u)
            context.restoreGState()
            BannerArt.outline(context, name.path, c.accent, 1.8 * u)
            fill(context, name.path, [(0, Self.mix(c.accent, .white, 0.2)), (0.42, CGColor(gray: 1, alpha: 1)), (0.5, Self.rgb(0x2A0A4F)), (0.56, c.bottom), (1, c.top)], from: high, to: low)
            for item in name.loose { BannerArt.plain(context, item.0, item.1, h) }
            // The sun, between one name and the next.
            let sun = CGRect(x: name.right + 13 * u, y: 3 * u, width: 25 * u, height: 25 * u)
            context.saveGState()
            context.setShadow(offset: .zero, blur: 6 * u, color: c.bottom)
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            fill(context, CGPath(ellipseIn: sun, transform: nil), [(0, c.top), (1, c.bottom)], from: sun.maxY, to: sun.minY + 4 * u)
            context.setBlendMode(.clear)
            for line in 0..<5 { context.fill(CGRect(x: sun.minX, y: sun.minY + CGFloat(line) * 3 * u + 0.8 * u, width: sun.width, height: (1.7 - CGFloat(line) * 0.25) * u)) }
            context.endTransparencyLayer()
            context.restoreGState()
        }
        repeated(width) { $0.contents = tile }
    }

    // MARK: Brutalist

    private func brutal(_ text: String) {
        let u = unit, h = size.height, w = size.width, c = colors, ink = Self.rgb(0x0A0A0A), paper = Self.rgb(0xFFFDF5)
        root.backgroundColor = c.top
        root.addSublayer(sheet(draw(w, h) { context in
            context.setFillColor(ink.copy(alpha: 0.16)!)
            for x in stride(from: 3 * u, to: w, by: 6 * u) {
                for y in stride(from: 3 * u, to: h, by: 6 * u) { context.fillEllipse(in: CGRect(x: x, y: y, width: 1.1 * u, height: 1.1 * u)) }
            }
        }, whole))
        root.addSublayer(strip)
        let font = NSFont(name: "HelveticaNeue-CondensedBlack", size: 20), papers = [paper, c.bottom, c.accent, c.edge]
        var x = 8 * u, boxes: [(CGRect, CGColor, Lettering)] = []
        for (index, word) in text.split(separator: " ").enumerated() {
            let name = letters(String(word), font, 0.70, spacing: 1.03, from: x + 8 * u, raise: 1 * u)
            boxes.append((CGRect(x: x, y: 5 * u, width: name.right - x + 8 * u, height: 22 * u), papers[index % papers.count], name))
            x = name.right + 17 * u
        }
        let side = 26 * u, width = (x + 74 * u).rounded(.up), arrowLeft = x + 34 * u
        let tile = draw(width, h) { context in
            func block(_ path: CGPath, _ color: CGColor) {
                var drop = CGAffineTransform(translationX: 2.6 * u, y: -2.6 * u)
                context.setFillColor(ink)
                if let shadow = path.copy(using: &drop) { context.addPath(shadow); context.fillPath(); context.setLineJoin(.miter); context.setStrokeColor(ink); context.setLineWidth(2 * u); context.addPath(shadow); context.strokePath() }
                context.setFillColor(color)
                context.addPath(path)
                context.fillPath()
                context.setLineJoin(.miter)
                context.setStrokeColor(ink)
                context.setLineWidth(2 * u)
                context.addPath(path)
                context.strokePath()
            }
            for (box, color, name) in boxes {
                block(CGPath(rect: box, transform: nil), color)
                let parts = Self.parts(color), isDark = parts.0 * 0.3 + parts.1 * 0.59 + parts.2 * 0.11 < 0.5
                context.setFillColor(isDark ? paper : ink)
                context.addPath(name.path)
                context.fillPath()
                for item in name.loose { BannerArt.plain(context, item.0, item.1, h) }
            }
            let arrow = CGMutablePath(), y = 16 * u
            arrow.addLines(between: [(0, -3), (14, -3), (14, -8), (26, 0), (14, 8), (14, 3), (0, 3)].map { CGPoint(x: arrowLeft + $0.0 * u, y: y + $0.1 * u) })
            arrow.closeSubpath()
            block(arrow, c.bottom)
        }
        let burst = draw(side, side) { context in
            let shape = star(9, at: CGPoint(x: side / 2, y: side / 2), 12 * u, 7.5 * u)
            context.setFillColor(c.edge)
            context.addPath(shape)
            context.fillPath()
            context.setLineJoin(.miter)
            context.setStrokeColor(ink)
            context.setLineWidth(1.8 * u)
            context.addPath(shape)
            context.strokePath()
            context.setFillColor(paper)
            context.fillEllipse(in: CGRect(x: side / 2 - 3 * u, y: side / 2 - 3 * u, width: 6 * u, height: 6 * u))
        }
        repeated(width) { copy in
            copy.contents = tile
            let wheel = sheet(burst, CGRect(x: x + 1 * u, y: (h - side) / 2 + 0.5 * u, width: side, height: side))
            copy.addSublayer(wheel)
            moves.append((wheel, loop("transform.rotation.z", [0, -2 * .pi], over: 8)))
        }
    }

    // MARK: Blood bath

    private func blood(_ text: String) {
        let u = unit, h = size.height, w = size.width, c = colors, dark = c.edge, deep = Self.mix(c.edge, .black, 0.6)
        root.addSublayer(shade([(0, Self.mix(deep, c.bottom, 0.12)), (0.5, Self.mix(deep, .black, 0.3)), (1, Self.mix(deep, .black, 0.5))]))
        var dice = dice
        root.addSublayer(sheet(draw(w, h) { context in
            for _ in 0..<Int(w / (34 * u)) {                // splatter on the wall
                let x = dice.roll(0, w), y = dice.roll(h * 0.3, h * 0.9)
                context.setFillColor(c.bottom.copy(alpha: dice.roll(0.25, 0.6))!)
                for index in 0..<9 {
                    let far = index == 0 ? 0 : dice.roll(2, 9) * u, angle = dice.roll(0, 2 * .pi), dot = (index == 0 ? dice.roll(3, 5) : dice.roll(0.5, 2)) * u
                    context.fillEllipse(in: CGRect(x: x + cos(angle) * far - dot / 2, y: y + sin(angle) * far - dot / 2, width: dot, height: dot))
                }
            }
            let edge = CGMutablePath()                       // running down from the top
            edge.move(to: CGPoint(x: 0, y: h))
            var x: CGFloat = 0
            while x < w {
                let wide = dice.roll(3, 6) * u, long = dice.roll(3, 12) * u, gap = dice.roll(4, 11) * u
                edge.addLine(to: CGPoint(x: x, y: h - 1.6 * u))
                edge.addQuadCurve(to: CGPoint(x: x + gap, y: h - 2.6 * u), control: CGPoint(x: x + gap / 2, y: h - 1 * u))
                edge.addLine(to: CGPoint(x: x + gap, y: h - long))
                edge.addArc(center: CGPoint(x: x + gap + wide / 2, y: h - long), radius: wide / 2, startAngle: .pi, endAngle: 0, clockwise: false)
                edge.addLine(to: CGPoint(x: x + gap + wide, y: h - 2.6 * u))
                x += gap + wide
            }
            edge.addLine(to: CGPoint(x: x, y: h))
            edge.closeSubpath()
            fill(context, edge, [(0, Self.mix(c.bottom, dark, 0.45)), (1, dark)], from: h, to: h - 14 * u)
        }, whole))
        root.addSublayer(strip)
        let name = letters(text, NSFont(name: "HelveticaNeue-CondensedBlack", size: 20), 0.84, spacing: 1.06, from: 14 * u, raise: 3 * u)
        let width = (name.right + 40 * u).rounded(.up), low = name.baseline, high = low + name.capHeight
        // Drips start where there really is a letter above.
        var drips: [CGFloat] = []
        for x in stride(from: name.left + 2 * u, to: name.right, by: 3 * u) {
            if name.path.contains(CGPoint(x: x, y: low + 1.2 * u)), drips.last.map({ x - $0 > 10 * u }) ?? true, dice.roll(0, 1) > 0.25 { drips.append(x) }
        }
        let tile = draw(width, h) { context in
            context.saveGState()
            context.setShadow(offset: .zero, blur: 6 * u, color: c.top.copy(alpha: 0.75))
            BannerArt.outline(context, name.path, deep, 2.4 * u)
            context.restoreGState()
            fill(context, name.path, [(0, Self.mix(c.top, c.accent, 0.25)), (0.5, c.top), (1, Self.mix(c.top, c.bottom, 0.65))], from: high, to: low)
            // A wet shine along the upper left edges.
            context.saveGState()
            context.addPath(name.path)
            context.clip()
            var shift = CGAffineTransform(translationX: 0.8 * u, y: -0.9 * u)
            context.addRect(CGRect(x: 0, y: -h, width: width, height: 3 * h))
            if let inner = name.path.copy(using: &shift) { context.addPath(inner) }
            context.setFillColor(c.accent.copy(alpha: 0.9)!)
            context.fillPath(using: .evenOdd)
            context.restoreGState()
            for item in name.loose { BannerArt.plain(context, item.0, item.1, h) }
            // Two bullet-sized drops between the names.
            for (x, y, size) in [(12, 17, 7), (22, 12, 4.5)] as [(CGFloat, CGFloat, CGFloat)] {
                let drop = CGMutablePath(), left = name.right + x * u, bottom = y * u, r = size / 2 * u
                drop.move(to: CGPoint(x: left, y: bottom + size * 1.35 * u))
                drop.addCurve(to: CGPoint(x: left + r, y: bottom), control1: CGPoint(x: left + r * 0.25, y: bottom + r * 1.6), control2: CGPoint(x: left + r, y: bottom + r))
                drop.addArc(center: CGPoint(x: left, y: bottom), radius: r, startAngle: 0, endAngle: .pi, clockwise: true)
                drop.addCurve(to: CGPoint(x: left, y: bottom + size * 1.35 * u), control1: CGPoint(x: left - r, y: bottom + r), control2: CGPoint(x: left - r * 0.25, y: bottom + r * 1.6))
                fill(context, drop, [(0, c.top), (1, c.bottom)], from: bottom + size * u, to: bottom - r)
                context.setFillColor(c.accent)
                context.fillEllipse(in: CGRect(x: left - r * 0.5, y: bottom - r * 0.1, width: r * 0.45, height: r * 0.7))
            }
        }
        let runs = drips.map { x in (x: x, long: dice.roll(4, 7.5) * u, wide: dice.roll(1.5, 2.3) * u, seconds: Double(dice.roll(3.6, 6.4)), delay: Double(dice.roll(0, 6))) }
        repeated(width) { copy in
            for run in runs {
                // Runs down, lets go of a drop, and dries up.
                let stream = CALayer(), start = low + 1.2 * u
                stream.backgroundColor = Self.mix(c.top, c.bottom, 0.5)
                stream.cornerRadius = run.wide / 2
                stream.anchorPoint = CGPoint(x: 0.5, y: 1)
                stream.bounds = CGRect(x: 0, y: 0, width: run.wide, height: run.long)
                stream.position = CGPoint(x: run.x, y: start)
                copy.addSublayer(stream)
                let grow = loop("bounds.size.height", [run.wide, run.long * 0.5, run.long, run.long * 0.75, run.wide], over: run.seconds, delay: run.delay)
                grow.keyTimes = [0, 0.35, 0.6, 0.72, 1]
                moves.append((stream, grow))
                let drop = CALayer(), dot = run.wide * 1.35
                drop.backgroundColor = Self.mix(c.top, c.bottom, 0.4)
                drop.cornerRadius = dot / 2
                drop.bounds = CGRect(x: 0, y: 0, width: dot, height: dot * 1.25)
                drop.position = CGPoint(x: run.x, y: start - run.long)
                copy.addSublayer(drop)
                let fall = loop("position.y", [start, start - run.long * 0.5, start - run.long, -4 * u, -4 * u], over: run.seconds, delay: run.delay)
                fall.keyTimes = [0, 0.35, 0.6, 0.74, 1]
                moves.append((drop, fall))
            }
            copy.addSublayer(sheet(tile, CGRect(x: 0, y: 0, width: width, height: h)))
        }
        // The bath: two waves against each other, in front of the letters.
        let period = 96 * u, deepness = 9 * u
        for (index, color) in [Self.mix(c.bottom, dark, 0.35), Self.mix(c.top, c.bottom, 0.75)].enumerated() {
            let level = (index == 0 ? 4.6 : 3) * u, phase = CGFloat(index) * 1.9
            let wave = draw(period, deepness) { context in
                let line = CGMutablePath()
                line.addLines(between: stride(from: -2 * u, through: period + 2 * u, by: 0.5 * u).map { x in
                    let at = x / period * 2 * .pi
                    return CGPoint(x: x, y: level + (sin(at + phase) * 1.1 + sin(at * 3 + phase * 2) * 0.55) * u)
                })
                let body = CGMutablePath()
                body.addPath(line)
                body.addLine(to: CGPoint(x: period + 2 * u, y: -1))
                body.addLine(to: CGPoint(x: -2 * u, y: -1))
                body.closeSubpath()
                context.setAlpha(index == 0 ? 0.9 : 0.94)
                fill(context, body, [(0, color), (1, dark)], from: level + 1.5 * u, to: 0)
                BannerArt.outline(context, line, c.accent.copy(alpha: index == 0 ? 0.35 : 0.75)!, 0.6 * u)
            }
            let sea = CALayer()
            sea.anchorPoint = .zero
            for part in 0..<(Int(w / period) + 2) {
                sea.addSublayer(sheet(wave, CGRect(x: CGFloat(part) * period, y: 0, width: period, height: deepness)))
            }
            root.addSublayer(sea)
            moves.append((sea, loop("position.x", index == 0 ? [-period, 0] : [0, -period], over: index == 0 ? 9 : 6)))
        }
    }
}
