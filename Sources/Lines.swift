// Lines that fill the empty end of the Touch Bar. They follow the song that plays, the keys you
// press and a finger. Core Animation moves them; the app only tells it how loud the song is.
import AppKit
import Combine
import SwiftUI

enum LineStyle: String, CaseIterable, Identifiable {
    case siri, glow, waves, strings, pulse
    case bars, scope, ocean, fire, alchemy, battery      // like the old music players
    static let modern: [LineStyle] = [.siri, .glow, .waves, .strings, .pulse]
    static let classics: [LineStyle] = [.bars, .scope, .ocean, .fire, .alchemy, .battery]
    var isPainted: Bool { Self.classics.contains(self) }
    var id: String { rawValue }
    var name: String {
        switch self {
        case .siri: return "Siri"
        case .glow: return "Glow"
        case .waves: return "Waves"
        case .strings: return "Strings"
        case .pulse: return "Heartbeat"
        case .bars: return "Bars"
        case .scope: return "Scope"
        case .ocean: return "Ocean Mist"
        case .fire: return "Fire Storm"
        case .alchemy: return "Alchemy"
        case .battery: return "Battery"
        }
    }
    var help: String {
        switch self {
        case .siri: return "Lights swell around a line, each with its own part of the song."
        case .glow: return "Soft colours flow into each other and light up on the beat."
        case .waves: return "They rise with the song, and with every key."
        case .strings: return "The beat plucks them. So do keys, and a finger across them."
        case .pulse: return "Every beat and every key travels along the line."
        case .bars: return "The equalizer, with caps that hang and fall."
        case .scope: return "The sound wave itself, as on an oscilloscope."
        case .ocean: return "Bass rolls out from the middle, with mist behind it."
        case .fire: return "The louder the song, the higher it burns."
        case .alchemy: return "Light that gets stirred, stretched and swallowed again."
        case .battery: return "Turning petals that charge up with the bass."
        }
    }
    var hasLights: Bool { self == .siri || self == .glow }
}

enum LinePaint: String, CaseIterable, Identifiable {
    case intelligence, classic, neon, theme, art
    var id: String { rawValue }
    var name: String {
        switch self {
        case .intelligence: return "Intelligence"
        case .classic: return "Classic"
        case .neon: return "Neon"
        case .theme: return "Theme"
        case .art: return "Album cover"
        }
    }

    /// Its colours side by side, for a menu on the Touch Bar.
    @MainActor var swatch: NSImage {
        let colors = colors
        return NSImage(size: NSSize(width: 22, height: 16), flipped: false) { rect in
            NSBezierPath(roundedRect: rect, xRadius: 5, yRadius: 5).addClip()
            NSGradient(colors: colors)?.draw(in: rect, angle: 0)
            return true
        }
    }

    private static func rgb(_ hex: Int) -> NSColor {
        NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
    }

    @MainActor var colors: [NSColor] {
        let base: NSColor?
        switch self {
        case .neon: return [0x00E6FF, 0xFF2BD6, 0xFCEE0A, 0x8C61FF].map(Self.rgb)
        case .classic: return [0x2BE04A, 0xF7E325, 0xFF3B22, 0x2F8BFF].map(Self.rgb)
        case .intelligence: base = nil
        case .theme: base = Themes.shared.current.accent
        case .art: base = NowPlaying.shared.tint
        }
        // Blue, violet, pink, orange, and back round through lilac and sky.
        guard let base else { return [0x2F7BFF, 0xA44CFF, 0xFF3F8E, 0xFF8A3D, 0xC86BFF, 0x35C8FF].map(Self.rgb) }
        return [(0, 0), (0.45, 0), (0.7, 0), (0, 0.25)].map { white, black in
            (base.blended(withFraction: white, of: .white) ?? base).blended(withFraction: black, of: .black) ?? base
        }
    }
}

@MainActor
final class LinesView: NSView {
    /// What moves them at the moment: nothing, a made-up sway, or the song itself.
    private enum Drive { case none, sway, song }

    // A holder stretches with the sound. What is in it drifts, and sways when the song can't be heard.
    private let holders = (0..<6).map { _ in CALayer() }
    private let lines = (0..<4).map { _ in CAShapeLayer() }
    private let lights = (0..<6).map { _ in CALayer() }
    private let core = CAGradientLayer()             // the bright line in the middle of the lights
    private let coreHolder = CALayer()
    private let fade = CAGradientLayer()
    private let canvas = CALayer()                   // for the styles that are painted
    private var painter: Painter?
    private var painting: Timer?
    private var latest = SoundPicture()
    private var latestAt = 0.0
    private var pushes: [(place: Float, size: Float)] = []       // from keys and fingers
    /// Fills the whole Touch Bar, or a page of the screen island.
    var isExpanded = false
    /// With these, a tap does something, and a hold with one or two fingers offers something.
    var tapped: (() -> Void)?
    var hold: (() -> HoldContent?)?
    var holdWithTwo: (() -> HoldContent?)?
    private var holdTimer: Timer?
    private enum Finger { case up, down, sliding, holding, done }
    private var finger = Finger.up
    private var fingerCount = 0                      // the most at once during this touch
    private var leader: (NSCopying & NSObjectProtocol)?
    private var style = LineStyle.siri
    private var colors: [NSColor] = []
    private var monitors: [Any] = []
    private var music: AnyCancellable?
    private var calm: DispatchWorkItem?
    private var drive = Drive.none
    private var songCheck: Timer?
    private var isDozing = false
    private var drawnFor = CGSize.zero
    private var next = 0
    private var lastPluck = 0.0
    private var lastX: CGFloat = 0
    private var plucked = [Double](repeating: 0, count: 6)      // what keys and fingers add while the song plays

    private static let lengths: [CGFloat] = [150, 110, 190, 130]      // of one wave
    private static let sways: [[Double]] = [
        [0.5, 1.5, 0.7, 1.8, 0.4, 1.3, 0.5], [1.4, 0.5, 1.7, 0.8, 1.5, 0.3, 1.4],
        [0.8, 1.7, 0.4, 1.2, 0.9, 1.8, 0.8], [1.6, 0.6, 1.2, 0.4, 1.8, 0.8, 1.6],
    ]
    // The lights: where they are, how wide, and which part of the song they follow. Bass in the middle.
    private static let places: [CGFloat] = [0.50, 0.33, 0.67, 0.20, 0.80, 0.52]
    private static let widths: [CGFloat] = [0.60, 0.44, 0.44, 0.36, 0.36, 0.30]
    private static let bands = [0, 1, 0, 2, 1, 2]

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        allowedTouchTypes = [.direct]
        for (index, holder) in holders.enumerated() {
            if index < lines.count {
                let line = lines[index]
                line.fillColor = nil
                line.lineCap = .round
                line.lineJoin = .round
                line.opacity = 0.95
                holder.addSublayer(line)
            }
            holder.addSublayer(lights[index])
            holder.compositingFilter = "plusL"           // light adds up where they overlap
            layer?.addSublayer(holder)
        }
        core.startPoint = CGPoint(x: 0, y: 0.5)
        core.endPoint = CGPoint(x: 1, y: 0.5)
        coreHolder.addSublayer(core)
        coreHolder.compositingFilter = "plusL"
        layer?.addSublayer(coreHolder)
        layer?.addSublayer(canvas)
        fade.colors = [NSColor.clear, .black, .black, .clear].map(\.cgColor)
        fade.locations = [0, 0.1, 0.9, 1]
        fade.startPoint = CGPoint(x: 0, y: 0.5)
        fade.endPoint = CGPoint(x: 1, y: 0.5)
        layer?.mask = fade
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("Live lines")
    }
    required init?(coder: NSCoder) { nil }

    // MARK: What moves them

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        music = nil
        calm?.cancel()
        holdTimer?.invalidate()
        painting?.invalidate()
        painting = nil
        setDrive(.none)
        guard window != nil else { return }
        if Prefs.shared.linesTyping {
            // Only that a key went down matters. Which one is never looked at.
            let pressed: (NSEvent) -> Void = { [weak self] event in
                let isRepeat = event.isARepeat
                MainActor.assumeIsolated { if !isRepeat { self?.pluck() } }
            }
            // Other apps' keys need the Accessibility permission. Without it macOS just sends none.
            if let global = NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: pressed) { monitors.append(global) }
            if let local = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { pressed($0); return $0 }) { monitors.append(local) }
        }
        music = NowPlaying.shared.objectWillChange.receive(on: DispatchQueue.main).sink { [weak self] _ in
            MainActor.assumeIsolated { self?.follow() }
        }
        drawnFor = .zero                     // a layer loses its animations when it leaves a window
        needsLayout = true
    }

    override func touchesBegan(with event: NSEvent) {
        let down = fingers(event)
        if finger == .up, let first = down.first {
            finger = .down
            leader = first.identity
            slide(to: first.location(in: self).x, isNew: true)
        }
        guard finger == .down else { return }
        fingerCount = max(fingerCount, down.count)
        waitForHold()                        // a second finger gets the full time too
    }

    override func touchesMoved(with event: NSEvent) {
        guard let x = position(event) else { return }
        switch finger {
        case .up, .done: return
        case .holding: HoldPopup.current?.move(to: convert(NSPoint(x: x, y: 0), to: nil).x)
        case .down where abs(x - lastX) <= (fingerCount > 1 ? 14 : 8): return      // two fingers are less steady
        case .down, .sliding:
            finger = .sliding
            holdTimer?.invalidate()
            slide(to: x, isNew: false)
        }
    }

    override func touchesEnded(with event: NSEvent) {
        holdTimer?.invalidate()
        let was = finger
        finger = .done                       // what the other finger still does no longer counts
        if fingers(event).isEmpty { letGo() }
        if was == .holding { HoldPopup.current?.release() } else if was == .down, fingerCount < 2 { tapped?() }
        if finger == .up { fingerCount = 0 }
    }

    override func touchesCancelled(with event: NSEvent) {
        holdTimer?.invalidate()
        if finger == .holding { HoldPopup.current?.close() }
        letGo()
        fingerCount = 0
    }

    private func letGo() {
        finger = .up
        leader = nil
    }

    private func waitForHold() {
        holdTimer?.invalidate()
        guard hold != nil else { return }
        let timer = Timer(timeInterval: 0.35, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.held() } }
        RunLoop.main.add(timer, forMode: .common)
        holdTimer = timer
    }

    private func held() {
        guard finger == .down, let content = fingerCount > 1 ? (holdWithTwo ?? hold)?() : hold?(),
              HoldPopup.open(content, from: self, at: convert(NSPoint(x: lastX, y: 0), to: nil).x) else { return }
        finger = .holding
    }

    /// The fingers on the lines right now.
    private func fingers(_ event: NSEvent) -> [NSTouch] {
        event.touches(matching: .touching, in: self).filter { $0.type == .direct }
    }

    /// Where the first finger is. The second one only counts for what a hold offers.
    private func position(_ event: NSEvent) -> CGFloat? {
        fingers(event).first { $0.identity.isEqual(leader) }?.location(in: self).x
    }

    // The pointer does the same in the Settings window.
    override func mouseDown(with event: NSEvent) { slide(to: convert(event.locationInWindow, from: nil).x, isNew: true) }
    override func mouseDragged(with event: NSEvent) { slide(to: convert(event.locationInWindow, from: nil).x, isNew: false) }

    private func slide(to x: CGFloat, isNew: Bool) {
        guard isNew || abs(x - lastX) > 16 else { return }
        lastX = x
        pluck(at: min(bounds.width - 12, max(12, x)))
    }

    // MARK: Drawing

    override func layout() {
        super.layout()
        guard window != nil, bounds.width > 1, bounds.size != drawnFor else { return }
        drawnFor = bounds.size
        style = Prefs.shared.linesStyle
        setDrive(.none)
        painter = nil
        canvas.contents = nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fade.frame = bounds
        fade.locations = isExpanded ? [0, 0.015, 0.985, 1] : [0, 0.1, 0.9, 1]
        canvas.frame = bounds
        canvas.isHidden = !style.isPainted
        holders.forEach { $0.isHidden = style.isPainted }
        for (index, holder) in holders.enumerated() {
            holder.removeAllAnimations()
            holder.transform = CATransform3DMakeScale(1, rest, 1)
            let isString = style == .strings
            holder.position = CGPoint(x: 0, y: isString ? bounds.height * (0.2 + 0.2 * CGFloat(index)) : bounds.midY)
            lights[index].isHidden = !style.hasLights
            lights[index].removeAllAnimations()
            // The glow is larger than the bar, so no edge ever shows.
            let size = CGSize(width: bounds.width * Self.widths[index] * (style == .glow ? 1.25 : 1),
                              height: bounds.height * (style == .glow ? 1.9 : 1))
            lights[index].bounds = CGRect(origin: .zero, size: size)
            lights[index].position = CGPoint(x: bounds.width * Self.places[index], y: 0)
            guard index < lines.count else { continue }
            let line = lines[index]
            line.isHidden = style.hasLights
            line.removeAllAnimations()
            line.position = .zero
            line.lineWidth = style == .waves ? 2.4 : 1.6      // flat waves are drawn thinner too
            switch style {
            case .waves: line.path = wave(index)
            case .strings: line.path = string(bend: 0, at: bounds.midX)
            case .pulse: line.path = beat(at: -60, height: 1)
            default: line.path = nil
            }
        }
        coreHolder.isHidden = style != .siri
        coreHolder.position = CGPoint(x: 0, y: bounds.midY)
        coreHolder.opacity = 0.75
        // Three times as long as the view, with the colours in it three times, so it can flow without a seam.
        core.removeAllAnimations()
        core.anchorPoint = CGPoint(x: 0, y: 0.5)
        core.bounds = CGRect(x: 0, y: 0, width: bounds.width * 3, height: 1.4)
        core.position = .zero
        CATransaction.commit()
        colors = []
        follow()
    }

    private var unit: CGFloat { bounds.height / 30 }

    /// How tall they are while nothing happens.
    private var rest: CGFloat {
        switch style {
        case .siri: return 0.16
        case .glow: return 0.55
        case .waves: return 0.32
        default: return 1
        }
    }

    /// The colours, again only when they are different.
    private func paint() {
        let new = Prefs.shared.linesPaint.colors
        guard new != colors else { return }
        colors = new
        let color = { (index: Int) in new[index % new.count] }
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.4)
        for (index, line) in lines.enumerated() { line.strokeColor = color(index).cgColor }
        if style.hasLights {
            for (index, light) in lights.enumerated() { light.contents = style == .siri ? Self.lobe(color(index)) : Self.cloud(color(index)) }
        }
        let bright = new.map { $0.blended(withFraction: 0.45, of: .white) ?? $0 }
        if style.isPainted {
            painter = Painter(style: style, size: bounds.size, colors: new, isClassic: Prefs.shared.linesPaint == .classic)
            paintFrame()
        }
        core.colors = (bright + bright + bright + [bright[0]]).map(\.cgColor)
        CATransaction.commit()
    }

    /// One of Siri's lights: pointed at both ends, round in the middle, the same above and below.
    private static func lobe(_ color: NSColor) -> CGImage? {
        picture(color, width: 160, height: 60) { x, y in
            let edge = pow(1 - x * x, 2.4)                          // how high it reaches here
            guard edge > 0.001 else { return 0 }
            let depth = abs(y) / edge
            let inside = 1 - min(1, max(0, (depth - 0.45) / 0.55))
            return (0.30 + 0.55 * (1 - min(1, depth))) * inside * inside * (3 - 2 * inside)
        }
    }

    private static func cloud(_ color: NSColor) -> CGImage? {
        picture(color, width: 120, height: 60) { x, y in
            let far = min(1, (x * x + y * y).squareRoot())
            return 0.85 * pow(cos(far * .pi / 2), 2)
        }
    }

    /// Draws a colour with an opacity that depends on the place, from -1 to 1 both ways.
    private static func picture(_ color: NSColor, width: Int, height: Int, _ opacity: (Double, Double) -> Double) -> CGImage? {
        guard let color = color.usingColorSpace(.sRGB), let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let parts = [color.redComponent, color.greenComponent, color.blueComponent].map(Double.init)
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        for row in 0..<height {
            for column in 0..<width {
                let alpha = opacity((Double(column) + 0.5) / Double(width) * 2 - 1, (Double(row) + 0.5) / Double(height) * 2 - 1)
                let at = (row * width + column) * 4
                for part in 0..<3 { pixels[at + part] = UInt8(parts[part] * alpha * 255) }
                pixels[at + 3] = UInt8(alpha * 255)
            }
        }
        return pixels.withUnsafeMutableBytes { bytes in
            CGContext(data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage()
        }
    }

    /// Two waves longer than the view, so it can drift by one without showing its end.
    private func wave(_ index: Int) -> CGPath {
        let path = CGMutablePath(), length = Self.lengths[index]
        for x in stride(from: CGFloat(0), through: bounds.width + length * 2, by: 4) {
            let turn = x / length * 2 * .pi
            // The second, smaller wave fits a whole number of times, so the drift has no seam.
            let y = (sin(turn + CGFloat(index)) + 0.35 * sin(turn * 2 + CGFloat(index) * 2)) * 10 * unit
            if x == 0 { path.move(to: CGPoint(x: x, y: y)) } else { path.addLine(to: CGPoint(x: x, y: y)) }
        }
        return path
    }

    private func string(bend: CGFloat, at x: CGFloat) -> CGPath {
        let path = CGMutablePath(), width = bounds.width
        path.move(to: .zero)
        path.addCurve(to: CGPoint(x: x, y: bend), control1: CGPoint(x: x * 0.5, y: 0), control2: CGPoint(x: x * 0.7, y: bend))
        path.addCurve(to: CGPoint(x: width, y: 0), control1: CGPoint(x: x + (width - x) * 0.3, y: bend),
                      control2: CGPoint(x: x + (width - x) * 0.5, y: 0))
        return path
    }

    /// A flat line with one heartbeat in it. Two of these blend into a moving beat.
    private func beat(at x: CGFloat, height: CGFloat) -> CGPath {
        let path = CGMutablePath()
        path.move(to: CGPoint(x: -100, y: 0))
        for (dx, y) in [(-15, 0), (-10, 3), (-6, 0), (-3, -4), (0, 13), (4, -11), (7, 0), (12, 4), (17, 0)] as [(CGFloat, CGFloat)] {
            path.addLine(to: CGPoint(x: x + dx, y: y * height * unit))
        }
        path.addLine(to: CGPoint(x: bounds.width + 100, y: 0))
        return path
    }

    // MARK: Keys and fingers

    /// Something happened: a key, or a finger at `x`.
    func pluck(at x: CGFloat? = nil) {
        let now = CACurrentMediaTime()
        guard window != nil, drawnFor != .zero, now - lastPluck > 0.03 else { return }
        lastPluck = now
        next += 1
        if Motion.isReduced {
            let glow = CABasicAnimation(keyPath: "opacity")
            glow.fromValue = 0.4
            glow.duration = 0.3
            holders[next % lines.count].add(glow, forKey: "glow")
            return
        }
        let place = x ?? .random(in: 0.12...0.88) * bounds.width
        switch style {
        case .siri, .glow, .waves:
            flow()
            for (index, holder) in holders.enumerated() {
                // The lights closest to it rise most.
                let away = style == .waves ? 0 : abs(place / bounds.width - Self.places[index])
                let push = Double(max(0.15, 1 - away * 2.6)) * (style == .waves ? 0.2 : 0.42)
                if drive == .song {
                    plucked[index] = min(0.6, plucked[index] + push)
                } else {
                    rise(holder, by: CGFloat(push), lasting: 1.5 + 0.15 * Double(index))
                }
            }
            stopFlowing(after: 4)
        case .strings:
            vibrate(next % lines.count, at: place, by: 7)
            vibrate((next + 1) % lines.count, at: place, by: 3)
        case .pulse:
            lines[next % lines.count].add(travel(from: x ?? -20), forKey: "beat")
        default:
            pushes.append((Float(place / bounds.width), 0.9))
            startPainting()
        }
    }

    private func rise(_ holder: CALayer, by push: CGFloat, lasting: Double) {
        let height = (holder.presentation()?.value(forKeyPath: "transform.scale.y") as? CGFloat) ?? base
        let rise = CAKeyframeAnimation(keyPath: "transform.scale.y")
        rise.values = [height, min(1, height + push), base].map { NSNumber(value: Double($0)) }
        rise.keyTimes = [0, 0.07, 1]
        rise.timingFunctions = [.init(name: .easeOut), .init(name: .easeOut)]
        rise.duration = lasting
        holder.add(rise, forKey: "rise")
    }

    private func vibrate(_ index: Int, at x: CGFloat, by size: CGFloat) {
        let swing = CAKeyframeAnimation(keyPath: "path")
        swing.values = swings(at: x, by: size)
        swing.duration = 0.95
        lines[index].add(swing, forKey: "swing")
    }

    private func swings(at x: CGFloat, by size: CGFloat) -> [CGPath] {
        (0..<18).map { step in
            let size = size * unit * CGFloat(exp(-Double(step) * 0.19)) * (step % 2 == 0 ? 1 : -1)
            return string(bend: step == 17 ? 0 : size, at: x)
        }
    }

    private func travel(from start: CGFloat, height: CGFloat = 1) -> CABasicAnimation {
        let move = CABasicAnimation(keyPath: "path")
        move.fromValue = beat(at: start, height: height)
        move.toValue = beat(at: bounds.width + 20, height: height)
        move.duration = max(0.35, Double(bounds.width + 20 - start) / 260)
        return move
    }

    // MARK: Music

    /// Starts or stops with the music, and takes over its colours.
    private func follow() {
        guard drawnFor != .zero, window != nil else { return }
        paint()
        let plays = NowPlaying.shared.isPlaying && Prefs.shared.linesMusic && !Motion.isReduced
        if !plays { setDrive(.none) } else if drive == .none {
            // The sway only shows until the first sound comes in, or when macOS lets nothing through.
            setDrive(.sway)
            guard Prefs.shared.linesBeat, Beat.isPossible else { return }
            listen()
            songCheck = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    // macOS turns the Touch Bar off without input. No need to listen then.
                    let isDark = self.window?.styleMask.contains(.titled) == false && Saver.idleSeconds > 80
                    if isDark != self.isDozing { if isDark { self.doze() } else { self.listen() } }
                    guard self.drive == .song, CACurrentMediaTime() - Beat.shared.lastHeard > 2 else { return }
                    self.setDrive(.sway)
                }
            }
            songCheck?.tolerance = 0.5
        }
    }

    private func listen() {
        isDozing = false
        Beat.shared.add(self) { [weak self] in self?.hear($0) }
    }

    private func doze() {
        isDozing = true
        Beat.shared.remove(self)
    }

    private func setDrive(_ new: Drive) {
        if new == .none {
            Beat.shared.remove(self)
            songCheck?.invalidate()
            songCheck = nil
        }
        guard new != drive else { return }
        drive = new
        plucked = plucked.map { _ in 0 }
        (lines as [CALayer] + lights).forEach { $0.removeAnimation(forKey: "music") }
        holders.forEach { $0.removeAnimation(forKey: "rise") }
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.5)
        if [.siri, .glow, .waves].contains(style) { holders.forEach { $0.transform = CATransform3DMakeScale(1, base, 1) } }
        coreHolder.opacity = 0.75
        CATransaction.commit()
        switch new {
        case .none: stopFlowing(after: 1)
        case .song: flow()
        case .sway:
            flow()
            sway()
        }
        if new != .none { startPainting() }
    }

    /// The height they fall back to.
    private var base: CGFloat { drive == .sway ? (style == .siri ? 0.42 : max(rest, 0.55)) : rest }

    /// One reading of the song.
    private func hear(_ sound: Sound) {
        guard window != nil, drawnFor != .zero else { return }
        if drive == .sway { setDrive(.song) }
        guard drive == .song else { return }
        latest = sound.picture
        latestAt = CACurrentMediaTime()
        switch style {
        case .siri, .glow, .waves:
            CATransaction.begin()
            CATransaction.setAnimationDuration(0.07)
            CATransaction.setAnimationTimingFunction(.init(name: .linear))
            for (index, holder) in holders.enumerated() {
                let part = Self.bands[index], loud = sound.band(part) * [1, 0.85, 0.75][part]
                plucked[index] *= 0.88
                let height = Double(rest) + (1 - Double(rest)) * min(1, loud + plucked[index])
                holder.transform = CATransform3DMakeScale(1, CGFloat(height), 1)
            }
            if style == .siri { coreHolder.opacity = Float(0.45 + 0.55 * sound.all) }
            if style == .glow {
                for (index, light) in lights.enumerated() { light.opacity = Float(0.35 + 0.65 * sound.band(Self.bands[index])) }
            }
            CATransaction.commit()
        case .strings:
            if sound.isKick { vibrate(next % 2, at: .random(in: 0.3...0.7) * bounds.width, by: 7) }
            if sound.isSnare { vibrate(2 + next % 2, at: .random(in: 0.15...0.85) * bounds.width, by: 4.5) }
            if sound.isKick || sound.isSnare { next += 1 }
        case .pulse:
            guard sound.isKick || sound.isSnare else { return }
            next += 1
            lines[next % lines.count].add(travel(from: -20, height: sound.isKick ? 1 : 0.5), forKey: "beat")
        default: break                       // painted 30 times a second, see below
        }
    }

    /// Without the song itself: a rhythm of their own.
    private func sway() {
        switch style {
        case .siri, .glow, .waves:
            let layers: [CALayer] = style == .waves ? lines : lights
            for (index, layer) in layers.enumerated() {
                let sway = CAKeyframeAnimation(keyPath: "transform.scale.y")
                // As number objects. Handing Core Animation the constant list itself crashed when it was freed.
                sway.values = Self.sways[index % 4].map { NSNumber(value: $0) }
                sway.calculationMode = .cubic
                sway.duration = [2.3, 1.7, 3.1, 2.6, 2.0, 2.9][index]
                sway.repeatCount = .infinity
                layer.add(sway, forKey: "music")
            }
        case .strings:
            for (index, line) in lines.enumerated() {
                let play = CAKeyframeAnimation(keyPath: "path")
                play.values = [0.3, 0.7, 0.5, 0.2].flatMap { place -> [CGPath] in
                    swings(at: bounds.width * (index % 2 == 0 ? place : 1 - place), by: 4.5)
                }
                play.duration = [3.6, 3.0, 4.2, 3.3][index]
                play.repeatCount = .infinity
                line.add(play, forKey: "music")
            }
        case .pulse:
            for (index, line) in lines.enumerated() {
                let move = travel(from: -20, height: [1, 0.55, 0.85, 0.4][index])
                let rhythm = CAAnimationGroup()
                rhythm.animations = [move]
                rhythm.duration = max(2.4, move.duration + 0.2)
                rhythm.repeatCount = .infinity
                rhythm.timeOffset = rhythm.duration * [0, 0.12, 0.5, 0.62][index]     // lub-dub
                line.add(rhythm, forKey: "music")
            }
        default: break
        }
    }

    // MARK: Painted styles

    private func startPainting() {
        guard style.isPainted, painting == nil, window != nil, !Motion.isReduced else { return }
        let timer = Timer(timeInterval: 1 / 30, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.paintFrame() } }
        timer.tolerance = 0.004
        RunLoop.main.add(timer, forMode: .common)
        painting = timer
    }

    private func paintFrame() {
        guard let painter, window != nil else {
            painting?.invalidate()
            painting = nil
            return
        }
        guard !isDozing || drive == .none else { return }
        var sound = SoundPicture()
        let now = CACurrentMediaTime()
        if drive == .song, now - latestAt < 0.3 { sound = latest } else if drive == .sway { sound = .madeUp(at: now) }
        for push in pushes {
            for index in sound.spectrum.indices {
                let away = (Float(index) / Float(sound.spectrum.count) - push.place) * 14
                sound.spectrum[index] = min(1, sound.spectrum[index] + push.size * exp(-away * away))
            }
            sound.low = min(1, sound.low + push.size * 0.6)
            for index in sound.wave.indices {
                let x = Float(index) / Float(sound.wave.count), away = (x - push.place) * 9
                sound.wave[index] += sin(x * 140 + Float(now.truncatingRemainder(dividingBy: 100)) * 20) * push.size * exp(-away * away)
            }
        }
        pushes = pushes.map { ($0.place, $0.size * 0.84) }.filter { $0.size > 0.02 }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        canvas.contents = painter.paint(sound)
        CATransaction.commit()
        // Quiet, and everything has come to rest.
        if drive == .none, pushes.isEmpty, painter.isStill {
            painting?.invalidate()
            painting = nil
        }
    }

    // MARK: Flowing sideways

    private func flow() {
        func move(_ layer: CALayer, _ values: [CGFloat], _ duration: Double) {
            guard layer.animation(forKey: "flow") == nil else { return }
            let flow = CAKeyframeAnimation(keyPath: "position.x")
            flow.values = values.map { NSNumber(value: Double($0)) }
            flow.duration = duration
            flow.repeatCount = .infinity
            if values.count > 2 { flow.calculationMode = .cubic }
            layer.add(flow, forKey: "flow")
        }
        if style == .waves {
            for (index, line) in lines.enumerated() {
                let length = Self.lengths[index], start = line.position.x.truncatingRemainder(dividingBy: length)
                move(line, [start, start - length], [3.4, 2.9, 5.2, 4.1][index])
            }
        } else if style.hasLights {
            let reach = bounds.width * (style == .glow ? 0.22 : 0.12)
            for (index, light) in lights.enumerated() {
                // From where it stopped, to both sides of its place, and back.
                let now = light.position.x, home = bounds.width * Self.places[index], side: CGFloat = index % 2 == 0 ? 1 : -1
                move(light, [now, home + reach * side, home - reach * side * 0.8, home + reach * side * 0.4, now], [6.1, 7.3, 5.4, 8.2, 6.7, 4.6][index])
            }
            if style == .siri { move(core, [core.position.x, core.position.x - bounds.width], 5) }
        }
    }

    /// Nothing has happened for a while, so stop where they are.
    private func stopFlowing(after seconds: Double) {
        calm?.cancel()
        guard drive == .none else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.drive == .none else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for layer in self.lines as [CALayer] + self.lights + [self.core] where layer.animation(forKey: "flow") != nil {
                layer.position.x = layer.presentation()?.position.x ?? layer.position.x
                layer.removeAnimation(forKey: "flow")
            }
            // One round further looks the same, and keeps enough of the line ahead.
            self.core.position.x = self.core.position.x.truncatingRemainder(dividingBy: self.bounds.width)
            CATransaction.commit()
        }
        calm = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }
}

/// The same view for the Settings window. It is drawn again when its style or colours change.
struct LinesPicture: View {
    @ObservedObject private var prefs = Prefs.shared
    var isExpanded = false
    private struct Lines: NSViewRepresentable {
        let isExpanded: Bool
        func makeNSView(context: Context) -> LinesView {
            let view = LinesView()
            view.isExpanded = isExpanded
            return view
        }
        func updateNSView(_ view: LinesView, context: Context) {}
    }
    var body: some View {
        Lines(isExpanded: isExpanded).id("\(prefs.linesStyle)\(prefs.linesPaint)\(prefs.linesTyping)\(prefs.linesMusic)\(prefs.linesBeat)\(prefs.theme)")
            .accessibilityHidden(true)
    }
}
