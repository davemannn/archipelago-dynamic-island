// Lines that fill the empty end of the Touch Bar. They move when you type, while music plays, and
// under a finger. Core Animation does all the moving, so the app itself does nothing per frame.
import AppKit
import Combine
import SwiftUI

enum LineStyle: String, CaseIterable, Identifiable {
    case waves, strings, pulse
    var id: String { rawValue }
    var name: String { self == .waves ? "Waves" : self == .strings ? "Strings" : "Heartbeat" }
    var help: String {
        switch self {
        case .waves: return "The faster you type, the higher they rise."
        case .strings: return "Every key plucks a string. Slide a finger across to strum."
        case .pulse: return "Every key sends a beat along the line."
        }
    }
}

enum LinePaint: String, CaseIterable, Identifiable {
    case neon, theme, art
    var id: String { rawValue }
    var name: String { self == .neon ? "Neon" : self == .theme ? "Theme" : "Album art" }

    @MainActor var colors: [NSColor] {
        let neon = [NSColor(srgbRed: 0, green: 0.90, blue: 1, alpha: 1), NSColor(srgbRed: 1, green: 0.17, blue: 0.84, alpha: 1),
                    NSColor(srgbRed: 0.99, green: 0.93, blue: 0.04, alpha: 1), NSColor(srgbRed: 0.55, green: 0.38, blue: 1, alpha: 1)]
        let base: NSColor?
        switch self {
        case .neon: base = nil
        case .theme: base = Themes.shared.current.accent
        case .art: base = NowPlaying.shared.tint
        }
        guard let base else { return neon }
        return [(0, 0), (0.45, 0), (0.75, 0), (0, 0.35)].map { white, black in
            (base.blended(withFraction: white, of: .white) ?? base).blended(withFraction: black, of: .black) ?? base
        }
    }
}

@MainActor
final class LinesView: NSView {
    // A holder stretches its line when something happens; the line inside drifts and moves to music.
    private let holders = (0..<4).map { _ in CALayer() }
    private let lines = (0..<4).map { _ in CAShapeLayer() }
    private let fade = CAGradientLayer()
    private var style = LineStyle.waves
    private var monitors: [Any] = []
    private var music: AnyCancellable?
    private var calm: DispatchWorkItem?
    private var isLively = false             // the music is moving them
    private var drawnFor = CGSize.zero
    private var next = 0
    private var lastPluck = 0.0
    private var lastX: CGFloat = 0

    private static let lengths: [CGFloat] = [150, 110, 190, 130]      // of one wave
    private static let sways: [[Double]] = [
        [0.5, 1.5, 0.7, 1.8, 0.4, 1.3, 0.5], [1.4, 0.5, 1.7, 0.8, 1.5, 0.3, 1.4],
        [0.8, 1.7, 0.4, 1.2, 0.9, 1.8, 0.8], [1.6, 0.6, 1.2, 0.4, 1.8, 0.8, 1.6],
    ]
    private static let rest: CGFloat = 0.32

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        allowedTouchTypes = [.direct]
        for (holder, line) in zip(holders, lines) {
            line.fillColor = nil
            line.lineCap = .round
            line.lineJoin = .round
            line.opacity = 0.9
            holder.addSublayer(line)
            layer?.addSublayer(holder)
        }
        fade.colors = [NSColor.clear, .black, .black, .clear].map(\.cgColor)
        fade.locations = [0, 0.08, 0.92, 1]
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

    override func touchesBegan(with event: NSEvent) { touched(event, isNew: true) }
    override func touchesMoved(with event: NSEvent) { touched(event, isNew: false) }
    override func touchesEnded(with event: NSEvent) {}
    override func touchesCancelled(with event: NSEvent) {}
    private func touched(_ event: NSEvent, isNew: Bool) {
        guard let touch = event.touches(matching: .touching, in: nil).first(where: { $0.type == .direct }) else { return }
        slide(to: touch.location(in: self).x, isNew: isNew)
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
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fade.frame = bounds
        for (index, line) in lines.enumerated() {
            line.removeAllAnimations()
            holders[index].removeAllAnimations()
            line.position = .zero
            line.lineWidth = style == .waves ? 2.4 : 1.6      // flat waves are drawn thinner too
            let y = style == .strings ? bounds.height * (0.2 + 0.2 * CGFloat(index)) : bounds.midY
            holders[index].position = CGPoint(x: 0, y: y)
            switch style {
            case .waves: line.path = wave(index)
            case .strings: line.path = string(bend: 0, at: bounds.midX)
            case .pulse: line.path = beat(at: -60, height: 1)
            }
        }
        CATransaction.commit()
        isLively = false
        follow()
    }

    private var unit: CGFloat { bounds.height / 30 }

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

    // MARK: Movement

    /// Something happened: a key, or a finger at `x`.
    func pluck(at x: CGFloat? = nil) {
        let now = CACurrentMediaTime()
        guard window != nil, drawnFor != .zero, now - lastPluck > 0.03 else { return }
        lastPluck = now
        let index = next % lines.count
        next += 1
        if Motion.isReduced {
            let glow = CABasicAnimation(keyPath: "opacity")
            glow.fromValue = 0.4
            glow.duration = 0.3
            lines[index].add(glow, forKey: "glow")
            return
        }
        switch style {
        case .waves:
            drift()
            for (index, holder) in holders.enumerated() {
                let height = (holder.presentation()?.value(forKeyPath: "transform.scale.y") as? CGFloat) ?? base
                let rise = CAKeyframeAnimation(keyPath: "transform.scale.y")
                rise.values = [height, min(1, height + 0.16 + 0.05 * CGFloat(index)), base]
                rise.keyTimes = [0, 0.07, 1]
                rise.timingFunctions = [.init(name: .easeOut), .init(name: .easeOut)]
                rise.duration = 1.7 + 0.2 * Double(index)
                holder.add(rise, forKey: "rise")
            }
            rest(after: 4)
        case .strings:
            let place = x ?? .random(in: 0.12...0.88) * bounds.width
            vibrate(index, at: place, by: 7)
            vibrate((index + 1) % lines.count, at: place, by: 3)
        case .pulse:
            let start = x ?? -20
            let move = travel(from: start)
            lines[index].add(move, forKey: "beat")
        }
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

    private var base: CGFloat { isLively ? 0.55 : Self.rest }

    /// Starts or stops moving to the music, and takes over its colours.
    private func follow() {
        guard drawnFor != .zero else { return }
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.4)
        for (line, color) in zip(lines, Prefs.shared.linesPaint.colors) { line.strokeColor = color.cgColor }
        CATransaction.commit()
        let lively = NowPlaying.shared.isPlaying && Prefs.shared.linesMusic && !Motion.isReduced
        if style == .waves && holders[0].transform.m22 == 1 { setBase() }       // just drawn
        guard lively != isLively else { return }
        isLively = lively
        if lively { calm?.cancel() }
        switch style {
        case .waves:
            setBase()
            lines.forEach { $0.removeAnimation(forKey: "music") }
            if lively {
                drift()
                for (index, line) in lines.enumerated() {
                    let sway = CAKeyframeAnimation(keyPath: "transform.scale.y")
                    // As number objects. Handing Core Animation the constant list itself crashed when it was freed.
                    sway.values = Self.sways[index].map { NSNumber(value: $0) }
                    sway.calculationMode = .cubic
                    sway.duration = [2.3, 1.7, 3.1, 2.6][index]
                    sway.repeatCount = .infinity
                    line.add(sway, forKey: "music")
                }
            } else {
                rest(after: 1)
            }
        case .strings:
            for (index, line) in lines.enumerated() {
                line.removeAnimation(forKey: "music")
                guard lively else { continue }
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
                line.removeAnimation(forKey: "music")
                guard lively else { continue }
                let move = travel(from: -20, height: [1, 0.55, 0.85, 0.4][index])
                let rhythm = CAAnimationGroup()
                rhythm.animations = [move]
                rhythm.duration = max(2.4, move.duration + 0.2)
                rhythm.repeatCount = .infinity
                rhythm.timeOffset = rhythm.duration * [0, 0.12, 0.5, 0.62][index]     // lub-dub
                line.add(rhythm, forKey: "music")
            }
        }
    }

    /// The height the waves settle at.
    private func setBase() {
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.6)
        holders.forEach { $0.transform = CATransform3DMakeScale(1, base, 1) }
        CATransaction.commit()
    }

    private func drift() {
        for (index, line) in lines.enumerated() where line.animation(forKey: "drift") == nil {
            let move = CABasicAnimation(keyPath: "position.x")
            let start = line.position.x.truncatingRemainder(dividingBy: Self.lengths[index])
            move.fromValue = start
            move.toValue = start - Self.lengths[index]
            move.duration = [3.4, 2.9, 5.2, 4.1][index]
            move.repeatCount = .infinity
            line.add(move, forKey: "drift")
        }
    }

    /// Nothing has happened for a while, so stop where they are.
    private func rest(after seconds: Double) {
        calm?.cancel()
        guard !isLively else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.isLively else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for line in self.lines {
                line.position.x = line.presentation()?.position.x ?? line.position.x
                line.removeAnimation(forKey: "drift")
            }
            CATransaction.commit()
        }
        calm = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }
}

/// The same view for the Settings window. It is drawn again when its style or colours change.
struct LinesPicture: View {
    @ObservedObject private var prefs = Prefs.shared
    private struct Lines: NSViewRepresentable {
        func makeNSView(context: Context) -> LinesView { LinesView() }
        func updateNSView(_ view: LinesView, context: Context) {}
    }
    var body: some View {
        Lines().id("\(prefs.linesStyle)\(prefs.linesPaint)\(prefs.linesTyping)\(prefs.linesMusic)\(prefs.theme)")
            .accessibilityHidden(true)
    }
}
