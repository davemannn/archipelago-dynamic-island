// The visualizer over the whole screen. Move the pointer and the music controls appear; leave it alone
// and they fade away again, together with the pointer.
import AppKit
import SwiftUI

@MainActor
final class FullVisualizer: ObservableObject {
    static let shared = FullVisualizer()

    @Published private(set) var showsControls = false
    var isOpen: Bool { window != nil }
    /// Called after it opened or closed.
    var changed: () -> Void = {}
    /// The controls stay while the pointer is on them.
    var isOnControls = false { didSet { if isOnControls != oldValue { wake() } } }

    private var window: Window?
    private var before: NSRunningApplication?        // gets the keyboard back
    private var observers: [NSObjectProtocol] = []
    private var fade: DispatchWorkItem?
    private var isMenuOpen = false
    private var lastPlace = NSPoint.zero
    private static let patience = 2.5

    private final class Window: NSWindow {
        override var canBecomeKey: Bool { true }
        override var canBecomeMain: Bool { true }
        override func constrainFrameRect(_ rect: NSRect, to screen: NSScreen?) -> NSRect { rect }
        override func sendEvent(_ event: NSEvent) {
            let full = FullVisualizer.shared
            switch event.type {
            case .keyDown where full.pressed(event): return
            case .mouseMoved, .leftMouseDragged: full.pointerMoved()
            case .leftMouseDown:
                full.wake()
                if event.clickCount == 2, !full.isOnControls { return full.close() }
            default: break
            }
            super.sendEvent(event)
        }
    }

    func open(on screen: NSScreen? = NSScreen.screens.first) {
        guard window == nil, let screen else { return }
        let window = Window(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.title = "Visualizer"
        window.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 4)      // over the menu bar
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .ignoresCycle]
        window.backgroundColor = .black
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        window.acceptsMouseMovedEvents = true
        let host = NSHostingView(rootView: FullVisualizerView())
        host.sizingOptions = []
        window.contentView = host
        window.setFrame(screen.frame, display: false)
        window.alphaValue = 0
        self.window = window
        let front = NSWorkspace.shared.frontmostApplication
        before = front?.processIdentifier == getpid() ? nil : front

        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        NSAnimationContext.runAnimationGroup { $0.duration = 0.3; window.animator().alphaValue = 1 }

        func watch(_ name: Notification.Name, _ act: @escaping @MainActor () -> Void) {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated(act)
            })
        }
        // Another app came to the front, and it would be hidden behind this.
        watch(NSApplication.didResignActiveNotification) { [weak self] in self?.close(returns: false) }
        watch(NSApplication.didChangeScreenParametersNotification) { [weak self] in self?.close() }
        watch(NSMenu.didBeginTrackingNotification) { [weak self] in self?.isMenuOpen = true; self?.wake() }
        watch(NSMenu.didEndTrackingNotification) { [weak self] in self?.isMenuOpen = false; self?.wake() }
        lastPlace = NSEvent.mouseLocation
        wake()                               // once at the start, so it's clear how to leave
        changed()
    }

    func close(returns: Bool = true) {
        guard let window else { return }
        self.window = nil
        fade?.cancel()
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        isMenuOpen = false
        isOnControls = false
        fade?.cancel()
        showsControls = false
        NSCursor.setHiddenUntilMouseMoves(false)
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.2; window.animator().alphaValue = 0 }, completionHandler: {
            MainActor.assumeIsolated {
                window.orderOut(nil)
                window.contentView = nil             // stops the drawing and the listening
            }
        })
        if returns { before?.activate(options: []) }
        before = nil
        changed()
    }

    private func pointerMoved() {
        let place = NSEvent.mouseLocation
        // A nudge of the table is not a wish for controls.
        guard hypot(place.x - lastPlace.x, place.y - lastPlace.y) > 3 else { return }
        lastPlace = place
        wake()
    }

    /// Shows the controls, and starts waiting again.
    private func wake() {
        guard isOpen else { return }
        if !showsControls { withAnimation(.easeOut(duration: 0.2)) { showsControls = true } }
        fade?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.isOpen, !self.isMenuOpen, !self.isOnControls else { return }
            guard NSEvent.pressedMouseButtons == 0 else { return self.wake() }
            withAnimation(.easeInOut(duration: 0.7)) { self.showsControls = false }
            NSCursor.setHiddenUntilMouseMoves(true)
        }
        fade = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.patience, execute: work)
    }

    private func pressed(_ event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return false }
        let music = NowPlaying.shared
        switch event.keyCode {
        case 53: close()                                             // esc
        case 49: if !event.isARepeat { music.playPause(); wake() }    // space
        case 123: if !event.isARepeat { music.previous(); wake() }
        case 124: if !event.isARepeat { music.next(); wake() }
        case 125: step(1)
        case 126: step(-1)
        case 37: if !event.isARepeat { Prefs.shared.lyrics.toggle(); wake() }      // L
        case 33: Lyrics.shared.shift -= 0.25; wake()                 // [ and ]
        case 30: Lyrics.shared.shift += 0.25; wake()
        default: return false
        }
        return true
    }

    private func step(_ by: Int) {
        let all = LineStyle.modern + LineStyle.classics, at = all.firstIndex(of: Prefs.shared.linesStyle) ?? 0
        Prefs.shared.linesStyle = all[(at + by + all.count) % all.count]
        wake()
    }
}

private struct FullVisualizerView: View {
    @ObservedObject private var full = FullVisualizer.shared
    @ObservedObject private var music = NowPlaying.shared
    @ObservedObject private var prefs = Prefs.shared
    @ObservedObject private var lyrics = Lyrics.shared

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.black
            let hasWords = lyrics.state == .found
            HDPicture().accessibilityLabel("Visualizer").opacity(hasWords ? 0.5 : 1).animation(.easeInOut(duration: 0.8), value: hasWords)
            if hasWords { FullLyrics().transition(.opacity) }
            controls
                .onHover { full.isOnControls = $0 }
                .padding(.bottom, 44)
                .opacity(full.showsControls ? 1 : 0)
                .offset(y: full.showsControls ? 0 : 12)
                .allowsHitTesting(full.showsControls)
        }
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
    }

    private var controls: some View {
        VStack(spacing: 14) {
            if music.player != nil {
                HStack(spacing: 14) {
                    cover
                    VStack(alignment: .leading, spacing: 2) {
                        Text(music.title).font(.system(size: 16, weight: .semibold)).foregroundStyle(.white)
                        if !music.artist.isEmpty { Text(music.artist).font(.system(size: 13)).foregroundStyle(.white.opacity(0.65)) }
                    }
                    .lineLimit(1)
                    Spacer(minLength: 12)
                    HStack(spacing: 20) {
                        button("backward.fill", "Previous track", 17) { music.previous() }
                        button(music.isPlaying ? "pause.fill" : "play.fill", music.isPlaying ? "Pause" : "Play", 26) { music.playPause() }
                        button("forward.fill", "Next track", 17) { music.next() }
                    }
                }
                if music.duration > 0 { Progress(music: music, tint: .white, ink: .white) }
            }
            HStack(spacing: 10) {
                if music.player == nil {
                    Text("Nothing is playing").font(.system(size: 13)).foregroundStyle(.white.opacity(0.65))
                    Spacer()
                }
                StyleMenu()
                Picker("Colours", selection: $prefs.linesPaint) { ForEach(LinePaint.allCases) { Text($0.name).tag($0) } }
                    .labelsHidden().controlSize(.small).fixedSize()
                if music.player != nil {
                    Spacer()
                    words
                }
                button("arrow.down.right.and.arrow.up.left", "Leave full screen (esc)", 14) { full.close() }
            }
        }
        .padding(18)
        .frame(width: 580)
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Color(white: 0.09).opacity(0.86)))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(.white.opacity(0.12)))
    }

    @ViewBuilder private var words: some View {
        if prefs.lyrics {
            switch lyrics.state {
            case .looking: Text("Looking for the words…").font(.system(size: 11)).foregroundStyle(.white.opacity(0.55))
            case .none: Text("No words for this one").font(.system(size: 11)).foregroundStyle(.white.opacity(0.55))
            case .found:
                Picker("Words", selection: $prefs.lyricStyle) { ForEach(LyricStyle.allCases) { Text($0.name).tag($0) } }
                    .labelsHidden().controlSize(.small).fixedSize()
                if lyrics.shift != 0 { Text(String(format: "%+.2g s", lyrics.shift)).font(.system(size: 11)).monospacedDigit().foregroundStyle(.white.opacity(0.55)) }
            case .off: EmptyView()
            }
        }
        button(prefs.lyrics ? "quote.bubble.fill" : "quote.bubble",
               prefs.lyrics ? "Hide the lyrics (L). Too early or late? Press [ or ]" : "Show the lyrics (L). The title and artist go to lrclib.net to find them", 14) { prefs.lyrics.toggle() }
    }

    private var cover: some View {
        ZStack {
            if let art = music.art { Image(nsImage: art).resizable().aspectRatio(contentMode: .fill) } else {
                Color.white.opacity(0.12)
                Image(systemName: "music.note").font(.system(size: 22)).foregroundStyle(.white.opacity(0.6))
            }
        }
        .frame(width: 54, height: 54)
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .accessibilityHidden(true)
    }

    private func button(_ symbol: String, _ label: String, _ size: CGFloat, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Image(systemName: symbol).font(.system(size: size, weight: .medium)).foregroundStyle(.white)
                .frame(width: 34, height: 34).contentShape(Rectangle())
        }
        .buttonStyle(PressStyle()).help(label).accessibilityLabel(label)
    }
}
