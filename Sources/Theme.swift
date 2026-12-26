// Colours for both islands. "System" follows the Mac's light or dark look and its accent colour.
import AppKit
import SwiftUI

struct Theme: Identifiable {
    let id: String
    let name: String
    let top: NSColor             // screen island background
    let bottom: NSColor
    let ink: NSColor             // text and icons on it
    let accent: NSColor          // anything that is on, such as the focus timer
    let button: NSColor?         // Touch Bar buttons; nil keeps Apple's grey

    /// The accent as a Touch Bar button colour. White text has to stay readable on it.
    var activeButton: NSColor {
        guard let color = accent.usingColorSpace(.sRGB) else { return accent }
        let light = 0.299 * color.redComponent + 0.587 * color.greenComponent + 0.114 * color.blueComponent
        return color.blended(withFraction: max(0, light - 0.42), of: .black) ?? color
    }

    private static func rgb(_ hex: Int) -> NSColor {
        NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255,
                blue: CGFloat(hex & 255) / 255, alpha: 1)
    }

    @MainActor static var system: Theme {
        let isDark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return Theme(id: "system", name: "Match my Mac", top: isDark ? rgb(0x000000) : rgb(0xFBFBFD),
                     bottom: isDark ? rgb(0x0A0A0C) : rgb(0xECECF0), ink: isDark ? .white : rgb(0x1D1D1F),
                     accent: .controlAccentColor, button: nil)
    }

    /// For a screen with a notch: black at the top, so the island and the notch look like one shape.
    var besideNotch: Theme {
        let color = top.usingColorSpace(.sRGB) ?? top
        let isLight = 0.299 * color.redComponent + 0.587 * color.greenComponent + 0.114 * color.blueComponent > 0.5
        return Theme(id: id, name: name, top: .black, bottom: isLight ? Self.rgb(0x0A0A0C) : bottom,
                     ink: isLight ? .white : ink, accent: accent, button: button)
    }

    static let premade = [
        Theme(id: "midnight", name: "Midnight", top: rgb(0x000000), bottom: rgb(0x000000), ink: .white,
              accent: rgb(0x5E5CE6), button: nil),
        Theme(id: "nightcity", name: "Night City", top: rgb(0x17130A), bottom: rgb(0x050507), ink: rgb(0xFCEE0A),
              accent: rgb(0xFF2A4D), button: rgb(0x4A4200)),
        Theme(id: "synthwave", name: "Synthwave", top: rgb(0x2B0B4F), bottom: rgb(0x0B0420), ink: rgb(0xFFD6F5),
              accent: rgb(0xFF3CAC), button: rgb(0x3D1767)),
        Theme(id: "terminal", name: "Terminal", top: rgb(0x03110A), bottom: rgb(0x000000), ink: rgb(0x7CFFB0),
              accent: rgb(0x12B855), button: rgb(0x0B3A20)),
        Theme(id: "ocean", name: "Deep Sea", top: rgb(0x06263F), bottom: rgb(0x020B17), ink: rgb(0xD8F3FF),
              accent: rgb(0x0A9BD8), button: rgb(0x0E3A5C)),
        Theme(id: "ember", name: "Ember", top: rgb(0x33110A), bottom: rgb(0x0E0403), ink: rgb(0xFFE7D6),
              accent: rgb(0xFF6A2B), button: rgb(0x56200F)),
        Theme(id: "sakura", name: "Sakura", top: rgb(0xFFF1F6), bottom: rgb(0xFFD3E2), ink: rgb(0x5A1533),
              accent: rgb(0xE8447C), button: rgb(0x6B2743)),
        Theme(id: "arctic", name: "Arctic", top: rgb(0xF4FAFF), bottom: rgb(0xD6E8F7), ink: rgb(0x12324A),
              accent: rgb(0x2B7FD0), button: rgb(0x2A4C68)),
    ]
}

@MainActor
final class Themes: ObservableObject {
    static let shared = Themes()
    @Published private(set) var current = Theme.system
    private var appearance: NSKeyValueObservation?
    var changed: () -> Void = {}

    func start() {
        appearance = NSApp.observe(\.effectiveAppearance) { [weak self] _, _ in
            DispatchQueue.main.async { self?.reload() }
        }
        NotificationCenter.default.addObserver(self, selector: #selector(reload),
                                               name: NSColor.systemColorsDidChangeNotification, object: nil)
        reload()
    }

    func theme(_ id: String) -> Theme { Theme.premade.first { $0.id == id } ?? .system }

    @objc func reload() {
        withAnimation(.easeInOut(duration: 0.35)) { current = theme(Prefs.shared.theme) }
        changed()
    }
}

extension Color {
    @MainActor static var themeAccent: Color { Color(nsColor: Themes.shared.current.accent) }
}

// MARK: - Movement

/// Small springs for Touch Bar views. All of them do nothing when Reduce Motion is on.
@MainActor
enum Motion {
    static var isReduced: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    private static func spring(_ key: String, from: Any, to: Any, delay: Double = 0,
                               bounce: CGFloat = 22, stiffness: CGFloat = 320) -> CASpringAnimation {
        let animation = CASpringAnimation(keyPath: key)
        animation.fromValue = from
        animation.toValue = to
        animation.mass = 1
        animation.stiffness = stiffness
        animation.damping = bounce
        animation.duration = min(animation.settlingDuration, 0.9)
        animation.beginTime = CACurrentMediaTime() + delay
        animation.fillMode = .backwards
        return animation
    }

    /// Slides a view in from one side while it fades up.
    static func enter(_ view: NSView, from distance: CGFloat, delay: Double = 0) {
        guard !isReduced else { return }
        view.wantsLayer = true
        view.layer?.add(spring("transform.translation.x", from: distance, to: 0, delay: delay, bounce: 46, stiffness: 700), forKey: "enter")
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.duration = 0.12
        fade.beginTime = CACurrentMediaTime() + delay
        fade.fillMode = .backwards
        view.layer?.add(fade, forKey: "fade")
    }

    /// Scales around the view's middle and stays there until called again.
    static func scale(_ view: NSView, to scale: CGFloat, from: CGFloat? = nil) {
        view.wantsLayer = true
        guard let layer = view.layer else { return }
        func matrix(_ scale: CGFloat) -> CATransform3D {
            // AppKit layers scale around a corner, so shift them back to the middle.
            let anchor = layer.anchorPoint, size = layer.bounds.size
            let dx = (0.5 - anchor.x) * size.width * (1 - scale), dy = (0.5 - anchor.y) * size.height * (1 - scale)
            return CATransform3DScale(CATransform3DMakeTranslation(dx, dy, 0), scale, scale, 1)
        }
        let start = from.map(matrix) ?? layer.presentation()?.transform ?? layer.transform
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.transform = matrix(scale)
        CATransaction.commit()
        guard !isReduced else { return }
        layer.add(spring("transform", from: start, to: matrix(scale), bounce: 18), forKey: "scale")
    }
}
