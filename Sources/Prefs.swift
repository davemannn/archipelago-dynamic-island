// Everything the Settings window can change. Saved in the app's own preferences.
import AppKit

/// Something that can sit on the Touch Bar.
enum Widget: Hashable, Identifiable {
    case media, previous, next, timer, memory, clips, apps, dock
    case banner, shelf, battery, awake, calendar, controls, status, weather, output, visualizer
    case todo, grab, agents, maths
    case custom(String)          // one of the user's own, by its id

    static let builtIn: [Widget] = [
        .media, .previous, .next, .timer, .memory, .clips, .apps, .dock,
        .banner, .shelf, .battery, .awake, .calendar, .controls, .status, .weather, .output, .visualizer,
        .todo, .grab, .agents, .maths,
    ]

    /// The name used in the saved layout.
    var rawValue: String {
        if case .custom(let id) = self { return "custom-" + id }
        return String(describing: self)
    }

    init?(rawValue: String) {
        if rawValue.hasPrefix("custom-") { self = .custom(String(rawValue.dropFirst(7))); return }
        guard let match = Self.builtIn.first(where: { $0.rawValue == rawValue }) else { return nil }
        self = match
    }

    var id: String { rawValue }

    /// The user's own button behind this, if it is one.
    @MainActor var custom: CustomButton? {
        guard case .custom(let id) = self else { return nil }
        return Prefs.shared.buttons.first { $0.id == id }
    }

    @MainActor var name: String {
        switch self {
        case .media: return "Now playing"
        case .previous: return "Previous track"
        case .next: return "Next track"
        case .timer: return "Focus timer"
        case .memory: return "System stats"
        case .clips: return "Clipboard history"
        case .apps: return "Dock button"
        case .dock: return "Dock icons on the bar"
        case .banner: return "Name banner"
        case .shelf: return "File shelf"
        case .battery: return "Battery"
        case .awake: return "Keep awake"
        case .calendar: return "Next event"
        case .controls: return "Brightness and volume"
        case .status: return "Status (clock, Wi-Fi, battery)"
        case .weather: return "Weather"
        case .output: return "Sound output"
        case .visualizer: return "Visualizer"
        case .todo: return "To-do list"
        case .grab: return "Copy text from the screen"
        case .agents: return "Claude Code"
        case .maths: return "Quick maths"
        case .custom: return custom?.name ?? "Button"
        }
    }

    @MainActor var shortName: String {
        switch self {
        case .apps: return "Dock button"
        case .dock: return "Dock icons"
        case .controls: return "Bright. + volume"
        case .clips: return "Clipboard"
        case .status: return "Status"
        case .grab: return "Copy text"
        default: return name
        }
    }

    @MainActor var symbol: String {
        switch self {
        case .media: return "music.note"
        case .previous: return "backward.fill"
        case .next: return "forward.fill"
        case .timer: return "timer"
        case .memory: return "cpu"
        case .clips: return "doc.on.clipboard"
        case .apps: return "square.grid.2x2"
        case .dock: return "dock.rectangle"
        case .banner: return "paintbrush.pointed.fill"
        case .shelf: return "tray"
        case .battery: return "battery.100"
        case .awake: return "cup.and.saucer"
        case .calendar: return "calendar"
        case .controls: return "slider.horizontal.3"
        case .status: return "clock"
        case .weather: return "cloud.sun"
        case .output: return "hifispeaker.fill"
        case .visualizer: return "waveform.path"
        case .todo: return "checklist"
        case .grab: return "text.viewfinder"
        case .agents: return "terminal"
        case .maths: return "function"
        case .custom: return custom?.shownSymbol ?? "questionmark"
        }
    }

    var defaultPlace: Place {
        switch self {
        case .media, .next, .timer, .memory, .clips, .apps, .output: return .main
        case .banner, .shelf, .battery, .awake, .calendar, .controls, .status, .todo, .grab, .agents, .custom: return .more
        case .previous, .dock, .weather, .visualizer, .maths: return .off
        }
    }

    /// Its own colour, for those who like them.
    var color: NSColor {
        switch self {
        case .media, .previous, .next: return .systemPink
        case .timer: return .systemOrange
        case .memory, .battery: return .systemGreen
        case .clips: return .systemBlue
        case .apps, .dock: return .systemIndigo
        case .banner: return .systemPurple
        case .shelf, .status: return .systemTeal
        case .awake: return .systemBrown
        case .calendar: return .systemRed
        case .controls: return .systemYellow
        case .weather: return .systemCyan
        case .output: return .systemMint
        case .visualizer: return .systemPurple
        case .todo: return .systemYellow
        case .grab: return .systemBlue
        case .agents: return .systemOrange
        case .maths: return .systemMint
        case .custom(let id):
            // Each of the user's own buttons keeps the same colour.
            let colors: [NSColor] = [.systemBlue, .systemPurple, .systemOrange, .systemTeal, .systemPink, .systemGreen]
            return colors[id.utf8.reduce(0) { ($0 &* 31 &+ Int($1)) & 0xFFFF } % colors.count]
        }
    }

    /// What it does, for the options and the guide.
    var help: String {
        switch self {
        case .media: return "Tap to play or pause. Swipe to change track. Hold and slide to seek."
        case .previous: return "Tap for the previous track. Hold to jump back a few seconds."
        case .next: return "Tap for the next track. Hold to jump ahead a few seconds."
        case .timer: return "Tap to start or stop. Hold to choose another time, or to add minutes while it runs."
        case .memory: return "Tap for all the details. Hold to choose what it shows. The colour turns orange, then red, when the Mac is busy, hot or low on memory."
        case .clips: return "Tap to see what you copied lately. Hold and slide to copy one again. Kept in memory only, and passwords are skipped."
        case .apps: return "Tap for the whole Dock. Hold and slide to switch between running apps."
        case .dock: return "The Dock's icons straight on the main page. Swipe to scroll."
        case .banner: return "Tap to fill the Touch Bar with your name, and tap it again to go back. Hold to choose a style, there too. On the open banner, hold with two fingers for the colours."
        case .shelf: return "Tap for the files on the shelf. Hold to send them all with AirDrop."
        case .battery: return "Tap for the battery settings. Hold to turn the display off."
        case .awake: return "Tap to keep the Mac from sleeping. Hold to choose for how long."
        case .calendar: return "Shows what's next in the coming 24 hours. Hold for the ones after it."
        case .controls: return "Tap for a slider, or slide on the button straight away."
        case .status: return "Date, clock, Wi-Fi and battery. Hold for their settings."
        case .weather: return "Tap to open Weather. Hold to change the unit or the city."
        case .output: return "Tap to send sound to the next device. Hold and slide to pick one."
        case .visualizer: return "Your song across the whole width. Tap it to go back, hold it to choose another one, or hold with two fingers for the colours."
        case .todo: return "How many things are left to do. Tap to open the list on the screen island. Hold to tick one off."
        case .grab: return "Drag over anything on the screen, such as a picture or a video, and the text in it is copied. Control-Option-T does the same. Your Mac reads it by itself, nothing is sent."
        case .agents: return "What Claude Code is doing: working, waiting for you, or ready. Tap to go to the window that needs you. Hold for all of them."
        case .maths: return "Opens a line on the screen island for sums, percentages, units and currencies."
        case .custom: return "Your own button. Hold it for more."
        }
    }

    /// The widest this normally gets on the Touch Bar, in points.
    @MainActor var width: CGFloat {
        switch self {
        case .media: return CGFloat(Prefs.shared.mediaWidth)
        case .previous, .next, .clips, .apps, .banner, .output, .visualizer, .grab, .maths: return 44
        case .shelf, .todo: return 60
        case .agents: return 118
        case .timer: return 98
        case .memory: return SystemStats.buttonWidth
        case .dock: return 300
        case .battery: return 96
        case .weather: return 90
        case .awake: return 130
        case .calendar: return 200
        case .controls: return 96
        case .status: return 190
        case .custom: return custom?.width ?? 44
        }
    }
}

enum Place: String, CaseIterable {
    case main, more, off
    var name: String { self == .main ? "Main page" : self == .more ? "More page" : "Hidden" }
}

struct WidgetSlot: Identifiable, Equatable {
    let widget: Widget
    var place: Place
    var id: String { widget.rawValue }
}

private func load<T>(_ key: String, _ fallback: T) -> T {
    UserDefaults.standard.object(forKey: key) as? T ?? fallback
}

private func loadButtons() -> [CustomButton] {
    (try? JSONDecoder().decode([CustomButton].self, from: load("buttons", Data()))) ?? []
}

private func loadSlots() -> [WidgetSlot] {
    let known = Set(Widget.builtIn + loadButtons().map { .custom($0.id) })
    let saved: [WidgetSlot] = load("slots", [String]()).compactMap {
        let parts = $0.split(separator: ":").map(String.init)
        guard parts.count == 2, let widget = Widget(rawValue: parts[0]), known.contains(widget),
              let place = Place(rawValue: parts[1]) else { return nil }
        return WidgetSlot(widget: widget, place: place)
    }
    // Widgets added in a later version go first on their default page, so they get noticed. On the main
    // page they go last, so nothing the user arranged moves.
    var slots = saved
    for widget in (Widget.builtIn + loadButtons().map { .custom($0.id) }).reversed() where !saved.contains(where: { $0.widget == widget }) {
        let place = widget.defaultPlace, isLast = place == .main && !saved.isEmpty
        slots.insert(WidgetSlot(widget: widget, place: place),
                     at: isLast ? slots.count : slots.firstIndex { $0.place == place } ?? slots.count)
    }
    return slots
}

/// Whoever used a style that is gone gets the first new one, in its own colours.
private func renewBanner(_ key: String, _ fallback: String) -> String {
    let store = UserDefaults.standard
    if let style = store.string(forKey: "bannerStyle"), BannerStyle(rawValue: style) == nil {
        store.set(BannerStyle.chrome.rawValue, forKey: "bannerStyle")
        store.set(BannerPaint.original.rawValue, forKey: "bannerPaint")
    }
    return load(key, fallback)
}

@MainActor
final class Prefs: ObservableObject {
    static let shared = Prefs()
    nonisolated static let changed = Notification.Name("io.github.davemannn.archipelago.prefs")

    // Touch Bar
    @Published var slots = loadSlots() {
        didSet { save("slots", slots.map { "\($0.widget.rawValue):\($0.place.rawValue)" }) }
    }
    @Published var buttons = loadButtons() {
        didSet { if let data = try? JSONEncoder().encode(buttons) { save("buttons", data) } }
    }
    @Published var fullWidth = load("fullWidth", false) { didSet { save("fullWidth", fullWidth) } }
    @Published var openAtStart = load("openAtStart", false) { didSet { save("openAtStart", openAtStart) } }

    // Live lines, in the empty end of the main page
    @Published var lines = load("lines", true) { didSet { save("lines", lines) } }
    @Published var linesTyping = load("linesTyping", true) { didSet { save("linesTyping", linesTyping) } }
    @Published var linesMusic = load("linesMusic", true) { didSet { save("linesMusic", linesMusic) } }
    @Published var linesBeat = load("linesBeat", true) { didSet { save("linesBeat", linesBeat) } }
    /// No screen saver while the visualizer is open and something plays.
    @Published var linesAwake = load("linesAwake", true) { didSet { save("linesAwake", linesAwake) } }
    @Published var linesStyle = LineStyle(rawValue: load("linesStyle", "siri")) ?? .siri { didSet { save("linesStyle", linesStyle.rawValue) } }
    @Published var linesPaint = LinePaint(rawValue: load("linesPaint", "intelligence")) ?? .intelligence { didSet { save("linesPaint", linesPaint.rawValue) } }

    // Now playing
    @Published var mediaWidth = load("mediaWidth", 150.0) { didSet { save("mediaWidth", mediaWidth) } }
    @Published var showArt = load("showArt", true) { didSet { save("showArt", showArt) } }
    @Published var showBars = load("showBars", true) { didSet { save("showBars", showBars) } }
    @Published var tintFromArt = load("tintFromArt", true) { didSet { save("tintFromArt", tintFromArt) } }

    // Look
    /// The colour of Touch Bar buttons: grey, coloured icons, or coloured buttons.
    enum Colors: String, CaseIterable { case off, icons, buttons }
    @Published var colors = Colors(rawValue: load("colors", "off")) ?? .off { didSet { save("colors", colors.rawValue) } }
    @Published var theme = load("theme", "system") { didSet { save("theme", theme); Themes.shared.reload() } }

    // Screen saver. Zero minutes means never.
    // macOS turns the Touch Bar off after about 75 seconds, so a longer wait would never show.
    @Published var saverMinutes = min(1, load("saverMinutes", 0.5)) { didSet { save("saverMinutes", saverMinutes) } }

    // Tools
    @Published var systemShows = SystemStats.Shows(rawValue: load("systemShows", "both")) ?? .both {
        didSet { save("systemShows", systemShows.rawValue) }
    }
    @Published var focusMinutes = load("focusMinutes", 25) { didSet { save("focusMinutes", focusMinutes) } }
    @Published var maxClips = load("maxClips", 6) { didSet { save("maxClips", maxClips) } }
    @Published var showSwap = load("showSwap", true) { didSet { save("showSwap", showSwap) } }

    // Dock
    @Published var dockFinder = load("dockFinder", true) { didSet { save("dockFinder", dockFinder) } }
    @Published var dockTrash = load("dockTrash", true) { didSet { save("dockTrash", dockTrash) } }
    @Published var dockOnlyRunning = load("dockOnlyRunning", false) { didSet { save("dockOnlyRunning", dockOnlyRunning) } }
    @Published var dockBadges = load("dockBadges", true) { didSet { save("dockBadges", dockBadges) } }

    // Status
    @Published var statusDate = load("statusDate", true) { didSet { save("statusDate", statusDate) } }
    @Published var statusClock = load("statusClock", true) { didSet { save("statusClock", statusClock) } }
    @Published var statusWifi = load("statusWifi", true) { didSet { save("statusWifi", statusWifi) } }
    @Published var statusBattery = load("statusBattery", false) { didSet { save("statusBattery", statusBattery) } }

    // Weather. Nothing is sent anywhere until a city is chosen.
    @Published var city = load("city", "") { didSet { save("city", city) } }
    @Published var latitude = load("latitude", 0.0) { didSet { save("latitude", latitude) } }
    @Published var longitude = load("longitude", 0.0) { didSet { save("longitude", longitude) } }
    @Published var fahrenheit = load("fahrenheit", Locale.current.measurementSystem == .us) {
        didSet { save("fahrenheit", fahrenheit) }
    }

    // Banner. An empty text means the name of the Mac's user.
    @Published var bannerText = load("bannerText", "") { didSet { save("bannerText", bannerText) } }
    @Published var bannerStyle = renewBanner("bannerStyle", BannerStyle.chrome.rawValue) { didSet { save("bannerStyle", bannerStyle) } }
    @Published var bannerPaint = renewBanner("bannerPaint", BannerPaint.original.rawValue) { didSet { save("bannerPaint", bannerPaint) } }
    @Published var bannerSpeed = load("bannerSpeed", 45.0) { didSet { save("bannerSpeed", bannerSpeed) } }
    @Published var bannerLeet = load("bannerLeet", false) { didSet { save("bannerLeet", bannerLeet) } }

    static let systemName = NSFullUserName().isEmpty ? NSUserName() : NSFullUserName()

    var bannerShown: String {
        let typed = bannerText.trimmingCharacters(in: .whitespacesAndNewlines)
        let text = typed.isEmpty ? Self.systemName : typed
        return bannerLeet ? BannerArt.leet(text) : text
    }

    // Screen island
    @Published var screenIsland = load("screenIsland", true) { didSet { save("screenIsland", screenIsland) } }
    @Published var screenIdle = load("screenIdle", true) { didSet { save("screenIdle", screenIdle) } }
    /// While nothing plays. Those who had chosen the name banner in an earlier version keep it.
    @Published var islandIdle = IslandIdle(rawValue: load("islandIdle", load("screenBanner", false) ? "banner" : "clips")) ?? .clips {
        didSet { save("islandIdle", islandIdle.rawValue) }
    }
    @Published var islandTools = load("islandTools", Widget.islandDefault.map(\.rawValue)).compactMap(Widget.init(rawValue:)) {
        didSet { save("islandTools", islandTools.map(\.rawValue)) }
    }
    @Published var islandColors = load("islandColors", false) { didSet { save("islandColors", islandColors) } }
    @Published var screenHover = load("screenHover", true) { didSet { save("screenHover", screenHover) } }
    /// The song scrolls by in the closed island.
    @Published var screenSong = load("screenSong", true) { didSet { save("screenSong", screenSong) } }
    @Published var screenGlow = load("screenGlow", true) { didSet { save("screenGlow", screenGlow) } }
    @Published var screenTrackPeek = load("screenTrackPeek", true) { didSet { save("screenTrackPeek", screenTrackPeek) } }
    @Published var shelf = load("shelf", true) { didSet { save("shelf", shelf) } }
    @Published var screenFullScreen = load("screenFullScreen", false) { didSet { save("screenFullScreen", screenFullScreen) } }

    /// On both sides of the closed island while nothing plays.
    @Published var closedLeft = ClosedSlot(rawValue: load("closedLeft", "eyes")) ?? .eyes { didSet { save("closedLeft", closedLeft.rawValue) } }
    @Published var closedRight = ClosedSlot(rawValue: load("closedRight", "clock")) ?? .clock { didSet { save("closedRight", closedRight.rawValue) } }
    @Published var eyes = EyeKind(rawValue: load("eyes", "round")) ?? .round { didSet { save("eyes", eyes.rawValue) } }
    @Published var islandGlow = IslandGlowKind(rawValue: load("islandGlow", "music")) ?? .music { didSet { save("islandGlow", islandGlow.rawValue) } }
    /// Messages wait while something fills the screen.
    @Published var quiet = load("quiet", true) { didSet { save("quiet", quiet) } }

    // Extras
    /// Off until the user turns it on, because the title and the artist go to lrclib.net.
    @Published var lyrics = load("lyrics", false) { didSet { save("lyrics", lyrics); Lyrics.shared.update() } }
    @Published var lyricStyle = LyricStyle(rawValue: load("lyricStyle", "lines")) ?? .lines { didSet { save("lyricStyle", lyricStyle.rawValue) } }
    @Published var agents = load("agents", true) { didSet { save("agents", agents); Agents.shared.update() } }
    @Published var agentNotices = load("agentNotices", true) { didSet { save("agentNotices", agentNotices) } }
    @Published var meetings = load("meetings", true) { didSet { save("meetings", meetings) } }
    @Published var grabKey = load("grabKey", true) { didSet { save("grabKey", grabKey); Grab.setShortcut(grabKey) } }
    /// Zero means no reminders.
    @Published var waterMinutes = load("waterMinutes", 0.0) { didSet { save("waterMinutes", waterMinutes); Todos.shared.waitForWater() } }
    @Published var scriptLinks = load("scriptLinks", false) { didSet { save("scriptLinks", scriptLinks) } }

    func widgets(in place: Place) -> [Widget] {
        slots.filter { $0.place == place }.map(\.widget)
    }

    /// Ready-made layouts. Anything not on the main page goes to its usual place behind it.
    static let layouts: [(name: String, symbol: String, main: [Widget])] = [
        ("Everyday", "house", [.media, .next, .timer, .memory, .clips, .apps]),
        ("Music", "music.note", [.previous, .media, .next, .controls, .output, .timer]),
        ("Work", "briefcase", [.calendar, .timer, .clips, .shelf, .awake, .apps]),
        ("Monitor", "cpu", [.memory, .battery, .status, .apps]),
    ]

    /// The user's own buttons stay within reach on the More page.
    func slots(main: [Widget]) -> [WidgetSlot] {
        main.map { WidgetSlot(widget: $0, place: .main) }
            + Widget.builtIn.filter { !main.contains($0) }.map {
                WidgetSlot(widget: $0, place: $0.defaultPlace == .off ? .off : .more)
            }
            + slots.filter { !Widget.builtIn.contains($0.widget) }.map {
                WidgetSlot(widget: $0.widget, place: $0.place == .off ? .off : .more)
            }
    }


    /// Room on the main page, in points.
    var available: CGFloat { fullWidth ? 1000 : 700 }

    private func save(_ key: String, _ value: Any) {
        UserDefaults.standard.set(value, forKey: key)
        // Several changes in a row, such as dragging a slider, count as one.
        NSObject.cancelPreviousPerformRequests(withTarget: Announcer.shared)
        Announcer.shared.perform(#selector(Announcer.announce), with: nil, afterDelay: 0.15)
    }

    private final class Announcer: NSObject {
        static let shared = Announcer()
        @objc func announce() { NotificationCenter.default.post(name: Prefs.changed, object: nil) }
    }
}
