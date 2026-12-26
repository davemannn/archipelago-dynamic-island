// Help: the small "?" buttons in the settings, and the guide that opens the first time.
import AppKit
import EventKit
import SwiftUI

// MARK: - Help buttons

struct HelpButton: View {
    let title: String
    let text: String
    @State private var isShown = false

    var body: some View {
        Button { isShown.toggle() } label: {
            Image(systemName: "questionmark.circle").font(.system(size: 13)).foregroundStyle(.secondary)
                .frame(width: 20, height: 20).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("What is this?")
        .accessibilityLabel("Help: \(title)")
        .popover(isPresented: $isShown, arrowEdge: .trailing) {
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.headline)
                Text(text).fixedSize(horizontal: false, vertical: true)
            }
            .padding(14).frame(width: 290, alignment: .leading)
        }
    }
}

/// The name of a setting with a "?" beside it.
struct Named: View {
    let title: String
    let help: String
    init(_ title: String, _ help: String) { self.title = title; self.help = help }
    var body: some View {
        HStack(spacing: 4) { Text(title); HelpButton(title: title, text: help) }
    }
}

// MARK: - Guide

@MainActor
enum GuideWindow {
    private static var window: NSWindow?
    private static var observer: NSObjectProtocol?
    static var windowNumber: Int? { window?.windowNumber }

    /// Once, the first time the app opens.
    static func showIfNew() {
        guard !UserDefaults.standard.bool(forKey: "sawGuide") else { return }
        UserDefaults.standard.set(true, forKey: "sawGuide")
        show()
    }

    static func show(_ topic: GuideTopic = .start) {
        window?.close()
        let new = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 780, height: 560),
                           styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        new.title = appName + " Guide"
        new.isReleasedWhenClosed = false
        new.contentView = NSHostingView(rootView: GuideView(topic: topic, close: { window?.close() }))
        new.center()
        observer = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: new, queue: .main) { _ in MainActor.assumeIsolated { window = nil } }
        window = new
        NSApp.activate(ignoringOtherApps: true)
        new.makeKeyAndOrderFront(nil)
    }
}

enum GuideTopic: String, CaseIterable, Identifiable {
    case start = "Start here", touches = "Tap, hold, swipe", buttons = "What each button does", arrange = "Make it yours"
    case island = "Screen island", extras = "Extras", shelf = "Files and AirDrop", fun = "Banner and live lines"
    case permissions = "Permissions", trouble = "If something's off"
    var id: String { rawValue }

    @MainActor static var shown: [GuideTopic] {
        SystemTouchBar.isAvailable ? allCases : allCases.filter { ![.touches, .buttons, .arrange, .fun].contains($0) }
    }

    var symbol: String {
        switch self {
        case .start: return "hand.wave"
        case .touches: return "hand.tap"
        case .buttons: return "square.grid.2x2"
        case .arrange: return "slider.horizontal.3"
        case .island: return "macbook"
        case .extras: return "star"
        case .shelf: return "tray"
        case .fun: return "sparkles"
        case .permissions: return "lock.shield"
        case .trouble: return "wrench.and.screwdriver"
        }
    }
}

struct GuideView: View {
    @State var topic: GuideTopic
    let close: () -> Void
    @ObservedObject private var prefs = Prefs.shared
    @State private var hasAccessibility = AXIsProcessTrusted()
    private var hasBar: Bool { SystemTouchBar.isAvailable }

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(GuideTopic.shown) { item in
                    let isOn = item == topic
                    Button { go(item) } label: {
                        Label { Text(item.rawValue) } icon: { Image(systemName: item.symbol).frame(width: 20) }
                            .foregroundStyle(isOn ? Color.white : .primary)
                            .padding(.horizontal, 10).frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: 7).fill(isOn ? Color.accentColor : .clear))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                }
                Spacer()
            }
            .padding(12).frame(width: 214).background(.primary.opacity(0.04))
            Divider()
            VStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        Text(topic.rawValue).font(.title.bold())
                        page
                    }
                    .padding(24).frame(maxWidth: .infinity, alignment: .leading)
                }
                .id(topic)
                Divider()
                HStack {
                    let all = GuideTopic.shown, at = all.firstIndex(of: topic) ?? 0
                    Button("Settings…") { SettingsWindow.show() }
                    Spacer()
                    Button("Back") { go(all[at - 1]) }.disabled(at == 0)
                    Button(at == all.count - 1 ? "Done" : "Next") { if at == all.count - 1 { close() } else { go(all[at + 1]) } }
                        .keyboardShortcut(.defaultAction)
                }
                .padding(.horizontal, 20).padding(.vertical, 12)
            }
        }
        .frame(width: 780, height: 560)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            hasAccessibility = AXIsProcessTrusted()
        }
    }

    private func go(_ item: GuideTopic) { withAnimation(.easeOut(duration: 0.18)) { topic = item } }

    // MARK: Pages

    @ViewBuilder private var page: some View {
        switch topic {
        case .start:
            if hasBar { TouchBarPreview(page: .main) }
            tip("macbook", "The screen island", "Sits at the top of the screen. Move the pointer to it and it opens, with your music, timer and files.")
            if hasBar {
                tip("rectangle.and.hand.point.up.left", "The Touch Bar page", "Music, clipboard, Dock and more. Open it with the islands button in the Control Strip, at the right end of the Touch Bar.")
            }
            tip("menubar.rectangle", "The menu", "The islands icon in the menu bar has the settings and this guide.")
        case .touches:
            tip("hand.tap", "Tap", "Does the usual thing: play, open, start.")
            tip("hand.point.up.left.and.text", "Hold, slide, let go", "Hold a button and more choices appear. Slide to one without lifting, then let go. Lift straight away and the choices stay for a tap.")
            tip("hand.draw", "Swipe", "Swipe on the song to change track. Swipe the More page and the Dock to scroll.")
            tip("escape", "esc", "Always the first button. Hold it for Force Quit and to turn the display off.")
            tip("ellipsis", "The … button", "Opens the More page, for everything that isn't on the main page.")
        case .buttons:
            VStack(alignment: .leading, spacing: 14) {
                ForEach(Widget.builtIn) { widget in tip(widget.symbol, widget.name, widget.help, Color(nsColor: widget.color)) }
            }
        case .arrange:
            TouchBarPreview(page: .main)
            tip("arrow.up.and.down.and.arrow.left.and.right", "Drag to arrange", "In Settings › Touch Bar, drag buttons between the main page, the More page and the hidden ones.")
            tip("cursorarrow.click", "Click for options", "Click a button there to change what it shows.")
            tip("plus.square", "Your own buttons", "New button… makes one that opens an app or a website, runs a Shortcut, or runs a command.")
            tip("paintpalette", "Colours", "Pick a theme under Themes. Coloured icons and buttons are at the bottom of the Layout page.")
            Button("Open the Touch Bar settings") { SettingsWindow.show(.layout) }
        case .island:
            ScreenIslandPreview()
            tip("cursorarrow.motionlines", "Open and close", "Move the pointer to the top middle of the screen. Move it away to close.")
            tip("music.note", "Music", "Works with Music, Spotify and browsers. The song scrolls by while the island is closed. Click the cover to open the player.")
            tip("doc.on.clipboard", "Everything else", "The row of buttons opens your clipboard history, file shelf, visualizer and more. The visualizer can fill the whole screen: the button is at the bottom right of its page. What has no place on the row is behind the … button. Right-click a button for more choices. Choose and arrange them in Settings › Screen Island.")
            tip("bell", "Messages", "The charger, a low battery, the end of the focus timer and new tracks show here for a moment. During a full-screen video they wait, except the ones that can't. The … button has the last twenty.")
            tip("eyes", "While nothing plays", "Choose what the closed island shows on both sides: the eyes, the time, the weather, the battery and more.")
        case .extras:
            tip("quote.bubble", "Lyrics", "The line being sung, in the closed island, \(hasBar ? "on the Touch Bar " : "")and over the visualizer in full screen. In full screen, L turns them on and off, and [ and ] move them if they come too late or too early. Off until you turn them on.")
            tip("terminal", "Claude Code", "See which sessions are working, waiting for you or ready. Click one to go to its window.")
            tip("video", "Join a meeting", "From ten minutes before a calendar event with a link, the event becomes a Join button.")
            tip("text.viewfinder", "Copy text from the screen", "Press Control-Option-T and drag over a picture or a video. The text in it is copied.")
            tip("function", "Quick maths", "Type 18% of 2400, 5 miles to km, 3 lakh + 20k or 500 usd to inr. Return copies the answer, esc closes it.")
            tip("checklist", "To-dos and water", "Type Call mum tomorrow 6pm and you get a reminder then. The drop counts your glasses of water.")
            tip("app.badge", "Your own scripts", "A script can show a message on the island. Turn it on under Extras, where there is an example to copy.")
            tip("square.and.arrow.up", "Look codes", "Share your theme, banner and visualizer as one line of text, under Themes.")
            Button("Open the Extras settings") { SettingsWindow.show(.extras) }
        case .shelf:
            tip("tray.and.arrow.down", "Park a file", "Start dragging a file and the island grows. Drop the file on the left side to keep it there for later.")
            tip("dot.radiowaves.left.and.right", "Send it with AirDrop", "Drop it on the AirDrop box instead and the AirDrop window opens with it. Click the box to send everything on the shelf, or to choose files when the shelf is empty.")
            tip("arrow.up.doc", "Take it out", "Drag it from the shelf into any app or folder. Right-click it for more.")
            tip("lock", "Nothing moves", "The shelf only remembers where files are. It is empty again after \(appName) quits.")
            if !prefs.shelf { Toggle("Turn on the file shelf", isOn: $prefs.shelf) }
        case .fun:
            LinesPicture().frame(height: 40).padding(8).background(RoundedRectangle(cornerRadius: 8).fill(.black))
            Text("Type something, or drag across the lines.").font(.caption).foregroundStyle(.secondary)
            tip("waveform.path", "Live lines", "They fill the empty end of the main page. They follow the song that plays and the keys you press, and you can play with them with a finger. Tap them to fill the whole Touch Bar, tap again to go back, and hold to choose a style, including classics from old music players. Hold with two fingers to choose the colours. They notice that a key went down, never which one.")
            tip("paintbrush.pointed.fill", "Name banner", "Your name across the whole Touch Bar. Tap it to go back, hold it to choose a style, and hold with two fingers to choose the colours. It also takes over as a screen saver when you stop for a while.")
            HStack {
                Button("Live lines settings") { SettingsWindow.show(.lines) }
                Button("Banner settings") { SettingsWindow.show(.banner) }
            }
        case .permissions:
            HStack(alignment: .top) {
                tip("accessibility", "Accessibility", hasBar ? "For the esc button, unread badges on the Dock and lines that move when you type." : "Not needed on this Mac, which has no Touch Bar.")
                Spacer()
                if hasBar { AccessibilityStatus(isAllowed: $hasAccessibility) }
            }
            if hasBar && Beat.isPossible {
                tip("waveform", "System Audio Recording", "Lets the live lines follow the beat of your music. The sound is never saved or sent. macOS may show a small sign that sound is being recorded while they listen.")
            }
            tip("calendar", "Calendars", "For your next event. macOS asks when you first tap that button.")
            tip("music.note", "Automation", "macOS may ask before \(appName) controls Music or Spotify.")
            tip("wifi", "What goes online", "The weather, after you choose a city. The title and artist of songs, to lrclib.net, after you turn on lyrics. Exchange rates, from open.er-api.com, when you convert money; what you typed is not sent. Nothing else.")
            tip("text.viewfinder", "Screen Recording", "Only to copy text from the screen. macOS asks the first time you use it.")
            tip("doc.on.clipboard", "Clipboard", "Kept in memory only, never saved. What password managers mark as secret is skipped.")
        case .trouble:
            if hasBar {
                tip("moon", "The Touch Bar goes dark", "macOS turns it off after about 75 seconds without input, and apps can't change that. Touch it or press a key.")
                tip("escape", "esc does nothing", "\(appName) needs the Accessibility permission. After an update macOS can forget it while the switch still looks on: remove \(appName) from the list with the minus button, then allow it again.")
                tip("rectangle.badge.xmark", "A button is missing", "The main page may be full. Settings › Touch Bar marks what doesn't fit.")
                tip("waveform.path", "The lines don't move when I type", "That also needs Accessibility. They stay still when Reduce Motion is on.")
            }
            tip("hifispeaker", "A speaker isn't in the list", "Connect it first. AirPlay speakers only appear after you choose them in Control Centre.")
            tip("dot.radiowaves.left.and.right", "AirDrop doesn't open", "Turn on both Wi-Fi and Bluetooth.")
            tip("macbook", "The island doesn't open", "Check Open on hover in Settings › Screen Island. When it's off, click the island.")
        }
    }

    private func tip(_ symbol: String, _ title: String, _ text: String, _ color: Color = .accentColor) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol).font(.system(size: 17)).foregroundStyle(color).frame(width: 28, height: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .semibold))
                Text(text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

struct AccessibilityStatus: View {
    @Binding var isAllowed: Bool
    var body: some View {
        if isAllowed {
            Label("Allowed", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        } else {
            Button("Allow…") { isAllowed = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary) }
        }
    }
}
