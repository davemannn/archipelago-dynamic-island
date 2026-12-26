// Little eyes on the closed island. They look at the pointer and blink now and then.
import AppKit
import SwiftUI

enum EyeKind: String, CaseIterable, Identifiable {
    case round, cat, robot, sleepy, alien, cyclops, grumpy, heart
    var id: String { rawValue }
    var name: String {
        switch self {
        case .round: return "Curious"
        case .cat: return "Cat"
        case .robot: return "Robot"
        case .sleepy: return "Sleepy"
        case .alien: return "Alien"
        case .cyclops: return "Cyclops"
        case .grumpy: return "Grumpy"
        case .heart: return "In love"
        }
    }
}

struct Eyes: NSViewRepresentable {
    let kind: EyeKind
    static let size = CGSize(width: 36, height: 18)
    func makeNSView(context: Context) -> EyesView { EyesView() }
    func updateNSView(_ view: EyesView, context: Context) { view.kind = kind }
}

@MainActor
final class EyesView: NSView {
    var kind = EyeKind.round { didSet { if kind != oldValue { build() } } }
    private var eyes: [CALayer] = [], pupils: [CALayer] = []
    private var reach = CGSize.zero          // how far a pupil can go
    private var monitors: [Any] = []
    private var blink: Timer?
    private var lastLook = 0.0

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        setAccessibilityElement(false)
        build()
    }
    required init?(coder: NSCoder) { nil }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        blink?.invalidate()
        guard window != nil else { return }
        build()
        guard !Motion.isReduced else { return }
        // macOS tells when the pointer moves. Nothing happens while it rests.
        let kinds: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged]
        if let all = NSEvent.addGlobalMonitorForEvents(matching: kinds, handler: { [weak self] _ in MainActor.assumeIsolated { self?.look() } }) { monitors.append(all) }
        if let own = NSEvent.addLocalMonitorForEvents(matching: kinds, handler: { [weak self] event in MainActor.assumeIsolated { self?.look() }; return event }) { monitors.append(own) }
        look()
        waitToBlink()
    }

    override func layout() { super.layout(); place() }
    override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); build() }

    private func build() {
        layer?.sublayers?.forEach { $0.removeFromSuperlayer() }
        eyes = []
        pupils = []
        let scale = window?.backingScaleFactor ?? 2
        func shape(_ path: CGPath, _ color: NSColor) -> CAShapeLayer {
            let layer = CAShapeLayer()
            layer.path = path
            layer.fillColor = color.cgColor
            layer.contentsScale = scale
            if color == .white {              // or it disappears on a light island
                layer.strokeColor = NSColor(white: 0.25, alpha: 0.55).cgColor
                layer.lineWidth = 1
            }
            return layer
        }
        func oval(_ width: CGFloat, _ height: CGFloat) -> CGPath { CGPath(ellipseIn: CGRect(x: -width / 2, y: -height / 2, width: width, height: height), transform: nil) }
        let count = kind == .cyclops ? 1 : 2
        reach = CGSize(width: 3.2, height: 2.8)
        for index in 0..<count {
            let eye = CALayer(), pupil: CALayer, side: CGFloat = index == 0 ? 1 : -1       // towards the nose
            switch kind {
            case .round, .cyclops:
                let big: CGFloat = kind == .cyclops ? 17 : 15
                eye.addSublayer(shape(oval(big, big), .white))
                pupil = shape(oval(7, 7), .black)
                let shine = shape(oval(2.2, 2.2), NSColor(white: 0.98, alpha: 1))
                shine.position = CGPoint(x: 1.4, y: 1.4)
                pupil.addSublayer(shine)
                if kind == .cyclops { reach = CGSize(width: 4, height: 3.6) }
            case .cat:
                eye.addSublayer(shape(oval(15, 13), NSColor(srgbRed: 0.75, green: 0.95, blue: 0.25, alpha: 1)))
                pupil = shape(oval(3.4, 11), .black)
                reach = CGSize(width: 4, height: 0.8)
            case .robot:
                eye.addSublayer(shape(CGPath(roundedRect: CGRect(x: -7, y: -6, width: 14, height: 12), cornerWidth: 3, cornerHeight: 3, transform: nil),
                                      NSColor(srgbRed: 0.05, green: 0.22, blue: 0.30, alpha: 1)))
                pupil = shape(CGPath(roundedRect: CGRect(x: -2.5, y: -3, width: 5, height: 6), cornerWidth: 1, cornerHeight: 1, transform: nil),
                              NSColor(srgbRed: 0.25, green: 0.95, blue: 1, alpha: 1))
                reach = CGSize(width: 3.6, height: 2.2)
            case .sleepy, .grumpy:
                let ball = shape(oval(15, 15), .white)
                eye.addSublayer(ball)
                pupil = shape(oval(6.5, 6.5), .black)
                reach = CGSize(width: 3.4, height: 1.4)
            case .alien:
                let path = CGMutablePath()
                path.addEllipse(in: CGRect(x: -7, y: -5.5, width: 14, height: 11), transform: CGAffineTransform(rotationAngle: -0.45 * side))
                eye.addSublayer(shape(path, NSColor(srgbRed: 0.45, green: 1, blue: 0.55, alpha: 1)))
                pupil = shape(oval(6, 7), NSColor(srgbRed: 0.02, green: 0.10, blue: 0.05, alpha: 1))
                reach = CGSize(width: 2.8, height: 1.6)
            case .heart:
                eye.addSublayer(shape(oval(15, 15), .white))
                let heart = CGMutablePath()
                heart.move(to: CGPoint(x: 0, y: -4))
                heart.addCurve(to: CGPoint(x: 0, y: 2), control1: CGPoint(x: -7.5, y: 1), control2: CGPoint(x: -3, y: 6))
                heart.addCurve(to: CGPoint(x: 0, y: -4), control1: CGPoint(x: 3, y: 6), control2: CGPoint(x: 7.5, y: 1))
                pupil = shape(heart, NSColor(srgbRed: 1, green: 0.18, blue: 0.38, alpha: 1))
            }
            eye.addSublayer(pupil)
            if kind == .sleepy || kind == .grumpy {
                // A lid over the upper part, slanted for a bad mood.
                let lid = CGMutablePath(), low: CGFloat = kind == .sleepy ? 0.5 : 0.5, slant: CGFloat = kind == .sleepy ? 0 : 3.4 * side
                lid.move(to: CGPoint(x: -9, y: 9))
                lid.addLine(to: CGPoint(x: 9, y: 9))
                lid.addLine(to: CGPoint(x: 9, y: low - slant + (kind == .grumpy ? 2.5 : 0)))
                lid.addLine(to: CGPoint(x: -9, y: low + slant + (kind == .grumpy ? 2.5 : 0)))
                lid.closeSubpath()
                let cover = shape(lid, NSColor(srgbRed: 0.36, green: 0.36, blue: 0.42, alpha: 1)), round = shape(oval(15.6, 15.6), .black)
                cover.mask = round
                eye.addSublayer(cover)
            }
            layer?.addSublayer(eye)
            eyes.append(eye)
            pupils.append(pupil)
        }
        place()
        look()
    }

    private func place() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (index, eye) in eyes.enumerated() {
            eye.position = CGPoint(x: bounds.midX + (eyes.count == 1 ? 0 : index == 0 ? -8.5 : 8.5), y: bounds.midY)
        }
        CATransaction.commit()
    }

    private func look() {
        let now = CACurrentMediaTime()
        guard let window, now - lastLook > 0.033 else { return }
        lastLook = now
        let pointer = NSEvent.mouseLocation, middle = window.convertPoint(toScreen: convert(NSPoint(x: bounds.midX, y: bounds.midY), to: nil))
        let dx = pointer.x - middle.x, dy = pointer.y - middle.y, far = max(1, hypot(dx, dy)), part = min(1, far / 120)
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.09)
        for pupil in pupils { pupil.position = CGPoint(x: dx / far * part * reach.width, y: dy / far * part * reach.height) }
        CATransaction.commit()
    }

    private func waitToBlink() {
        blink = Timer.scheduledTimer(withTimeInterval: .random(in: 3...8), repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.window != nil else { return }
                let shut = CAKeyframeAnimation(keyPath: "transform.scale.y")
                let twice = Int.random(in: 0..<5) == 0
                shut.values = (twice ? [1, 0.08, 1, 0.08, 1] : [1, 0.08, 1]).map { NSNumber(value: $0) }
                shut.duration = twice ? 0.38 : 0.2
                self.eyes.forEach { $0.add(shut, forKey: "blink") }
                self.waitToBlink()
            }
        }
        blink?.tolerance = 1
    }
}
