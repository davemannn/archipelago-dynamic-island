// Press and hold, like Apple's own brightness and volume buttons: hold a button, slide to what
// you want without lifting, and let go. Lifting straight away leaves the choices up to tap.
import AppKit

struct HoldChoice {
    let title: String
    var image: NSImage?
    var isCurrent = false
    let pick: () -> Void
}

extension NSImage {
    /// Colours side by side, for a menu.
    static func swatch(_ colors: [NSColor]) -> NSImage {
        NSImage(size: NSSize(width: 22, height: 16), flipped: false) { rect in
            NSBezierPath(roundedRect: rect, xRadius: 5, yRadius: 5).addClip()
            NSGradient(colors: colors)?.draw(in: rect, angle: 0)
            return true
        }
    }
}

enum HoldContent {
    case choices([HoldChoice])
    /// A slider. `set` runs while sliding, `done` once at the end.
    case level(value: Double, image: NSImage?, text: (Double) -> String,
               set: (Double) -> Void, done: (Double) -> Void)
}

// MARK: - Button

/// A Touch Bar button that can be tapped, held or swiped.
@MainActor
class BarButton: NSButton {
    var tap: () -> Void = {}
    var hold: (() -> HoldContent?)?
    var swipe: ((_ distance: CGFloat) -> Void)?
    var iconColor: NSColor?                  // for a coloured icon; see `dress`
    var slidesAtOnce = false                 // sliding opens the slider without waiting

    init() {
        super.init(frame: .zero)
        title = ""
        bezelStyle = .rounded
        setButtonType(.momentaryPushIn)
        imageHugsTitle = true
        addGestureRecognizer(TouchTracker(for: self))
    }
    required init?(coder: NSCoder) { nil }

    /// Its colours from the settings. Call it before the icon is shown.
    func dress(as widget: Widget?) {
        let colors = Prefs.shared.colors
        iconColor = colors == .icons ? widget?.color : nil
        bezelColor = Self.face(widget)
    }

    /// The button itself: the theme's colour, or the widget's own, dark enough for white text.
    static func face(_ widget: Widget?) -> NSColor? {
        guard Prefs.shared.colors == .buttons, let widget else { return Themes.shared.current.button }
        return widget.color.blended(withFraction: 0.42, of: .black)
    }

    override func accessibilityPerformPress() -> Bool { tap(); return true }

    func setPressed(_ pressed: Bool) {
        Motion.scale(self, to: pressed ? 0.92 : 1)
        alphaValue = pressed ? 0.75 : 1
    }
}

// MARK: - Touches

/// One recognizer for taps, holds and swipes, so they never compete with each other.
private final class TouchTracker: NSGestureRecognizer {
    private enum Mode { case idle, waiting, holding, swiping }
    private var mode = Mode.idle
    private var startX: CGFloat = 0
    private var lastX: CGFloat = 0
    private var timer: Timer?
    private weak var button: BarButton?

    init(for button: BarButton) {
        self.button = button
        super.init(target: nil, action: nil)
        allowedTouchTypes = .direct
    }
    required init?(coder: NSCoder) { nil }

    private func position(_ event: NSEvent) -> CGFloat? {
        guard let view = button?.window?.contentView else { return nil }
        return event.touches(matching: .any, in: nil).first { $0.type == .direct }?.location(in: view).x
    }

    override func touchesBegan(with event: NSEvent) {
        guard mode == .idle, let button, let x = position(event) else { return }
        mode = .waiting
        startX = x
        lastX = x
        button.setPressed(true)
        guard button.hold != nil else { return }
        let timer = Timer(timeInterval: 0.32, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.startHold() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    override func touchesMoved(with event: NSEvent) {
        guard let button, let x = position(event) else { return }
        lastX = x
        switch mode {
        case .waiting where abs(x - startX) > 8:
            let scrolls = button.enclosingScrollView != nil
            if button.slidesAtOnce && !scrolls {
                startHold()
            } else if button.swipe != nil && !scrolls {
                stopTimer()
                mode = .swiping
                state = .began
            } else {
                finish(.failed)              // lets the page scroll instead
            }
        case .holding:
            HoldPopup.current?.move(to: x)
            state = .changed
        case .swiping:
            button.alphaValue = max(0.4, 0.9 - abs(x - startX) / 160)
            state = .changed
        default: break
        }
    }

    override func touchesEnded(with event: NSEvent) {
        switch mode {
        case .idle: return
        case .waiting:
            let tap = button?.tap
            finish(.ended)
            tap?()
        case .holding:
            HoldPopup.current?.release()
            finish(.ended)
        case .swiping:
            let distance = lastX - startX, swipe = button?.swipe
            finish(.ended)
            if abs(distance) > 30 { swipe?(distance) }
        }
    }

    override func touchesCancelled(with event: NSEvent) {
        if mode == .holding { HoldPopup.current?.close() }
        finish(.cancelled)
    }

    private func startHold() {
        stopTimer()
        guard mode == .waiting, let button, let content = button.hold?(),
              HoldPopup.open(content, from: button, at: startX) else { return }
        mode = .holding
        state = .began
        HoldPopup.current?.move(to: lastX)
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    private func finish(_ end: NSGestureRecognizer.State) {
        stopTimer()
        if mode != .idle { button?.setPressed(false) }
        mode = .idle
        state = end
    }
}

// MARK: - Taps and holds on a whole view

/// For the visualizer and the banner: a tap, a hold with one finger, and a hold with two.
@MainActor
final class HoldTouches {
    var tapped: (() -> Void)?
    var hold: (() -> HoldContent?)?
    var holdWithTwo: (() -> HoldContent?)?
    private enum Finger { case up, down, sliding, holding, done }
    private var finger = Finger.up
    private var count = 0                    // the most fingers at once during this touch
    private var leader: (NSCopying & NSObjectProtocol)?
    private var startX: CGFloat = 0
    private var timer: Timer?
    private unowned let view: NSView
    private let slid: (_ x: CGFloat, _ isNew: Bool) -> Void

    init(on view: NSView, slid: @escaping (_ x: CGFloat, _ isNew: Bool) -> Void = { _, _ in }) {
        self.view = view
        self.slid = slid
        view.allowedTouchTypes = [.direct]
    }

    func began(_ event: NSEvent) {
        let down = fingers(event)
        if finger == .up, let first = down.first {
            finger = .down
            leader = first.identity
            startX = first.location(in: view).x
            slid(startX, true)
        }
        guard finger == .down else { return }
        count = max(count, down.count)
        waitForHold()                        // a second finger gets the full time too
    }

    func moved(_ event: NSEvent) {
        guard let x = position(event) else { return }
        switch finger {
        case .up, .done: return
        case .holding: HoldPopup.current?.move(to: view.convert(NSPoint(x: x, y: 0), to: nil).x)
        case .down where abs(x - startX) <= (count > 1 ? 14 : 8): return      // two fingers are less steady
        case .down, .sliding:
            finger = .sliding
            stop()
            slid(x, false)
        }
    }

    func ended(_ event: NSEvent) {
        stop()
        let was = finger
        finger = .done                       // what the other finger still does no longer counts
        if fingers(event).isEmpty { letGo() }
        let isTap = was == .down && count < 2
        if finger == .up { count = 0 }
        if was == .holding { HoldPopup.current?.release() } else if isTap { tapped?() }
    }

    func cancelled() {
        stop()
        if finger == .holding { HoldPopup.current?.close() }
        letGo()
        count = 0
    }

    func stop() { timer?.invalidate() }

    private func letGo() {
        finger = .up
        leader = nil
    }

    private func waitForHold() {
        stop()
        guard hold != nil else { return }
        let timer = Timer(timeInterval: 0.35, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.held() } }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func held() {
        guard finger == .down, let content = count > 1 ? (holdWithTwo ?? hold)?() : hold?(),
              HoldPopup.open(content, from: view, at: view.convert(NSPoint(x: startX, y: 0), to: nil).x) else { return }
        finger = .holding
    }

    /// The fingers on the view right now.
    private func fingers(_ event: NSEvent) -> [NSTouch] {
        event.touches(matching: .touching, in: view).filter { $0.type == .direct }
    }

    /// Where the first finger is. The second one only counts for what a hold offers.
    private func position(_ event: NSEvent) -> CGFloat? {
        fingers(event).first { $0.identity.isEqual(leader) }?.location(in: view).x
    }
}

// MARK: - Popup

@MainActor
final class HoldPopup: NSView {
    private(set) static var current: HoldPopup?

    private let content: HoldContent
    private let startX: CGFloat
    private var hasMoved = false
    private var closeTimer: Timer?
    private var outside: Outside?

    /// Covers the rest of the Touch Bar while the choices stay up. A touch there only closes them,
    /// so it never presses the button underneath by accident.
    private final class Outside: NSView {
        var touched: () -> Void = {}
        override func touchesBegan(with event: NSEvent) { touched() }
        override func touchesMoved(with event: NSEvent) {}
        override func touchesEnded(with event: NSEvent) {}
        override func touchesCancelled(with event: NSEvent) {}
    }

    // Choices
    private var cells: [NSView] = []
    private var highlighted: Int?
    private let highlight = CALayer()

    // Slider
    private var startValue = 0.0
    private var value = 0.0
    private let fill = CALayer(), track = CALayer(), knob = CALayer()
    private let text = NSTextField(labelWithString: "")
    private let trackLeft: CGFloat = 40, trackWidth: CGFloat = 230

    /// Shows the popup over the Touch Bar. False when there is nothing to show.
    static func open(_ content: HoldContent, from button: NSView, at x: CGFloat) -> Bool {
        guard let host = button.window?.contentView else { return false }
        if case .choices(let choices) = content, choices.isEmpty { return false }
        current?.close()
        let popup = HoldPopup(content, startX: x)
        popup.place(in: host)
        current = popup
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        return true
    }

    private init(_ content: HoldContent, startX: CGFloat) {
        self.content = content
        self.startX = startX
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.masksToBounds = true
        layer?.backgroundColor = NSColor(white: 0.13, alpha: 1).cgColor
        layer?.borderWidth = 1
        layer?.borderColor = NSColor(white: 1, alpha: 0.22).cgColor
    }
    required init?(coder: NSCoder) { nil }

    private func place(in host: NSView) {
        var width: CGFloat, left: CGFloat
        switch content {
        case .choices(let choices):
            highlight.cornerRadius = 6
            highlight.backgroundColor = Themes.shared.current.activeButton.cgColor
            highlight.opacity = 0
            layer?.addSublayer(highlight)
            cells = choices.enumerated().map { cell($1, $0) }
            let widths = cells.map { $0.frame.width }
            let room = host.bounds.width - 8
            let squeeze = min(1, room / widths.reduce(4, +))
            width = 2
            for (cell, wide) in zip(cells, widths) {
                cell.frame = NSRect(x: width, y: 0, width: wide * squeeze, height: 30)
                addSubview(cell)
                width += wide * squeeze
            }
            width += 2
            // Start with the current choice under the finger, when there is one.
            let current = choices.firstIndex(where: \.isCurrent).map { cells[$0].frame.midX } ?? width / 2
            left = startX - current
        case .level(let start, let image, _, _, _):
            startValue = min(1, max(0, start))
            value = startValue
            width = trackLeft + trackWidth + 62
            left = startX - trackLeft - trackWidth * startValue       // the knob starts under the finger
            for (layer, color) in [(track, NSColor(white: 0.36, alpha: 1)),
                                   (fill, Themes.shared.current.accent), (knob, .white)] {
                layer.backgroundColor = color.cgColor
                self.layer?.addSublayer(layer)
            }
            track.frame = CGRect(x: trackLeft, y: 13, width: trackWidth, height: 4)
            track.cornerRadius = 2
            fill.cornerRadius = 2
            knob.cornerRadius = 5
            let icon = NSImageView(frame: NSRect(x: 8, y: 5, width: 22, height: 20))
            icon.image = image
            icon.contentTintColor = .white
            addSubview(icon)
            text.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
            text.textColor = .white
            text.frame = NSRect(x: trackLeft + trackWidth + 12, y: 7, width: 48, height: 16)
            addSubview(text)
            showValue(animated: false)
        }
        left = min(max(4, left), max(4, host.bounds.width - width - 4))
        frame = NSRect(x: left, y: (host.bounds.height - 30) / 2, width: width, height: 30)
        host.addSubview(self, positioned: .above, relativeTo: nil)
        layoutSubtreeIfNeeded()
        Motion.scale(self, to: 1, from: 0.7)
        alphaValue = 1
    }

    private func cell(_ choice: HoldChoice, _ index: Int) -> NSView {
        let label = NSTextField(labelWithString: choice.title)
        label.font = .systemFont(ofSize: 14, weight: choice.isCurrent ? .bold : .regular)
        label.textColor = .white
        label.lineBreakMode = .byTruncatingTail
        label.sizeToFit()
        let labelWidth = choice.title.isEmpty ? 0 : min(170, label.frame.width + 6)
        let imageWidth: CGFloat = choice.image == nil ? 0 : 24
        let width = max(38, labelWidth + imageWidth + (labelWidth > 0 && imageWidth > 0 ? 4 : 0) + 22)
        let cell = NSView(frame: NSRect(x: 0, y: 0, width: width, height: 30))
        if let image = choice.image {
            let view = NSImageView(frame: NSRect(x: labelWidth > 0 ? 11 : (width - 24) / 2, y: 3, width: 24, height: 24))
            view.image = image
            view.imageScaling = .scaleProportionallyDown
            view.contentTintColor = .white
            cell.addSubview(view)
        }
        label.frame = NSRect(x: labelWidth > 0 && imageWidth > 0 ? 39 : 11, y: (30 - label.frame.height) / 2,
                             width: labelWidth, height: label.frame.height)
        label.autoresizingMask = .width
        cell.addSubview(label)
        cell.setAccessibilityElement(true)
        cell.setAccessibilityLabel(choice.title)
        return cell
    }

    // MARK: Finger

    func move(to x: CGFloat) {
        if abs(x - startX) > 5 { hasMoved = true }
        guard hasMoved else { return }
        switch content {
        case .choices:
            let local = x - frame.minX
            select(cells.firstIndex { $0.frame.minX <= local && local < $0.frame.maxX })
        case .level(_, _, _, let set, _):
            value = min(1, max(0, startValue + Double((x - startX) / trackWidth)))
            showValue(animated: false)
            set(value)
        }
    }

    /// The finger lifted.
    func release() {
        switch content {
        case .choices(let choices):
            if let highlighted {
                close()
                choices[highlighted].pick()
            } else {
                stayOpen()
            }
        case .level(_, _, _, _, let done):
            if hasMoved { done(value) }
            close()
        }
    }

    /// Held but not moved: leave the choices up for a tap, then tidy away.
    private func stayOpen() {
        addGestureRecognizer(NSClickGestureRecognizer(target: self, action: #selector(tapped(_:))).forTouchBar())
        if let host = superview {
            let outside = Outside(frame: host.bounds)
            outside.autoresizingMask = [.width, .height]
            outside.allowedTouchTypes = [.direct]
            outside.touched = { [weak self] in self?.close() }
            host.addSubview(outside, positioned: .below, relativeTo: self)
            self.outside = outside
        }
        closeTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        }
    }

    @objc private func tapped(_ click: NSClickGestureRecognizer) {
        let x = click.location(in: self).x
        guard case .choices(let choices) = content,
              let index = cells.firstIndex(where: { $0.frame.minX <= x && x < $0.frame.maxX }) else { return }
        select(index)
        close()
        choices[index].pick()
    }

    func close() {
        closeTimer?.invalidate()
        outside?.removeFromSuperview()
        outside = nil
        if HoldPopup.current === self { HoldPopup.current = nil }
        guard !Motion.isReduced else { removeFromSuperview(); return }
        Motion.scale(self, to: 0.85)
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.16
            animator().alphaValue = 0
        }, completionHandler: { [weak self] in MainActor.assumeIsolated { self?.removeFromSuperview() } })
    }

    // MARK: Drawing

    private func select(_ index: Int?) {
        guard index != highlighted else { return }
        let isFirst = highlighted == nil
        highlighted = index
        CATransaction.begin()
        CATransaction.setAnimationDuration(Motion.isReduced || isFirst ? 0 : 0.14)
        if let index { highlight.frame = cells[index].frame.insetBy(dx: 1, dy: 2) }
        highlight.opacity = index == nil ? 0 : 1
        CATransaction.commit()
        if index != nil { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
    }

    private func showValue(animated: Bool) {
        guard case .level(_, _, let describe, _, _) = content else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(!animated)
        let x = trackLeft + trackWidth * value
        fill.frame = CGRect(x: trackLeft, y: 13, width: max(4, x - trackLeft), height: 4)
        knob.frame = CGRect(x: x - 9, y: 4, width: 18, height: 22)
        CATransaction.commit()
        text.stringValue = describe(value)
    }
}
