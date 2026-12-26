// Light along the edge of the island that moves with the beat. It lives in a window of its own behind the
// island, which lets every click through.
import AppKit
import Combine
import SwiftUI

enum IslandGlowKind: String, CaseIterable, Identifiable {
    case off, music, always
    var id: String { rawValue }
    var name: String { self == .off ? "Off" : self == .music ? "While music plays" : "Always" }
}

@MainActor
final class IslandGlow {
    private let model: IslandModel
    private var panel: NSPanel?
    private var host: NSView?
    private var isListening = false, isBreathing = false
    private var level: CGFloat = 0
    private var heardAt = 0.0
    private static let room = CGSize(width: 60, height: 50)
    init(_ model: IslandModel) { self.model = model }

    /// Behind this window, or gone.
    func update(behind island: NSWindow?, on screen: NSScreen?) {
        let kind = Prefs.shared.islandGlow, plays = NowPlaying.shared.isPlaying
        guard let island, let screen, island.isVisible, kind == .always || (kind == .music && plays) else { return hide() }
        let panel = panel ?? make()
        let size = CGSize(width: max(model.openSize.width, 560) + Self.room.width * 2, height: model.openSize.height + Self.room.height)
        let frame = NSRect(x: (screen.frame.midX - size.width / 2).rounded(), y: screen.frame.maxY - size.height, width: size.width, height: size.height)
        if panel.frame != frame { panel.setFrame(frame, display: true) }
        panel.collectionBehavior = island.collectionBehavior
        panel.order(.below, relativeTo: island.windowNumber)
        let listens = plays && Prefs.shared.linesBeat && Beat.isPossible && !Motion.isReduced
        if listens != isListening {
            isListening = listens
            if listens { Beat.shared.add(self) { [weak self] in self?.hear($0) } } else { Beat.shared.remove(self) }
        }
        breathe(plays && !Motion.isReduced && (!listens || CACurrentMediaTime() - heardAt > 3))
        if !plays { set(0.55, 0.6) }
    }

    func hide() {
        if isListening { Beat.shared.remove(self); isListening = false }
        breathe(false)
        panel?.orderOut(nil)
    }

    private func hear(_ sound: Sound) {
        heardAt = CACurrentMediaTime()
        if isBreathing { breathe(false) }
        let now = CGFloat(sound.low * 0.65 + sound.mid * 0.35)
        level = max(now, level * 0.86)
        set(0.22 + 0.78 * level, 0.06)
    }

    /// Only the opacity changes, which the graphics chip does by itself.
    private func set(_ opacity: CGFloat, _ time: Double) {
        CATransaction.begin()
        CATransaction.setAnimationDuration(time)
        host?.layer?.opacity = Float(opacity)
        CATransaction.commit()
    }

    /// Without the sound itself, a calm rhythm of its own.
    private func breathe(_ on: Bool) {
        guard on != isBreathing else { return }
        isBreathing = on
        guard on else { host?.layer?.removeAnimation(forKey: "breathe"); return }
        let wave = CABasicAnimation(keyPath: "opacity")
        wave.fromValue = 0.35
        wave.toValue = 0.95
        wave.duration = 1.6
        wave.autoreverses = true
        wave.repeatCount = .infinity
        wave.timingFunction = .init(name: .easeInEaseOut)
        wave.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 24)
        host?.layer?.add(wave, forKey: "breathe")
    }

    private func make() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: GlowView(model: model))
        host.sizingOptions = []
        host.wantsLayer = true
        panel.contentView = host
        self.host = host
        self.panel = panel
        return panel
    }

    private struct GlowView: View {
        @ObservedObject var model: IslandModel
        @ObservedObject private var music = NowPlaying.shared
        @ObservedObject private var prefs = Prefs.shared

        private var colors: [Color] {
            guard prefs.tintFromArt, let base = music.tint?.usingColorSpace(.sRGB) else { return LinePaint.intelligence.colors.map { Color(nsColor: $0) } }
            // The colour of the cover, and its neighbours.
            let hue = Double(base.hueComponent), depth = min(1, Double(base.saturationComponent) * 1.15 + 0.12)
            let turns: [Double] = [0, 0.08, -0.07, 0.03, -0.1]
            return turns.map { turn -> Color in
                let turned = (hue + turn + 1).truncatingRemainder(dividingBy: 1)
                return Color(hue: turned, saturation: depth, brightness: 1)
            }
        }

        var body: some View {
            let shape = IslandShape(top: model.isOpen ? 12 : 6, bottom: model.isOpen ? 26 : 10)
            let paint = AngularGradient(colors: colors + [colors[0]], center: .center)
            ZStack {
                shape.stroke(paint, lineWidth: 9).blur(radius: 13)
                shape.stroke(paint, lineWidth: 4).blur(radius: 3.5)
                shape.stroke(paint, lineWidth: 2.4)
            }
            .frame(width: model.size.width, height: model.size.height)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .animation(.easeInOut(duration: 0.6), value: music.title)
        }
    }
}
