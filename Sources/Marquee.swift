// One line of text that scrolls when it doesn't fit. Core Animation moves it, so the app does nothing meanwhile.
import AppKit
import SwiftUI

struct Marquee: NSViewRepresentable {
    let text: String
    let color: NSColor
    var isMoving = true

    func makeNSView(context: Context) -> MarqueeView { MarqueeView() }
    func updateNSView(_ view: MarqueeView, context: Context) { view.show(text, color, isMoving: isMoving) }
}

@MainActor
final class MarqueeView: NSView {
    private static let font = NSFont.systemFont(ofSize: 12, weight: .medium)
    private static let gap: CGFloat = 36, speed: CGFloat = 26, edge: CGFloat = 8, wait = 1.5
    private let strip = CALayer(), fade = CAGradientLayer()
    private let copies = [CATextLayer(), CATextLayer()]      // the second follows the first, so it never ends
    private var text = "", color = NSColor.white, isMoving = true
    private var drawnFor = CGSize.zero

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = true
        strip.anchorPoint = .zero
        for copy in copies {
            copy.font = Self.font
            copy.fontSize = Self.font.pointSize
            strip.addSublayer(copy)
        }
        layer?.addSublayer(strip)
        fade.startPoint = CGPoint(x: 0, y: 0.5)
        fade.endPoint = CGPoint(x: 1, y: 0.5)
    }
    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func show(_ text: String, _ color: NSColor, isMoving: Bool) {
        guard text != self.text || color != self.color || isMoving != self.isMoving else { return }
        (self.text, self.color, self.isMoving) = (text, color, isMoving)
        draw()
    }

    override func layout() {
        super.layout()
        if bounds.size != drawnFor { draw() }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        draw()                               // a layer loses its animations when it leaves a window
    }

    private func draw() {
        guard window != nil, bounds.width > 1 else { return }
        drawnFor = bounds.size
        let size = (text as NSString).size(withAttributes: [.font: Self.font])
        let width = ceil(size.width) + 2, height = ceil(size.height), fits = width <= bounds.width
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        strip.removeAllAnimations()
        for (index, copy) in copies.enumerated() {
            copy.string = text
            copy.foregroundColor = color.cgColor
            copy.contentsScale = window?.backingScaleFactor ?? 2
            copy.isHidden = fits && index == 1
            copy.frame = CGRect(x: CGFloat(index) * (width + Self.gap), y: ((bounds.height - height) / 2).rounded(), width: width, height: height)
        }
        // Past the faded edge, so the first letter is easy to read.
        strip.position = CGPoint(x: fits ? 0 : Self.edge, y: 0)
        let edge = NSNumber(value: Double(min(0.2, Self.edge / bounds.width)))
        fade.frame = bounds
        fade.colors = [NSColor.clear, .black, .black, .clear].map(\.cgColor)
        fade.locations = [0, edge, NSNumber(value: 1 - edge.doubleValue), 1]
        layer?.mask = fits ? nil : fade
        CATransaction.commit()
        guard !fits, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        if isMoving {
            let distance = width + Self.gap, scroll = CAKeyframeAnimation(keyPath: "position.x")
            let moving = Double(distance / Self.speed), whole = moving + Self.wait
            scroll.values = [Self.edge, Self.edge, Self.edge - distance].map { NSNumber(value: Double($0)) }
            scroll.keyTimes = [0, NSNumber(value: Self.wait / whole), 1]
            scroll.duration = whole
            scroll.repeatCount = .infinity
            scroll.isRemovedOnCompletion = false
            scroll.preferredFrameRateRange = CAFrameRateRange(minimum: 24, maximum: 60, preferred: 30)
            strip.add(scroll, forKey: "scroll")
        }
    }
}
