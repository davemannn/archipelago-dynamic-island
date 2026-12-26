// The Settings window. Changes apply straight away.
import AppKit
import ServiceManagement
import SwiftUI

@MainActor
enum SettingsWindow {
    private static var window: NSWindow?
    private static var observer: NSObjectProtocol?

    static func show(_ tab: SettingsTab? = nil) {
        if tab != nil { window?.close() }     // reopen on that tab
        if window == nil {
            let new = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 680),
                               styleMask: [.titled, .closable, .miniaturizable], backing: .buffered,
                               defer: false)
            new.title = appName + " Settings"
            new.isReleasedWhenClosed = false
            new.contentView = NSHostingView(rootView: SettingsView(tab: tab ?? .general))
            new.center()
            observer = NotificationCenter.default.addObserver(
                forName: NSWindow.willCloseNotification, object: new, queue: .main) { _ in
                    MainActor.assumeIsolated { window = nil }      // free its memory
                }
            window = new
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    static var windowNumber: Int? { window?.windowNumber }
}

enum LoginItem {
    static var isOn: Bool { SMAppService.mainApp.status == .enabled }
    static func set(_ on: Bool) throws {
        if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
    }
}

enum SettingsTab: String, CaseIterable {
    case general = "General", look = "Themes", screen = "Screen Island", extras = "Extras", layout = "Touch Bar"
    case tools = "Tools", lines = "Live Lines", banner = "Banner", music = "Now Playing", dock = "Dock", status = "Status"

    /// The sections inside the Touch Bar tab.
    static let touchBar: [SettingsTab] = [.layout, .tools, .music, .dock, .status, .banner, .lines]

    /// The tabs along the top. Without a Touch Bar, the banner and the music settings still
    /// matter for the screen island, so they get tabs of their own.
    @MainActor static var top: [SettingsTab] {
        SystemTouchBar.isAvailable ? [.general, .look, .screen, .extras, .layout] : [.general, .look, .screen, .extras, .tools, .lines, .banner, .music]
    }

    /// The tab along the top that this belongs to.
    @MainActor var topTab: SettingsTab {
        SystemTouchBar.isAvailable && Self.touchBar.contains(self) ? .layout : self
    }

    var symbol: String {
        switch self {
        case .general: return "gearshape"
        case .look: return "paintpalette"
        case .layout: return "rectangle.and.hand.point.up.left"
        case .tools: return "wrench.and.screwdriver"
        case .lines: return "waveform.path"
        case .banner: return "paintbrush.pointed"
        case .music: return "music.note"
        case .dock: return "dock.rectangle"
        case .status: return "cloud.sun"
        case .screen: return "macbook"
        case .extras: return "star"
        }
    }
}

struct SettingsView: View {
    @ObservedObject private var prefs = Prefs.shared
    @State var tab = SettingsTab.general
    @Namespace private var space
    @State private var opensAtLogin = LoginItem.isOn
    @State private var loginError: String?
    @State private var hasAccessibility = AXIsProcessTrusted()

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) { ForEach(SettingsTab.top, id: \.self, content: tabButton) }
                .padding(.vertical, 10)
            Divider()
            if tab.topTab == .layout { sections.transition(.move(edge: .top).combined(with: .opacity)) }
            Group {
                switch tab {
                case .general: general
                case .look: look
                case .layout: layout
                case .tools: tools
                case .lines: lines
                case .banner: banner
                case .music: music
                case .dock: dock
                case .status: status
                case .screen: screen
                case .extras: ExtrasSettings()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .id(tab)
            .transition(.opacity.combined(with: .offset(y: 8)))
        }
        .frame(width: 760, height: 680)
    }

    /// The second row, inside the Touch Bar tab.
    private var sections: some View {
        HStack(spacing: 4) {
            ForEach(SettingsTab.touchBar, id: \.self) { item in
                let isOn = tab == item
                Button { open(item) } label: {
                    Label(item == .layout ? "Layout" : item.rawValue, systemImage: item == .layout ? "square.grid.3x1.below.line.grid.1x2" : item.symbol)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(isOn ? Color.white : .primary)
                        .padding(.horizontal, 9).frame(height: 26)
                        .background {
                            if isOn { Capsule().fill(Color.accentColor).matchedGeometryEffect(id: "section", in: space) }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Capsule().fill(.primary.opacity(0.07)))
        .frame(maxWidth: .infinity)
        .padding(.top, 10).padding(.bottom, 8)
        .background(.primary.opacity(0.04))
    }

    private func open(_ item: SettingsTab) {
        withAnimation(.spring(response: 0.32, dampingFraction: 0.8)) { tab = item }
    }

    private func tabButton(_ item: SettingsTab) -> some View {
        let isOn = tab.topTab == item
        return Button { if !isOn { open(item) } } label: {
            VStack(spacing: 4) {
                Image(systemName: item.symbol).font(.system(size: 17)).frame(height: 22)
                Text(item.rawValue).font(.system(size: 11))
            }
            .frame(width: SystemTouchBar.isAvailable ? 100 : 84, height: 48)
            .foregroundStyle(isOn ? Color.accentColor : .secondary)
            .background {
                if isOn {
                    RoundedRectangle(cornerRadius: 8).fill(.primary.opacity(0.08)).matchedGeometryEffect(id: "tab", in: space)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    // MARK: General

    private var general: some View {
        Form {
            Section("Starting up") {
                Toggle("Open \(appName) at login", isOn: Binding(
                    get: { opensAtLogin },
                    set: { on in
                        do { try LoginItem.set(on); loginError = nil } catch { loginError = error.localizedDescription }
                        opensAtLogin = LoginItem.isOn
                    }))
                if let loginError { Text(loginError).foregroundStyle(.red) }
            }
            Section("Permissions") {
                HStack {
                    Named("Accessibility", "Lets \(appName) press esc for you, read the unread badges in the Dock, and notice that you are typing for the live lines. It never looks at which key you press.\n\nmacOS can forget this after an update while the switch still looks on. If esc stops working, remove \(appName) from the list with the minus button and allow it again.")
                    Spacer()
                    AccessibilityStatus(isAllowed: $hasAccessibility)
                }
            }
            Section("Help") {
                HStack {
                    Text("What everything does, and what to try when something's off")
                    Spacer()
                    Button("Open the guide") { GuideWindow.show() }
                }
            }
        }
        .formStyle(.grouped)
        .onReceive(NotificationCenter.default.publisher(
            for: NSApplication.didBecomeActiveNotification)) { _ in hasAccessibility = AXIsProcessTrusted() }
    }

    // MARK: Tools

    private var tools: some View {
        previewed { preview(.only([.timer, .memory, .clips])) } form: {
            Section { focusTimer }
            Section("System stats") {
                Picker(selection: $prefs.systemShows) {
                    ForEach(SystemStats.Shows.offered) { Text($0.name).tag($0) }
                } label: { Named("Button shows", Widget.memory.help) }
                Toggle(isOn: $prefs.showSwap) {
                    Named("Include swap", "Swap is memory macOS had to move to the disk. It is the number after the plus sign. A large one that keeps growing means the Mac needs more memory than it has.")
                }
            }
            Section("Clipboard history") {
                Stepper(value: $prefs.maxClips, in: 1...20) {
                    Named("Remember \(prefs.maxClips) \(prefs.maxClips == 1 ? "item" : "items")", "Text you copied lately. It is kept in memory only and is gone when \(appName) quits. Anything a password manager marks as secret is skipped.")
                }
            }
        }
    }

    private var focusTimer: some View {
        VStack(alignment: .leading, spacing: 8) {
            Named("Focus timer length", "How long the timer runs when you start it with a tap. " + (SystemTouchBar.isAvailable ? "Hold the timer on the Touch Bar to pick another time just once." : "The timer button is in the screen island."))
            TimeButtons(minutes: Binding(get: { Double(prefs.focusMinutes) },
                                         set: { prefs.focusMinutes = Int($0) }),
                        presets: [5, 10, 15, 25, 45, 60, 90], range: 5...180)
        }
        .padding(.vertical, 2)
    }

    // MARK: Live lines

    private var lines: some View {
        previewed {
            if SystemTouchBar.isAvailable { TouchBarPreview(page: .main) }
            LinesPicture(isExpanded: true).frame(height: 48).padding(.vertical, 6)
                .background(.black).clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            Text("Drag across it to try it, or play a song.").font(.caption).foregroundStyle(.secondary)
        } form: {
            Section {
                LabeledContent("Live lines") { styles(LineStyle.modern) }
                LabeledContent("Player classics") { styles(LineStyle.classics) }
                Text(prefs.linesStyle.help).font(.caption).foregroundStyle(.secondary)
                Picker("Colours", selection: $prefs.linesPaint) {
                    ForEach(LinePaint.allCases) { Text($0.name).tag($0) }
                }
                .pickerStyle(.segmented)
            }
            if SystemTouchBar.isAvailable {
                Section("Touch Bar") {
                    Toggle(isOn: $prefs.lines) {
                        Named("Fill the end of the main page", "They take whatever room is left, and never push a button off the page. If the page is full they don't show, but you can add the Visualizer button under Layout.\n\nTap them to fill the whole Touch Bar, and tap again to go back. Hold to choose another style, or hold with two fingers to choose the colours.")
                    }
                }
            }
            Section("Movement") {
                Toggle(isOn: $prefs.linesAwake) {
                    Named("No screen saver while it's open", "While the visualizer fills the Touch Bar or the island and something plays, the name banner doesn't take over, and the Mac's display stays on without its screen saver.\n\nmacOS still turns the Touch Bar itself off after about 75 seconds without input. Apps can't change that. Any key or touch brings it back.")
                }
                Toggle(isOn: $prefs.linesTyping) {
                    Named("Move when I type", "Only that a key went down is noticed. Which key is never looked at or kept. It needs the Accessibility permission to notice typing in other apps.")
                }
                if prefs.linesTyping && !hasAccessibility {
                    HStack {
                        Text("Needs the Accessibility permission.").font(.caption).foregroundStyle(.orange)
                        Spacer()
                        AccessibilityStatus(isAllowed: $hasAccessibility)
                    }
                }
                Toggle("Move while music plays", isOn: $prefs.linesMusic)
                if prefs.linesMusic && Beat.isPossible {
                    Toggle(isOn: $prefs.linesBeat) {
                        Named("Follow the beat", "Listens to what your Mac is playing, only while music plays and the lines are showing. macOS asks for permission the first time. The sound is turned into loudness numbers straight away. It is never saved or sent.\n\nWhen this is off, the lines sway in a rhythm of their own.")
                    }
                    if prefs.linesBeat {
                        HStack {
                            Text("Lines not on the beat? Allow \(appName) under System Audio Recording.").font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            Button("Open…") { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AudioCapture")!) }
                        }
                    }
                }
            }
        }
    }

    private func styles(_ list: [LineStyle]) -> some View {
        HStack(spacing: 5) {
            ForEach(list) { style in
                let isOn = prefs.linesStyle == style
                Button { prefs.linesStyle = style } label: {
                    Text(style.name).font(.system(size: 12, weight: .medium)).fixedSize().foregroundStyle(isOn ? Color.white : .primary)
                        .padding(.horizontal, 9).frame(height: 26)
                        .background(Capsule().fill(isOn ? Color.accentColor : .primary.opacity(0.08))).contentShape(Capsule())
                }
                .buttonStyle(PressStyle()).help(style.help).accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
    }

    private var saverSection: some View {
        Section("Touch Bar screen saver") {
            VStack(alignment: .leading, spacing: 8) {
                Named("Show the banner when I stop for", "After this long without a key, click or touch, the banner takes over the Touch Bar. Move the pointer, or touch the banner, to end it.\n\nmacOS turns the Touch Bar off after about 75 seconds without input. Apps can't change that, so the banner ends then too.")
                TimeButtons(minutes: $prefs.saverMinutes, presets: [0.25, 0.5, 0.75, 1], range: 0.25...1, step: 0.25, never: true)
            }
            .padding(.vertical, 2)
            HStack {
                Text("Move the pointer or touch the banner to end it.").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Try it now") { Live.shared.previewSaver() }
            }
        }
    }

    // MARK: Themes

    private var look: some View {
        VStack(spacing: 0) {
            pinned { preview(.main) }
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text("Themes colour both islands. Match my Mac follows light and dark mode and your accent colour.")
                        .foregroundStyle(.secondary)
                    LookCodes()
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 16), count: 3), spacing: 18) {
                        ForEach([Theme.system] + Theme.premade) { theme in
                            ThemeCard(theme: theme, isOn: prefs.theme == theme.id) {
                                withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { prefs.theme = theme.id }
                            }
                        }
                    }
                }
                .padding(20)
            }
        }
    }

    // MARK: Touch Bar

    private var layout: some View {
        VStack(spacing: 0) {
            pinned { TouchBarPreview(page: .main) }
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    LayoutEditor(openTab: open)
                    Divider()
                    Toggle(isOn: $prefs.fullWidth) {
                        Named("Use the whole Touch Bar", "Hides Apple's Control Strip (brightness, volume, Siri) while \(appName) is open, which leaves room for about six more buttons. Put Brightness and volume on a page to keep those at hand.")
                    }
                    Toggle(isOn: $prefs.openAtStart) {
                        Named("Open on the Touch Bar when \(appName) starts", "Otherwise, open it with the islands button in the Control Strip, or from the menu bar.")
                    }
                    Picker(selection: $prefs.colors) {
                        Text("Off").tag(Prefs.Colors.off)
                        Text("Coloured icons").tag(Prefs.Colors.icons)
                        Text("Coloured buttons").tag(Prefs.Colors.buttons)
                    } label: {
                        Named("Button colours", "Gives every kind of button its own colour, so it's quicker to find. Buttons that show a state, like a running timer or a low battery, keep their usual colours. The song keeps the colour of its cover.")
                    }
                    .pickerStyle(.segmented).fixedSize()
                }
                .padding(20)
            }
        }
    }

    /// The Touch Bar, or the screen island on a Mac that has none.
    @ViewBuilder private func preview(_ page: TouchBarPreview.Page) -> some View {
        if SystemTouchBar.isAvailable { TouchBarPreview(page: page) } else { ScreenIslandPreview() }
    }

    /// The preview stays in view above the settings it shows.
    private func pinned<V: View>(@ViewBuilder _ content: () -> V) -> some View {
        VStack(spacing: 8, content: content)
            .padding(.horizontal, 20).padding(.vertical, 14)
            .frame(maxWidth: .infinity)
            .background(.primary.opacity(0.04))
            .overlay(alignment: .bottom) { Divider() }
    }

    private func previewed<P: View, V: View>(@ViewBuilder _ preview: () -> P, @ViewBuilder form: () -> V) -> some View {
        VStack(spacing: 0) {
            pinned(preview)
            Form(content: form).formStyle(.grouped)
        }
    }

    // MARK: Banner

    private var banner: some View {
        previewed {
            Banner().frame(height: 60)
            Text("Click the banner for the next style. The screen island shows the same banner.")
                .font(.caption).foregroundStyle(.secondary)
        } form: {
            Section {
                TextField("Text", text: $prefs.bannerText, prompt: Text(Prefs.systemName))
                Picker("Style", selection: $prefs.bannerStyle) {
                    ForEach(BannerStyle.allCases) { Text($0.name).tag($0.rawValue) }
                }
                Picker("Colours", selection: $prefs.bannerPaint) {
                    ForEach(BannerPaint.allCases) { Text($0.name).tag($0.rawValue) }
                }
                .pickerStyle(.segmented)
                Slider(value: $prefs.bannerSpeed, in: 15...160) { Text("Speed") }
                Toggle(isOn: $prefs.bannerLeet) { Named("L33t speak", "Swaps letters for numbers that look like them, so \"elite\" becomes \"3l1t3\".") }
            }
            if SystemTouchBar.isAvailable { saverSection }
        }
    }

    // MARK: Now playing

    private var music: some View {
        previewed { preview(.only([.previous, .media, .next])) } form: {
            Section {
                Toggle("Album cover", isOn: $prefs.showArt)
                Toggle(isOn: $prefs.showBars) { Named("Moving bars", "The small bars beside the song while it plays. Also in the screen island.") }
                Toggle(isOn: $prefs.tintFromArt) { Named("Colour from the cover", "Colours the button like the album cover. Also in the screen island.") }
            }
            if SystemTouchBar.isAvailable {
                Section("Button") {
                    Slider(value: $prefs.mediaWidth, in: 100...320, step: 10) {
                        Text("Width: \(Int(prefs.mediaWidth))")
                    }
                    Text("Tap to play or pause, swipe to change track, or hold and slide to seek.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    // MARK: Dock

    private var dock: some View {
        previewed { TouchBarPreview(page: .dock) } form: {
            Section {
                Toggle("Finder", isOn: $prefs.dockFinder)
                Toggle("Trash", isOn: $prefs.dockTrash)
                Toggle(isOn: $prefs.dockOnlyRunning) { Named("Only running apps", "Leaves out apps that sit in your Dock but aren't open.") }
                Toggle(isOn: $prefs.dockBadges) { Named("Unread badges", "The red numbers from the Dock, such as unread mail. Reading them needs the Accessibility permission.") }
                if prefs.dockBadges && !hasAccessibility {
                    Text("Badges need the Accessibility permission, under General.")
                        .font(.caption).foregroundStyle(.orange)
                }
            } footer: {
                Text("Tap an app to open it. Tap the app you're using to see all its windows.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    // MARK: Status and weather

    private var status: some View {
        previewed { TouchBarPreview(page: .only([.status, .weather])) } form: {
            Section("Status widget") {
                Toggle("Date", isOn: $prefs.statusDate)
                Toggle("Clock", isOn: $prefs.statusClock)
                Toggle("Wi-Fi signal", isOn: $prefs.statusWifi)
                Toggle("Battery", isOn: $prefs.statusBattery)
            }
            Section("Weather widget") { CityPicker(prefs: prefs) }
        }
    }

    // MARK: Screen island

    private var screen: some View {
        VStack(spacing: 0) {
            pinned { ScreenIslandPreview() }
            screenOptions
        }
    }

    private var eyeChoices: some View {
        HStack(spacing: 5) {
            ForEach(EyeKind.allCases) { kind in
                Button { prefs.eyes = kind } label: {
                    Eyes(kind: kind).frame(width: Eyes.size.width, height: Eyes.size.height).padding(.horizontal, 7).padding(.vertical, 5)
                        .background(Capsule().fill(.black))
                        .overlay(Capsule().strokeBorder(prefs.eyes == kind ? Color.accentColor : .clear, lineWidth: 2.5))
                        .contentShape(Capsule())
                }
                .buttonStyle(PressStyle()).help(kind.name).accessibilityLabel(kind.name).accessibilityAddTraits(prefs.eyes == kind ? .isSelected : [])
            }
        }
    }

    private var screenOptions: some View {
        Form {
            Section {
                Toggle("Show the screen island", isOn: $prefs.screenIsland)
            }
            Section("Opening") {
                Toggle(isOn: $prefs.screenHover) { Named("Open on hover", "The island opens as soon as the pointer reaches it. When this is off, click it.") }
                Toggle(isOn: $prefs.screenIdle) { Named("Keep the island when idle", "Shows what you choose under Closed island, or a thin strip, while nothing is going on. When this is off, the island only appears with music, a timer or a message.") }
                Toggle(isOn: $prefs.quiet) { Named("Quiet while something fills the screen", "Messages wait during a full-screen video, game or call, and come back as one when it's over. What can't wait still shows: a low battery, the end of the timer, a to-do that is due and a meeting about to start.\n\nThe last ones stay under Messages, behind the … button on the island.") }
                Toggle(isOn: $prefs.screenFullScreen) { Named("Show over full-screen apps", "When this is off, the island hides while a video, a game or another app fills the screen.") }
            }
            .disabled(!prefs.screenIsland)
            Section("Closed island") {
                Picker("Left", selection: $prefs.closedLeft) { ForEach(ClosedSlot.allCases) { Text($0.name).tag($0) } }
                Picker(selection: $prefs.closedRight) { ForEach(ClosedSlot.allCases) { Text($0.name).tag($0) } } label: {
                    Named("Right", "What the closed island shows on both sides while no music plays and no timer runs. Set both to Nothing for a thin strip instead.\n\nWeather needs a city, which you choose \(SystemTouchBar.isAvailable ? "under Touch Bar › Status" : "at the bottom of this page").")
                }
                LabeledContent { eyeChoices } label: { Named("Eyes", "They look at the pointer and blink now and then. They stay still when Reduce Motion is on.") }
                Picker(selection: $prefs.islandGlow) { ForEach(IslandGlowKind.allCases) { Text($0.name).tag($0) } } label: {
                    Named("Glow around the island", "Light along its edge, in the colours of the album cover. It moves with the beat when Follow the beat is on, under Live Lines, and breathes slowly when it isn't.")
                }
            }
            .disabled(!prefs.screenIsland)
            Section("Buttons") {
                IslandToolsEditor()
                Toggle(isOn: $prefs.islandColors) { Named("Coloured icons", "Gives every button on the island its own colour.") }
                Picker(selection: $prefs.systemShows) {
                    ForEach(SystemStats.Shows.offered) { Text($0.name).tag($0) }
                } label: { Named("System stats show", "The same choice as for the Touch Bar button. Click the numbers on the island for all the details.") }
            }
            .disabled(!prefs.screenIsland)
            Section("Contents") {
                Picker(selection: $prefs.islandIdle) {
                    ForEach(IslandIdle.allCases) { Text($0.name).tag($0) }
                } label: { Named("When nothing plays, show", "What fills the open island without music. The clipboard history shows the time and date until you copy something.") }
                Toggle(isOn: $prefs.screenSong) { Named("Song in the closed island", "The title, artist and album scroll by while something plays, next to the time that is left. When this is off, the island stays smaller.") }
                Toggle(isOn: $prefs.screenTrackPeek) { Named("Announce new tracks", "Shows the title for a moment when the song changes.") }
                Toggle("Glow behind the album cover", isOn: $prefs.screenGlow)
                Toggle(isOn: $prefs.shelf) { Named("File shelf and AirDrop", "Drag a file towards the top of the screen. Drop it on the shelf to keep it at hand, or on the AirDrop box to send it. Nothing is copied or moved.") }
            }
            .disabled(!prefs.screenIsland)
            if !SystemTouchBar.isAvailable && prefs.islandTools.contains(.weather) {
                Section("Weather") { CityPicker(prefs: prefs) }
            }
        }
        .formStyle(.grouped)
    }
}

private struct CityPicker: View {
    @ObservedObject var prefs: Prefs
    @State private var search = ""
    @State private var results: [City] = []
    @State private var message: String?

    var body: some View {
        if !prefs.city.isEmpty {
            HStack {
                Text(prefs.city)
                Spacer()
                Button("Remove") { prefs.city = "" }
            }
            Picker("Temperature", selection: $prefs.fahrenheit) {
                Text("°C").tag(false)
                Text("°F").tag(true)
            }
            .pickerStyle(.segmented)
        }
        HStack {
            TextField("City", text: $search, prompt: Text("Find a city")).onSubmit(find)
            Button("Search", action: find).disabled(search.isEmpty)
        }
        if let message { Text(message).foregroundStyle(.secondary) }
        ForEach(results) { city in
            Button(city.label) {
                prefs.latitude = city.latitude
                prefs.longitude = city.longitude
                prefs.city = city.name
                results = []
                search = ""
            }
            .buttonStyle(.link)
        }
        Text("The search and the city's position go to open-meteo.com. Nothing is sent until you choose a city here. Then drag Weather onto a page under Layout.")
            .font(.caption).foregroundStyle(.secondary)
    }

    private func find() {
        guard !search.isEmpty else { return }
        message = "Searching…"
        Task {
            results = await Weather.search(search)
            message = results.isEmpty ? "No city found. Check the spelling and your connection." : nil
        }
    }
}
