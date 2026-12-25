// The larger widgets on the Touch Bar.
import AppKit

extension NSGestureRecognizer {
    /// Touch Bar touches are "direct", which recognizers ignore unless told otherwise.
    func forTouchBar() -> Self { allowedTouchTypes = .direct; return self }
}

// MARK: - Now playing

/// Album art, track and moving bars. Tap to play or pause, swipe to change track, hold to seek.
@MainActor
final class MediaView: NSStackView {
    private let button = BarButton()
    private let bars = BarsView()
    private var artSource: NSImage?
    private var artIcon: NSImage?
    private lazy var widthLimit = widthAnchor.constraint(equalToConstant: 150)

    init() {
        super.init(frame: .zero)
        spacing = 5
        addArrangedSubview(button)
        addArrangedSubview(bars)
        button.tap = { NowPlaying.shared.playPause() }
        button.swipe = { $0 > 0 ? NowPlaying.shared.next() : NowPlaying.shared.previous() }
        button.hold = {
            let music = NowPlaying.shared
            guard music.duration > 1 else { return nil }
            let length = music.duration
            return .level(value: music.position(at: Date()) / length, image: Icons.play.image,
                          text: { String(format: "%d:%02d", Int($0 * length) / 60, Int($0 * length) % 60) },
                          set: { _ in }, done: { music.seek(to: $0 * length) })
        }
        button.lineBreakMode = .byTruncatingTail
        button.setContentHuggingPriority(.init(1), for: .horizontal)
        button.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        widthLimit.isActive = true
        update()
    }
    required init?(coder: NSCoder) { nil }

    func update() {
        let music = NowPlaying.shared, prefs = Prefs.shared
        widthLimit.constant = CGFloat(prefs.mediaWidth)
        if music.player == nil {
            Icons.noMusic.show(on: button, text: "Nothing playing")
            button.bezelColor = Themes.shared.current.button
        } else {
            (music.isPlaying ? Icons.pause : Icons.play).show(on: button, text: music.line)
            if prefs.showArt, let art = music.art {
                if artSource !== art {
                    artSource = art
                    artIcon = art.rounded(side: 24, radius: 5)
                }
                button.image = artIcon
                button.imagePosition = .imageLeading
            }
            button.bezelColor = prefs.tintFromArt
                ? music.tint?.blended(withFraction: 0.55, of: .black)
                    ?? Themes.shared.current.button : Themes.shared.current.button
        }
        bars.color = prefs.tintFromArt ? music.tint ?? .white : .white
        bars.isMoving = music.isPlaying
        bars.isHidden = !(prefs.showBars && music.isPlaying)
    }
}

// MARK: - Dock

@MainActor
final class DockView: NSScrollView {
    private final class AppButton: BarButton {
        var app: DockApp?
        private let dot = CALayer()
        private let badge = NSTextField(labelWithString: "")

        override init() {
            super.init()
            isBordered = false
            imagePosition = .imageOnly
            wantsLayer = true
            dot.cornerRadius = 1.25
            layer?.addSublayer(dot)
            badge.font = .systemFont(ofSize: 9, weight: .semibold)
            badge.textColor = .white
            badge.alignment = .center
            badge.wantsLayer = true
            badge.layer?.backgroundColor = NSColor.systemRed.cgColor
            badge.layer?.cornerRadius = 6
            badge.isHidden = true
            addSubview(badge)
            widthAnchor.constraint(equalToConstant: 36).isActive = true
            heightAnchor.constraint(equalToConstant: 30).isActive = true
        }
        required init?(coder: NSCoder) { nil }

        func show(running: Bool, front: Bool) {
            dot.isHidden = !running
            dot.backgroundColor = (front ? NSColor.controlAccentColor : .white).cgColor
        }

        func show(badge text: String?) {
            badge.isHidden = text == nil
            if let text, badge.stringValue != text {
                badge.stringValue = text
                needsLayout = true
            }
            setAccessibilityLabel((app?.name ?? "Trash") + (text.map { ", \($0) unread" } ?? ""))
        }

        override func layout() {
            super.layout()
            let isFront = app?.isFront == true
            dot.frame = CGRect(x: bounds.midX - (isFront ? 5 : 1.25),
                               y: isFlipped ? bounds.height - 2.5 : 0, width: isFront ? 10 : 2.5, height: 2.5)
            let width = max(12, badge.intrinsicContentSize.width + 4)
            badge.frame = CGRect(x: bounds.width - width, y: isFlipped ? 0 : bounds.height - 12,
                                 width: width, height: 12)
        }
    }

    private let stack = NSStackView()
    private var shown: [DockApp] = []
    private var hasTrash = false

    init(maxWidth: CGFloat?) {
        super.init(frame: NSRect(x: 0, y: 0, width: maxWidth ?? 560, height: 30))
        stack.spacing = 2
        stack.translatesAutoresizingMaskIntoConstraints = false
        documentView = stack
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            stack.topAnchor.constraint(equalTo: contentView.topAnchor),
            stack.heightAnchor.constraint(equalToConstant: 30),
        ])
        if let maxWidth { widthAnchor.constraint(equalToConstant: maxWidth).isActive = true }
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification,
                     NSWorkspace.didTerminateApplicationNotification,
                     NSWorkspace.didActivateApplicationNotification] {
            center.addObserver(self, selector: #selector(reload), name: name, object: nil)
        }
        reload()
        updateBadges()
    }
    required init?(coder: NSCoder) { nil }

    @objc func reload() {
        let prefs = Prefs.shared
        let apps = DockReader.apps(finder: prefs.dockFinder, onlyRunning: prefs.dockOnlyRunning)
        guard apps != shown || hasTrash != prefs.dockTrash else { return }
        // Keep the buttons when only the running or front app changed.
        if apps.map(\.url) != shown.map(\.url) || hasTrash != prefs.dockTrash {
            stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
            for app in apps {
                let button = AppButton()
                button.tap = { [weak button] in if let app = button?.app { DockReader.open(app) } }
                button.hold = { [weak button] in button?.app.map(DockReader.choices) }
                button.image = DockReader.icon(for: app.url)
                stack.addArrangedSubview(button)
            }
            if prefs.dockTrash {
                let trash = AppButton()
                trash.tap = {
                    NSWorkspace.shared.open(FileManager.default.homeDirectoryForCurrentUser
                        .appendingPathComponent(".Trash"))
                }
                trash.image = NSImage(named: NSImage.trashFullName)?.copy() as? NSImage
                trash.image?.size = NSSize(width: 24, height: 24)
                trash.show(running: false, front: false)
                trash.show(badge: nil)
                stack.addArrangedSubview(trash)
            }
            hasTrash = prefs.dockTrash
        }
        shown = apps
        for (button, app) in zip(stack.arrangedSubviews.compactMap { $0 as? AppButton }, apps) {
            button.app = app
            button.show(running: app.isRunning, front: app.isFront)
            button.setAccessibilityLabel(app.name)
            button.needsLayout = true
        }
    }

    func updateBadges() {
        let badges = Prefs.shared.dockBadges ? DockReader.badges() : [:]
        for case let button as AppButton in stack.arrangedSubviews {
            if let app = button.app { button.show(badge: badges[app.name]) }
        }
    }
}

// MARK: - Status

@MainActor
final class StatusView: NSStackView {
    private let clock = NSTextField(labelWithString: "")
    private let wifi = NSImageView()
    private let battery = NSImageView()
    private let percent = NSTextField(labelWithString: "")
    private let format = DateFormatter()

    init() {
        super.init(frame: .zero)
        spacing = 8
        [clock, wifi, battery, percent].forEach(addArrangedSubview)
        clock.font = .monospacedDigitSystemFont(ofSize: 14, weight: .regular)
        percent.font = clock.font
        [clock, percent].forEach { $0.textColor = .white }
        [wifi, battery].forEach { $0.contentTintColor = .white }
        update()
    }
    required init?(coder: NSCoder) { nil }

    func update() {
        let prefs = Prefs.shared
        clock.isHidden = !(prefs.statusDate || prefs.statusClock)
        let template = (prefs.statusDate ? "EEEdMMM" : "") + (prefs.statusClock ? "jmm" : "")
        if !clock.isHidden {
            format.setLocalizedDateFormatFromTemplate(template)
            let text = format.string(from: Date())
            if clock.stringValue != text { clock.stringValue = text }
        }
        wifi.isHidden = !prefs.statusWifi
        if prefs.statusWifi {
            let strength = Wifi.strength
            let level = strength.map { $0 > 0.66 ? 3 : $0 > 0.33 ? 2 : 1 } ?? 0
            if wifi.image !== Icons.wifi[level].image { wifi.image = Icons.wifi[level].image }
            wifi.setAccessibilityLabel(level == 0 ? "Wi-Fi not connected" : "Wi-Fi, \(level) of 3 bars")
        }
        let state = Live.shared.battery
        battery.isHidden = !prefs.statusBattery || state == nil
        percent.isHidden = battery.isHidden
        if let state {
            battery.image = Icons.battery(state).image
            percent.stringValue = "\(state.percent)%"
        }
    }
}

// MARK: - Brightness and volume

/// Tap for the slider page. Hold or slide on it to change the level straight away.
@MainActor
final class LevelButton: BarButton {
    enum Kind { case brightness, volume }
    let kind: Kind

    init(_ kind: Kind, tap: @escaping (Kind) -> Void) {
        self.kind = kind
        super.init()
        let icon = kind == .brightness ? Icons.brightness : Icons.volume
        icon.show(on: self)
        bezelColor = Themes.shared.current.button
        self.tap = { tap(kind) }
        slidesAtOnce = true
        hold = {
            .level(value: Double(Self.level(kind)), image: icon.image, text: { "\(Int(($0 * 100).rounded()))%" },
                   set: { Self.set(kind, Float($0)) }, done: { _ in })
        }
        widthAnchor.constraint(equalToConstant: 44).isActive = true
    }
    required init?(coder: NSCoder) { nil }

    static func level(_ kind: Kind) -> Float { kind == .brightness ? Brightness.level : Volume.level }
    static func set(_ kind: Kind, _ level: Float) {
        if kind == .brightness {
            Brightness.level = level
        } else {
            Volume.level = level
            if level > 0, Volume.isMuted { Volume.isMuted = false }
        }
    }
}

extension NSView {
    /// Puts a borderless button over a view that only shows things, so it can be tapped and held.
    @MainActor
    func asButton(tap: @escaping () -> Void, hold: @escaping () -> HoldContent?) -> NSView {
        let button = BarButton()
        button.isBordered = false
        button.tap = tap
        button.hold = hold
        translatesAutoresizingMaskIntoConstraints = false
        button.addSubview(self)
        NSLayoutConstraint.activate([
            leadingAnchor.constraint(equalTo: button.leadingAnchor, constant: 4),
            trailingAnchor.constraint(equalTo: button.trailingAnchor, constant: -4),
            centerYAnchor.constraint(equalTo: button.centerYAnchor),
            button.heightAnchor.constraint(equalToConstant: 30),
        ])
        return button
    }
}
