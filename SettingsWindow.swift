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
    case general = "General", look = "Themes", layout = "Touch Bar", banner = "Banner", music = "Now Playing"
    case dock = "Dock", status = "Status", screen = "Screen Island"

    var symbol: String {
        switch self {
        case .general: return "gearshape"
        case .look: return "paintpalette"
        case .layout: return "rectangle.and.hand.point.up.left"
        case .banner: return "paintbrush.pointed"
        case .music: return "music.note"
        case .dock: return "dock.rectangle"
        case .status: return "cloud.sun"
        case .screen: return "macbook"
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
            HStack(spacing: 6) { ForEach(SettingsTab.allCases, id: \.self, content: tabButton) }
                .padding(.vertical, 10)
            Divider()
            Group {
                switch tab {
                case .general: general
                case .look: look
                case .layout: layout
                case .banner: banner
                case .music: music
                case .dock: dock
                case .status: status
                case .screen: screen
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .id(tab)
            .transition(.opacity.combined(with: .offset(y: 8)))
        }
        .frame(width: 760, height: 680)
    }

    private func tabButton(_ item: SettingsTab) -> some View {
        Button { withAnimation(.spring(response: 0.32, dampingFraction: 0.8)) { tab = item } } label: {
            VStack(spacing: 4) {
                Image(systemName: item.symbol).font(.system(size: 17)).frame(height: 22)
                Text(item.rawValue).font(.system(size: 11))
            }
            .frame(width: 84, height: 48)
            .foregroundStyle(tab == item ? Color.accentColor : .secondary)
            .background {
                if tab == item {
                    RoundedRectangle(cornerRadius: 8).fill(.primary.opacity(0.08)).matchedGeometryEffect(id: "tab", in: space)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(tab == item ? .isSelected : [])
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
                Toggle("Open the Touch Bar island when \(appName) starts", isOn: $prefs.openAtStart)
            }
            Section("Tools") {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Focus timer")
                    TimeButtons(minutes: Binding(get: { Double(prefs.focusMinutes) },
                                                 set: { prefs.focusMinutes = Int($0) }),
                                presets: [5, 10, 15, 25, 45, 60, 90], range: 5...180)
                }
                .padding(.vertical, 2)
                Stepper("Clipboard history: \(prefs.maxClips) items", value: $prefs.maxClips, in: 1...20)
                Picker("System button shows", selection: $prefs.systemShows) {
                    Text("CPU and memory").tag("both")
                    Text("CPU").tag("cpu")
                    Text("Memory").tag("memory")
                    Text("Temperature").tag("heat")
                }
                Toggle("Show swap beside memory", isOn: $prefs.showSwap)
            }
            Section("Touch Bar screen saver") {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Show the name banner when the Mac is idle for")
                    TimeButtons(minutes: $prefs.saverMinutes, presets: [0.5, 1, 2, 5, 10], range: 1...60, step: 1, never: true)
                }
                .padding(.vertical, 2)
                Toggle("Keep the Touch Bar lit while it runs", isOn: $prefs.saverKeepLit)
                    .disabled(prefs.saverMinutes == 0)
                HStack {
                    Text("Move the pointer, or touch the banner, to end it.")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Try it now") { Live.shared.previewSaver() }
                }
            }
            Section("Permissions") {
                HStack {
                    VStack(alignment: .leading) {
                        Text("Accessibility")
                        Text("Needed for the esc button and Dock badges.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if hasAccessibility {
                        Label("Allowed", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    } else {
                        Button("Allow…") {
                            let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
                            hasAccessibility = AXIsProcessTrustedWithOptions(options)
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .onReceive(NotificationCenter.default.publisher(
            for: NSApplication.didBecomeActiveNotification)) { _ in hasAccessibility = AXIsProcessTrusted() }
    }

    // MARK: Themes

    private var look: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("Themes colour both islands. Match my Mac follows light and dark mode and your accent colour.")
                    .foregroundStyle(.secondary)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 16), count: 3), spacing: 18) {
                    ForEach([Theme.system] + Theme.premade) { theme in
                        ThemeCard(theme: theme, isOn: prefs.theme == theme.id) {
                            withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { prefs.theme = theme.id }
                        }
                    }
                }
                TouchBarPreview(place: .main)
            }
            .padding(20)
        }
    }

    // MARK: Touch Bar

    private var layout: some View {
        VStack(alignment: .leading, spacing: 10) {
            preview(.main)
            preview(.more)
            Text("Drag to reorder. Main is the first page, and More is the page behind the … button.")
                .foregroundStyle(.secondary)
            List {
                HStack {
                    Image(systemName: "escape").frame(width: 24)
                    Text("esc")
                    Spacer()
                    Text("Always first").foregroundStyle(.secondary)
                }
                ForEach($prefs.slots) { $slot in
                    HStack {
                        Image(systemName: slot.widget.symbol).frame(width: 24)
                        Text(slot.widget.name)
                        Spacer()
                        Picker(slot.widget.name, selection: $slot.place) {
                            ForEach(Place.allCases, id: \.self) { Text($0.name).tag($0) }
                        }
                        .pickerStyle(.segmented).labelsHidden().frame(width: 170)
                    }
                }
                .onMove { prefs.slots.move(fromOffsets: $0, toOffset: $1) }
            }
            .listStyle(.bordered(alternatesRowBackgrounds: true))
            HStack {
                Toggle("Use the full width and hide the Control Strip while open", isOn: $prefs.fullWidth)
                Spacer()
                Button("Reset layout") { prefs.resetLayout() }
            }
        }
        .padding()
    }

    private func preview(_ place: Place) -> some View {
        let hidden = place == .main ? TouchBarPreview.split(prefs).hidden : []
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(place == .main ? "Main page" : "More page, swipe to scroll").font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if !hidden.isEmpty {
                    Label("No room for " + hidden.map(\.name).joined(separator: ", "), systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 11)).foregroundStyle(.orange).lineLimit(1)
                }
            }
            TouchBarPreview(place: place)
        }
    }

    // MARK: Banner

    private var banner: some View {
        Form {
            Section {
                Banner().frame(height: 60).listRowInsets(EdgeInsets())
            } footer: {
                Text("Tap the banner anywhere for the next style. On the Touch Bar, open it with the paintbrush.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                TextField("Text", text: $prefs.bannerText, prompt: Text(Prefs.systemName))
                Picker("Style", selection: $prefs.bannerStyle) {
                    ForEach(BannerStyle.allCases) { Text($0.name).tag($0.rawValue) }
                }
                Picker("Paint", selection: $prefs.bannerPaint) {
                    ForEach(BannerPaint.allCases) { Text($0.name).tag($0.rawValue) }
                }
                .pickerStyle(.segmented)
                Slider(value: $prefs.bannerSpeed, in: 15...160) { Text("Speed") }
                Toggle("L33t speak", isOn: $prefs.bannerLeet)
            }
        }
        .formStyle(.grouped)
    }

    // MARK: Now playing

    private var music: some View {
        Form {
            Section {
                Toggle("Show album art", isOn: $prefs.showArt)
                Toggle("Show moving bars while music plays", isOn: $prefs.showBars)
                Toggle("Use the album's colour", isOn: $prefs.tintFromArt)
            }
            Section("Touch Bar") {
                Slider(value: $prefs.mediaWidth, in: 100...320, step: 10) {
                    Text("Width: \(Int(prefs.mediaWidth))")
                }
                Text("Tap to play or pause, swipe to change track, or hold and slide to seek.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    // MARK: Dock

    private var dock: some View {
        Form {
            Section {
                Toggle("Show Finder", isOn: $prefs.dockFinder)
                Toggle("Show Trash", isOn: $prefs.dockTrash)
                Toggle("Only show running apps", isOn: $prefs.dockOnlyRunning)
                Toggle("Show unread badges", isOn: $prefs.dockBadges)
                if prefs.dockBadges && !hasAccessibility {
                    Text("Badges need the Accessibility permission, under General.")
                        .font(.caption).foregroundStyle(.orange)
                }
            } footer: {
                Text("Tap an app to open it. Tap the app you're using to see all its windows.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    // MARK: Status and weather

    private var status: some View {
        Form {
            Section("Status widget") {
                Toggle("Date", isOn: $prefs.statusDate)
                Toggle("Clock", isOn: $prefs.statusClock)
                Toggle("Wi-Fi signal", isOn: $prefs.statusWifi)
                Toggle("Battery", isOn: $prefs.statusBattery)
            }
            Section("Weather widget") { CityPicker(prefs: prefs) }
        }
        .formStyle(.grouped)
    }

    // MARK: Screen island

    private var screen: some View {
        VStack(spacing: 0) {
            ScreenIslandPreview().padding(.horizontal, 20).padding(.top, 14)
            screenOptions
        }
    }

    private var screenOptions: some View {
        Form {
            Section {
                Toggle("Show an island at the top of the screen", isOn: $prefs.screenIsland)
            }
            Section {
                Toggle("Open it when the pointer touches it", isOn: $prefs.screenHover)
                Toggle("Keep a thin strip there when nothing is happening", isOn: $prefs.screenIdle)
                Toggle("Show the title briefly when the track changes", isOn: $prefs.screenTrackPeek)
                Toggle("File shelf: drag files to the island to park them", isOn: $prefs.shelf)
                Toggle("Glow behind the album art", isOn: $prefs.screenGlow)
                Toggle("Show it over full-screen apps", isOn: $prefs.screenFullScreen)
            }
            .disabled(!prefs.screenIsland)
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
        Text("The search and the city's position go to open-meteo.com. Nothing is sent until you choose a city here. Then set Weather to Main or More under Touch Bar.")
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
