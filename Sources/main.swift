// Archipelago: a dynamic island for the Mac, on the screen and on the Touch Bar.
// It relies on private Apple APIs to show outside the active app, so it can't be in the App Store
// and a macOS update may break it.
import AppKit
import ApplicationServices
import Combine
import EventKit
import IOKit.ps
import IOKit.pwr_mgt

// MARK: - Settings you can change

// Everything else is in the Settings window. To rename the app, change NAME in build.sh.
let appName = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "Archipelago"
let gitHubPage = URL(string: "https://github.com/davemannn/archipelago-dynamic-island")!
let refreshSeconds: TimeInterval = 2
let lowBatteryPercent = 20

// MARK: - Private Touch Bar API (every call is looked up at runtime and skipped if missing)

@MainActor
enum SystemTouchBar {
    static let trayID = NSTouchBarItem.Identifier("io.github.davemannn.archipelago.tray")

    private static let dfr = dlopen(
        "/System/Library/PrivateFrameworks/DFRFoundation.framework/DFRFoundation", RTLD_LAZY)

    /// False on every Mac without a Touch Bar. The calls below exist there too, but do nothing.
    static let isAvailable: Bool = {
        guard let symbol = dlsym(dfr, "DFRGetScreenSize") else { return false }
        typealias GetSize = @convention(c) () -> CGSize
        return unsafeBitCast(symbol, to: GetSize.self)().width > 0
    }()

    private static func implementation(_ cls: AnyClass, _ name: String) -> (Selector, IMP)? {
        let selector = NSSelectorFromString(name)
        guard let method = class_getClassMethod(cls, selector) else {
            NSLog("Archipelago: this macOS has no %@", name)
            return nil
        }
        return (selector, method_getImplementation(method))
    }

    static func addToControlStrip(_ item: NSTouchBarItem) -> Bool {
        guard let (selector, imp) = implementation(NSTouchBarItem.self, "addSystemTrayItem:")
        else { return false }
        typealias Add = @convention(c) (AnyClass, Selector, NSTouchBarItem) -> Void
        unsafeBitCast(imp, to: Add.self)(NSTouchBarItem.self, selector, item)
        return showInControlStrip()
    }

    /// Also needed after the island closes, because macOS can leave the button hidden.
    @discardableResult
    static func showInControlStrip() -> Bool {
        guard let symbol = dlsym(dfr, "DFRElementSetControlStripPresenceForIdentifier")
        else { return false }
        typealias SetPresence = @convention(c) (NSString, Bool) -> Void
        unsafeBitCast(symbol, to: SetPresence.self)(trayID.rawValue as NSString, true)
        return true
    }

    /// Full width hides the Control Strip until the island closes.
    static func present(_ bar: NSTouchBar, fullWidth: Bool = false) {
        if let symbol = dlsym(dfr, "DFRSystemModalShowsCloseBoxWhenFrontMost") {
            typealias ShowCloseBox = @convention(c) (Bool) -> Void
            unsafeBitCast(symbol, to: ShowCloseBox.self)(true)
        }
        if fullWidth, let (selector, imp) = implementation(
            NSTouchBar.self, "presentSystemModalTouchBar:placement:systemTrayItemIdentifier:") {
            typealias Place = @convention(c) (AnyClass, Selector, NSTouchBar, Int64, NSString) -> Void
            unsafeBitCast(imp, to: Place.self)(
                NSTouchBar.self, selector, bar, 1, trayID.rawValue as NSString)
            return
        }
        guard let (selector, imp) = implementation(
            NSTouchBar.self, "presentSystemModalTouchBar:systemTrayItemIdentifier:") else { return }
        typealias Present = @convention(c) (AnyClass, Selector, NSTouchBar, NSString) -> Void
        unsafeBitCast(imp, to: Present.self)(
            NSTouchBar.self, selector, bar, trayID.rawValue as NSString)
    }

    static func dismiss(_ bar: NSTouchBar) {
        guard let (selector, imp) = implementation(
            NSTouchBar.self, "dismissSystemModalTouchBar:") else { return }
        typealias Dismiss = @convention(c) (AnyClass, Selector, NSTouchBar) -> Void
        unsafeBitCast(imp, to: Dismiss.self)(NSTouchBar.self, selector, bar)
    }
}

// MARK: - Memory

struct MemoryStatus {
    var usedGB = 0.0
    var swapGB = 0.0
    var pressure: Int32 = 1   // 1 normal, 2 warning, 4 critical

    var color: NSColor {
        switch pressure {
        case 4: return .systemRed
        case 2: return .systemOrange
        default: return .systemGreen
        }
    }

    static func read() -> MemoryStatus {
        var status = MemoryStatus()

        var stats = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(
            MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let host = mach_host_self()
        let result = withUnsafeMutablePointer(to: &stats) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        mach_port_deallocate(mach_task_self_, host)
        if result == KERN_SUCCESS {
            let app = max(0, Double(stats.internal_page_count) - Double(stats.purgeable_count))
            let pages = app + Double(stats.wire_count) + Double(stats.compressor_page_count)
            status.usedGB = pages * Double(getpagesize()) / 1_073_741_824
        }

        var swap = xsw_usage()
        var swapSize = MemoryLayout<xsw_usage>.size
        if sysctlbyname("vm.swapusage", &swap, &swapSize, nil, 0) == 0 {
            status.swapGB = Double(swap.xsu_used) / 1_073_741_824
        }

        var level: Int32 = 1
        var levelSize = MemoryLayout<Int32>.size
        if sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &levelSize, nil, 0) == 0 {
            status.pressure = level
        }
        return status
    }
}

// MARK: - Battery

struct BatteryStatus: Equatable {
    var percent = 100
    var isPluggedIn = true

    static func read() -> BatteryStatus? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef]
        else { return nil }
        for source in sources {
            guard let details = IOPSGetPowerSourceDescription(info, source)?
                    .takeUnretainedValue() as? [String: Any],
                  details[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let current = details[kIOPSCurrentCapacityKey] as? Int,
                  let max = details[kIOPSMaxCapacityKey] as? Int, max > 0
            else { continue }
            return BatteryStatus(
                percent: current * 100 / max,
                isPluggedIn: details[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue)
        }
        return nil
    }
}

// MARK: - Icons

/// An SF Symbol with the text to show instead if macOS doesn't have it.
struct Icon {
    let image: NSImage?
    let fallback: String
    let label: String
    private let symbol: String?

    init(_ symbol: String, fallback: String, label: String, size: CGFloat = 15,
         strength: Double? = nil) {
        let plain = strength.map {
            NSImage(systemSymbolName: symbol, variableValue: $0, accessibilityDescription: label)
        } ?? NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        image = plain?.withSymbolConfiguration(.init(pointSize: size, weight: .regular))
        image?.isTemplate = true
        self.fallback = fallback
        self.label = label
        self.symbol = symbol
    }

    /// The three islands of the app icon, in one colour.
    init(logo label: String) {
        let picture = NSImage(size: NSSize(width: 18, height: 16), flipped: false) { _ in
            NSColor.black.setFill()
            for pill in [NSRect(x: 7, y: 11.5, width: 9, height: 3.6), NSRect(x: 1, y: 5.9, width: 12, height: 4.4),
                         NSRect(x: 9, y: 1.1, width: 7.5, height: 3.4)] {
                NSBezierPath(roundedRect: pill, xRadius: pill.height / 2, yRadius: pill.height / 2).fill()
            }
            return true
        }
        picture.isTemplate = true
        picture.accessibilityDescription = label
        image = picture
        fallback = "◉"
        self.label = label
        symbol = nil
    }

    // Coloured copies, made once each.
    @MainActor private static var painted: [String: NSImage] = [:]
    @MainActor private func painted(_ color: NSColor) -> NSImage? {
        guard let image, let symbol else { return image }
        let key = "\(symbol)|\(image.size.width)|\(color.hashValue)"
        if let ready = Self.painted[key] { return ready }
        let copy = image.withSymbolConfiguration(.init(paletteColors: [color]))
        copy?.isTemplate = false
        copy?.accessibilityDescription = label
        Self.painted[key] = copy
        return copy
    }

    @MainActor
    func show(on button: NSButton, text: String = "") {
        let image = (button as? BarButton)?.iconColor.flatMap(painted) ?? image
        let title = image != nil ? text
            : [fallback, text].filter { !$0.isEmpty }.joined(separator: " ")
        if button.image !== image { button.image = image }
        button.imagePosition = image == nil ? .noImage : text.isEmpty ? .imageOnly : .imageLeading
        button.imageHugsTitle = true
        if button.title != title { button.title = title }
        button.setAccessibilityLabel(text.isEmpty ? label : "\(label), \(text)")
    }
}

/// Each icon is loaded once, the first time it is needed.
enum Icons {
    static let idle = Icon(logo: "Open \(appName)")
    static let playingTray = Icon("music.note", fallback: "♪", label: "\(appName), music playing")
    static let focusTray = Icon("timer", fallback: "", label: "\(appName), focus timer", size: 11)
    static let pluggedIn = Icon("bolt.fill", fallback: "⚡︎", label: "Charger connected", size: 11)
    static let unplugged = Icon("battery.50", fallback: "", label: "On battery", size: 11)

    static let noMusic = Icon("music.note", fallback: "♪", label: "Music")
    static let play = Icon("play.fill", fallback: "▶", label: "Play")
    static let pause = Icon("pause.fill", fallback: "❚❚", label: "Pause")
    static let previous = Icon("backward.fill", fallback: "⏮", label: "Previous track")
    static let next = Icon("forward.fill", fallback: "⏭", label: "Next track")
    static let focus = Icon("timer", fallback: "Focus", label: "Start focus timer")
    static let stop = Icon("stop.fill", fallback: "■", label: "Stop focus timer")
    static let system = Icon("cpu", fallback: "", label: "System")
    static let settings = Icon("gearshape", fallback: "", label: "Settings")
    static let clips = Icon("doc.on.clipboard", fallback: "Clips", label: "Clipboard history")
    static let more = Icon("ellipsis", fallback: "⋯", label: "More")
    static let back = Icon("chevron.left", fallback: "‹ Back", label: "Back")

    static let charging = Icon("battery.100.bolt", fallback: "⚡︎", label: "Battery, plugged in")
    static let batteryLevels = [0, 25, 50, 75, 100].map {
        Icon("battery.\($0)", fallback: "Battery", label: "Battery")
    }
    static let awakeOff = Icon("cup.and.saucer", fallback: "", label: "Keep the Mac awake")
    static let awakeOn = Icon("cup.and.saucer.fill", fallback: "", label: "Stop keeping the Mac awake")
    static let calendar = Icon("calendar", fallback: "", label: "Next event")

    static let banner = Icon("paintbrush.pointed.fill", fallback: "Banner", label: "Name banner")
    static let visualizer = Icon("waveform.path", fallback: "∿", label: "Visualizer")
    static let todo = Icon("checklist", fallback: "To-do", label: "To-do list")
    static let grab = Icon("text.viewfinder", fallback: "Text", label: "Copy text from the screen")
    static let agents = Icon("terminal", fallback: "Claude", label: "Claude Code")
    static let maths = Icon("function", fallback: "Maths", label: "Quick maths")
    static let join = Icon("video.fill", fallback: "", label: "Join the meeting")
    static let shelf = Icon("tray", fallback: "Shelf", label: "File shelf")
    static let shelfFull = Icon("tray.full", fallback: "Shelf", label: "File shelf")
    static let airDrop = Icon("dot.radiowaves.left.and.right", fallback: "", label: "Send with AirDrop")
    static let apps = Icon("square.grid.2x2", fallback: "Dock", label: "Dock")
    static let brightness = Icon("sun.max", fallback: "☼", label: "Brightness")
    static let volume = Icon("speaker.wave.2.fill", fallback: "Vol", label: "Volume")
    static let muted = Icon("speaker.slash.fill", fallback: "Unmute", label: "Unmute")
    static let unmuted = Icon("speaker.wave.2.fill", fallback: "Mute", label: "Mute")
    static let wifi = ["wifi.slash", "wifi", "wifi", "wifi"].enumerated().map { level, name in
        Icon(name, fallback: "", label: "Wi-Fi", strength: level == 0 ? nil : Double(level) / 3)
    }

    @MainActor
    static func battery(_ status: BatteryStatus) -> Icon {
        status.isPluggedIn ? charging : batteryLevels[min(4, max(0, (status.percent + 12) / 25))]
    }

    // Symbols people chose for their own buttons.
    @MainActor private static var chosen: [String: Icon] = [:]
    @MainActor
    static func custom(_ symbol: String) -> Icon {
        if let icon = chosen[symbol] { return icon }
        let icon = Icon(symbol, fallback: "★", label: "Button")
        chosen[symbol] = icon
        return icon
    }

    @MainActor private static var outputs: [String: Icon] = [:]
    @MainActor
    static func output(_ symbol: String) -> Icon {
        if let icon = outputs[symbol] { return icon }
        let icon = Icon(symbol, fallback: "Out", label: "Sound output")
        outputs[symbol] = icon
        return icon
    }

    // Weather symbols vary, so each is loaded the first time it's needed.
    @MainActor private static var weather: [String: Icon] = [:]
    @MainActor
    static func weather(_ symbol: String) -> Icon {
        if let icon = weather[symbol] { return icon }
        let icon = Icon(symbol, fallback: "", label: "Weather")
        weather[symbol] = icon
        return icon
    }
}

// MARK: - App

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSTouchBarDelegate, NSMenuItemValidation {

    private enum ID {
        static let esc = NSTouchBarItem.Identifier("io.github.davemannn.archipelago.esc")
        static let more = NSTouchBarItem.Identifier("io.github.davemannn.archipelago.more")
        static let back = NSTouchBarItem.Identifier("io.github.davemannn.archipelago.back")
        static let scroll = NSTouchBarItem.Identifier("io.github.davemannn.archipelago.scroll")
        static let clipList = NSTouchBarItem.Identifier("io.github.davemannn.archipelago.cliplist")
        static let dockPage = NSTouchBarItem.Identifier("io.github.davemannn.archipelago.dockpage")
        static let brightness = NSTouchBarItem.Identifier("io.github.davemannn.archipelago.brightness")
        static let volume = NSTouchBarItem.Identifier("io.github.davemannn.archipelago.volume")
        static let banner = NSTouchBarItem.Identifier("io.github.davemannn.archipelago.bannerpage")
        static let shelf = NSTouchBarItem.Identifier("io.github.davemannn.archipelago.shelfpage")
        static let airDrop = NSTouchBarItem.Identifier("io.github.davemannn.archipelago.airdrop")
        static let saver = NSTouchBarItem.Identifier("io.github.davemannn.archipelago.saver")
        static let system = NSTouchBarItem.Identifier("io.github.davemannn.archipelago.system")
        static let visualizer = NSTouchBarItem.Identifier("io.github.davemannn.archipelago.visualizerpage")
        static let lines = NSTouchBarItem.Identifier("io.github.davemannn.archipelago.lines")
        static let mute = NSTouchBarItem.Identifier("io.github.davemannn.archipelago.mute")

        static func widget(_ widget: Widget) -> NSTouchBarItem.Identifier {
            NSTouchBarItem.Identifier("io.github.davemannn.archipelago.widget." + widget.rawValue)
        }
    }

    private var statusItem: NSStatusItem!
    private var trayItem: NSCustomTouchBarItem!
    // One bar stays open while its buttons change. Closing it to open another would let the
    // front app's own Touch Bar show through for a moment.
    private var bar: NSTouchBar?
    private var barIsFullWidth = false
    private var barVisibility: NSKeyValueObservation?
    private var page: [NSTouchBarItem.Identifier]?     // nil on the main page
    private var showCount = 0
    private var isBarOpen: Bool { bar?.isVisible == true }
    private let screenIsland = ScreenIsland()

    private let trayButton = NSButton(title: "", target: nil, action: nil)
    private let timerButton = BarButton()
    private let systemButton = BarButton()
    private let batteryButton = BarButton()
    private let awakeButton = BarButton()
    private let calendarButton = BarButton()
    private let weatherButton = BarButton()
    private let shelfButton = BarButton()
    private let todoButton = BarButton()
    private let agentsButton = BarButton()
    private var meetingTimer: Timer?
    private var wordsWatch: AnyCancellable?
    private let dragWatcher = DragWatcher()
    private let mediaView = MediaView()
    private var widths: [(button: BarButton, widget: Widget, limit: NSLayoutConstraint)] = []
    private weak var dockView: DockView?
    private lazy var dockPage = DockView(maxWidth: nil)     // kept, so it opens at once
    private weak var statusView: StatusView?
    private weak var systemPage: SystemPage?
    private let saver = Saver()
    private var pageBeforeSaver: (items: [NSTouchBarItem.Identifier]?, wasOpen: Bool)?
    private var awakeEnd: Timer?
    private var visualizerAssertion: IOPMAssertionID?

    private var stats: SystemStats { .shared }
    private var theme: Theme { Themes.shared.current }
    private var focusEnd: Date? { didSet { Live.shared.focusEnd = focusEnd; screenIsland.update() } }
    private var ticker: Timer?
    private var focusTicker: Timer?
    private var clips: [String] = [] { didSet { Live.shared.clips = clips } }     // memory only, never written to disk
    private var calendarText = ""
    private var clipboardCount = NSPasteboard.general.changeCount
    private var battery = BatteryStatus.read() { didSet { Live.shared.battery = battery } }
    private var powerFlashEnd: Date?     // the Control Strip shows the battery until then
    private var awakeAssertion: IOPMAssertionID?
    private lazy var eventStore = EKEventStore()

    // MARK: Start-up

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildMenu()
        buildEditMenu()
        trayButton.target = self
        trayButton.action = #selector(openIsland)
        wire(timerButton, #selector(toggleFocus))
        wire(systemButton, #selector(openSystem))
        wire(batteryButton, #selector(openBatterySettings))
        wire(awakeButton, #selector(toggleAwake))
        wire(calendarButton, #selector(calendarTapped))
        wire(weatherButton, #selector(openWeather))
        wire(shelfButton, #selector(openShelf))
        wire(todoButton, #selector(openTodo))
        wire(agentsButton, #selector(openAgent))
        calendarButton.lineBreakMode = .byTruncatingTail
        // Fixed widths, so a changing value never moves the buttons beside it.
        for (button, widget) in [(timerButton, Widget.timer), (systemButton, .memory), (batteryButton, .battery), (awakeButton, .awake),
                                 (calendarButton, .calendar), (weatherButton, .weather), (shelfButton, .shelf), (todoButton, .todo), (agentsButton, .agents)] {
            button.font = SystemStats.font
            let width = button.widthAnchor.constraint(equalToConstant: widget.width)
            width.isActive = true
            widths.append((button, widget, width))
        }
        trayButton.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        trayButton.wantsLayer = true
        trayButton.layer?.cornerRadius = 6

        trayItem = NSCustomTouchBarItem(identifier: SystemTouchBar.trayID)
        trayItem.view = trayButton
        if SystemTouchBar.isAvailable, !SystemTouchBar.addToControlStrip(trayItem) {
            alert("The Touch Bar could not be reached",
                  "This version of macOS doesn't offer the private calls \(appName) uses.")
        }

        addHolds()
        makeRoomForNewButtons()
        Themes.shared.changed = { [weak self] in self?.recolor() }
        Themes.shared.start()
        saver.start = { [weak self] in self?.startSaver() }
        saver.stop = { [weak self] in self?.stopSaver() }
        Live.shared.previewSaver = { [weak self] in self?.saver.preview() }
        connectScreenIsland()
        connectExtras()
        NowPlaying.shared.onChange = { [weak self] isNew in self?.musicChanged(isNew) }
        NowPlaying.shared.start()
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(prefsChanged), name: Prefs.changed, object: nil)
        center.addObserver(self, selector: #selector(screensChanged),
                           name: NSApplication.didChangeScreenParametersNotification, object: nil)

        let timer = Timer(timeInterval: refreshSeconds, target: self,
                          selector: #selector(refresh), userInfo: nil, repeats: true)
        timer.tolerance = 0.5            // lets macOS batch wake-ups and save battery
        RunLoop.main.add(timer, forMode: .common)
        ticker = timer
        updateTimerLabel()
        updateBatteryLabel()
        updateAwakeLabel()
        updateCalendarLabel()
        updateWeatherLabel()
        updateShelfLabel()
        updateTodoLabel()
        updateAgentsLabel()
        watchPower()
        SoundOutput.watch { [weak self] in self?.outputChanged() }
        refresh()
        if Prefs.shared.openAtStart { openIsland() }
        GuideWindow.showIfNew()
        // Draw the banner and the Dock's icons now rather than while something is opening.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            BannerArt.prepare()
            _ = self?.dockPage
        }
    }

    /// A button that came with an update goes to the More page when the main page is full.
    private func makeRoomForNewButtons() {
        guard let saved = UserDefaults.standard.stringArray(forKey: "slots"),
              !saved.contains(where: { $0.hasPrefix(Widget.output.rawValue + ":") }) else { return }
        let prefs = Prefs.shared
        let isHidden = TouchBarPreview.split(prefs.slots, available: prefs.available).hidden.contains(.output)
        prefs.slots = prefs.slots.map { $0.widget == .output && isHidden ? WidgetSlot(widget: .output, place: .more) : $0 }
    }

    /// Opening the app again, for example from Spotlight, opens the island.
    func applicationShouldHandleReopen(_ sender: NSApplication,
                                       hasVisibleWindows: Bool) -> Bool {
        openIsland()
        return false
    }

    private func wire(_ button: BarButton, _ action: Selector) {
        button.tap = { [weak self, weak button] in _ = self?.perform(action, with: button) }
    }

    private func buildMenu() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button { Icons.idle.show(on: button) }
        let menu = NSMenu()
        if SystemTouchBar.isAvailable {
            menu.addItem(withTitle: "Open on Touch Bar", action: #selector(openIsland), keyEquivalent: "").target = self
            menu.addItem(withTitle: "Show Name Banner on Touch Bar", action: #selector(openBanner), keyEquivalent: "").target = self
        }
        menu.addItem(withTitle: "Open Screen Island", action: #selector(openScreenIsland), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Copy Text from Screen", action: #selector(grabText), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Clear Clipboard History", action: #selector(clearClips),
                     keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Settings…", action: #selector(openAppSettings),
                     keyEquivalent: ",").target = self
        menu.addItem(withTitle: "\(appName) Guide", action: #selector(openGuide), keyEquivalent: "").target = self
        menu.addItem(withTitle: "\(appName) on GitHub", action: #selector(openGitHub), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Quit \(appName)",
                     action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem.menu = menu
    }

    /// Never shown, because the app has no menus of its own. It makes copy and paste work in text fields.
    private func buildEditMenu() {
        let menu = NSMenu(), edit = NSMenuItem(), items = NSMenu(title: "Edit")
        items.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        items.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        items.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        items.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        items.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        items.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        edit.submenu = items
        menu.addItem(NSMenuItem())
        menu.addItem(edit)
        NSApp.mainMenu = menu
    }

    @objc private func openGuide() { GuideWindow.show() }
    @objc private func openGitHub() { NSWorkspace.shared.open(gitHubPage) }
    @objc private func openScreenIsland() { screenIsland.openFromMenu() }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        item.action == #selector(openScreenIsland) ? Prefs.shared.screenIsland
            : item.action == #selector(clearClips) ? !clips.isEmpty : true
    }

    private func connectScreenIsland() {
        let live = Live.shared
        live.battery = battery
        live.toggleFocus = { [weak self] in self?.toggleFocus() }
        live.toggleAwake = { [weak self] in self?.toggleAwake() }
        live.openCalendar = { [weak self] in self?.calendarTapped() }
        live.openSettings = { [weak self] in
            self?.screenIsland.setOpen(false)
            SettingsWindow.show()
        }
        live.openIslandSettings = { [weak self] in
            self?.screenIsland.setOpen(false)
            SettingsWindow.show(.screen)
        }
        live.openPage = { [weak self] in self?.screenIsland.openFromMenu($0) }
        live.copyClip = { text in
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        }
        live.forgetClip = { [weak self] text in self?.clips.removeAll { $0 == text } }
        live.useOutput = { [weak self] in self?.use($0) }
        live.perform = { [weak self] in self?.perform($0) }
        live.choices = { [weak self] in self?.choices(for: $0) }
        outputChanged()
        live.notify = { [weak self] symbol, text, color in
            if !Prefs.shared.screenIsland && color == .red { NSSound.beep() }
            self?.screenIsland.show(.init(symbol: symbol, text: text, color: color))
        }
        live.tell = { [weak self] in self?.screenIsland.tell($0, isUrgent: $1, isKept: $2, page: $3) }
        FullVisualizer.shared.changed = { [weak self] in
            self?.screenIsland.setOpen(false)
            self?.screenIsland.update()
            self?.updateVisualizerAwake()
        }
        live.willOpen = { [weak self] in
            self?.updateWeatherLabel()
            self?.updateCalendarLabel()
            NowPlaying.shared.readCurrentDetails()   // corrects the position after seeking elsewhere
        }
        Shelf.shared.onChange = { [weak self] in self?.shelfChanged() }
        dragWatcher.changed = { [weak self] in self?.screenIsland.offerDrop($0) }
        dragWatcher.set(Prefs.shared.screenIsland && Prefs.shared.shelf)
        screenIsland.update()
    }

    // MARK: To-dos, agents, copied text and scripts

    private func connectExtras() {
        let island = screenIsland
        Todos.shared.changed = { [weak self] in self?.updateTodoLabel() }
        Todos.shared.remind = { symbol, text in
            // Water can wait for the end of the video, or be skipped.
            let isWater = symbol == "drop.fill"
            island.tell(.init(symbol: symbol, text: text, color: isWater ? .cyan : .yellow), isUrgent: !isWater, isKept: !isWater, page: .todo)
            if !isWater { NSSound(named: "Glass")?.play() }
        }
        Todos.shared.waitForWater()
        Agents.shared.changed = { [weak self] in self?.updateAgentsLabel() }
        Agents.shared.tell = { symbol, text, color in
            guard Prefs.shared.agentNotices else { return }
            island.tell(.init(symbol: symbol, text: text, color: color), page: .agents)
        }
        Agents.shared.update()
        Lyrics.shared.start()
        wordsWatch = Lyrics.shared.$state.receive(on: DispatchQueue.main).sink { _ in MainActor.assumeIsolated { island.update() } }
        Grab.setShortcut(Prefs.shared.grabKey)
        NotificationCenter.default.addObserver(self, selector: #selector(calendarChanged), name: .EKEventStoreChanged, object: nil)
    }

    private func updateTodoLabel() { Icons.todo.show(on: todoButton, text: "\(Todos.shared.open.count)") }
    @objc private func openTodo() { screenIsland.openFromMenu(.todo) }
    @objc private func openMaths() { screenIsland.openFromMenu(.maths) }
    @objc private func grabText() { Grab.start() }

    private func updateAgentsLabel() {
        let agents = Agents.shared
        Icons.agents.show(on: agentsButton, text: agents.summary)
        agentsButton.bezelColor = agents.waiting > 0 ? .systemOrange : agents.working > 0 ? theme.activeButton : BarButton.face(.agents)
    }

    /// The one that waits comes first in the list, then those at work.
    @objc private func openAgent() {
        if let first = Agents.shared.all.first { Agents.shared.open(first) } else { Live.shared.notify("terminal", "Claude Code isn't running", nil) }
    }

    /// From a script: open -g "archipelago://show?text=Done". Nothing happens until it is turned on in the settings.
    func application(_ application: NSApplication, open urls: [URL]) {
        guard Prefs.shared.scriptLinks else { return }
        for link in urls.prefix(3).compactMap(ScriptLink.init) {
            switch link {
            case .show(let text, let symbol, let color): screenIsland.tell(.init(symbol: symbol, text: text, color: color.flatMap { ScriptLink.colors[$0] }), page: .messages)
            case .open(let page): screenIsland.openFromMenu(page)
            }
        }
    }

    // MARK: Settings

    @objc private func openAppSettings() { SettingsWindow.show() }
    @objc private func screensChanged() { screenIsland.update() }

    /// A new theme, or the Mac switched between light and dark.
    private func recolor() {
        dressButtons()
        mediaView.update()
        rebuild()
    }

    /// Colours first, then the labels, which put the coloured icons in.
    private func dressButtons() {
        widths.forEach { $0.button.dress(as: $0.widget) }
        updateTimerLabel()
        updateBatteryLabel()
        updateAwakeLabel()
        showCalendar()
        updateWeatherLabel()
        updateShelfLabel()
        updateTodoLabel()
        updateAgentsLabel()
        updateSystemLabel()
    }

    @objc private func prefsChanged() {
        if clips.count > Prefs.shared.maxClips { clips = Array(clips.prefix(Prefs.shared.maxClips)) }
        widths.forEach { $0.limit.constant = $0.widget.width }
        mediaView.update()
        dressButtons()
        screenIsland.update()
        dragWatcher.set(Prefs.shared.screenIsland && Prefs.shared.shelf)
        BannerArt.prepare()
        rebuild()
    }

    private func rebuild() {
        // The banner follows its own settings, so leave it running.
        if saver.isRunning || (isBarOpen && page == [ID.banner]) { return }
        refresh()
        if isBarOpen, page == [ID.visualizer] { show([ID.visualizer], fullWidth: true, from: nil); return }
        if isBarOpen { showMain(animated: false) }
    }

    // MARK: Touch Bar contents

    private var mainItems: [NSTouchBarItem.Identifier] {
        let prefs = Prefs.shared
        return [ID.esc] + prefs.widgets(in: .main).map(ID.widget)
            + (prefs.widgets(in: .more).isEmpty ? [] : [ID.more]) + (prefs.lines ? [ID.lines] : [])
    }

    func touchBar(_ touchBar: NSTouchBar,
                  makeItemForIdentifier identifier: NSTouchBarItem.Identifier) -> NSTouchBarItem? {
        let item = NSCustomTouchBarItem(identifier: identifier)
        // Each showing has its own number at the end, so nothing old is reused. See `show`.
        let identifier = NSTouchBarItem.Identifier(
            String(identifier.rawValue.prefix { $0 != "#" }))
        switch identifier {
        case ID.esc:
            let button = BarButton()
            button.title = "esc"
            button.bezelColor = theme.button
            wire(button, #selector(sendEscape))
            button.hold = { [weak self] in
                .choices([HoldChoice(title: "Force Quit…") { self?.sendKey(53, [.maskCommand, .maskAlternate]) },
                          HoldChoice(title: "Sleep display") { self?.sleepDisplay() }])
            }
            button.widthAnchor.constraint(equalToConstant: 48).isActive = true
            button.setAccessibilityLabel("Escape")
            item.view = button
            item.visibilityPriority = .high      // when the bar is too full, others go first
        case ID.more:
            item.visibilityPriority = .high
            item.view = iconButton(Icons.more, #selector(openMore)) { [weak self] in
                .choices([HoldChoice(title: "Settings…", image: Icons.settings.image) { SettingsWindow.show() },
                          HoldChoice(title: "Name banner", image: Icons.banner.image) { self?.openBanner() },
                          HoldChoice(title: "System stats", image: Icons.system.image) { self?.openSystem() }])
            }
        case ID.lines:
            let lines = LinesView()
            lines.touches.tapped = { [weak self] in self?.openVisualizer() }
            lines.touches.hold = { Self.styleChoices() }
            lines.touches.holdWithTwo = { Self.colorChoices() }
            // All the room that is left. macOS doesn't stretch items, so measure the others. If something
            // turns out wider, macOS leaves the lines out first.
            let used = touchBar.defaultItemIdentifiers.filter { !$0.rawValue.hasPrefix(ID.lines.rawValue) }
                .compactMap { touchBar.item(forIdentifier: $0)?.view }
                .reduce(CGFloat(0)) { sum, view in      // without the margin around a button
                    sum + view.alignmentRect(forFrame: NSRect(origin: .zero, size: view.fittingSize)).width + 8
                }
            let room = (barIsFullWidth ? 1080 : Prefs.shared.available) - used
            guard room >= 60 else { return nil }
            lines.widthAnchor.constraint(equalToConstant: room).isActive = true
            lines.heightAnchor.constraint(equalToConstant: 30).isActive = true
            item.view = lines
            item.visibilityPriority = .low
        case ID.visualizer:
            let lines = LinesView()
            lines.isExpanded = true
            lines.touches.tapped = { [weak self] in self?.closePage() }
            lines.touches.hold = { Self.styleChoices() }
            lines.touches.holdWithTwo = { Self.colorChoices() }
            lines.widthAnchor.constraint(equalToConstant: 1085).isActive = true
            lines.heightAnchor.constraint(equalToConstant: 30).isActive = true
            item.view = lines
        case ID.back:
            item.view = iconButton(Icons.back, #selector(closePage))
        case ID.scroll:
            item.view = scrolling(Prefs.shared.widgets(in: .more).map(makeView))
        case ID.clipList:
            item.view = makeClipList()
        case ID.dockPage:
            item.view = dockPage
            afterOpening { [weak self] in self?.dockPage.updateBadges() }
        case ID.banner:
            let banner = BannerView(isMoving: false)
            afterOpening { [weak banner] in banner?.startMoving() }
            banner.tap = { [weak self] in self?.closePage() }
            banner.touches.hold = { Self.bannerStyles() }
            banner.touches.holdWithTwo = { Self.bannerColors() }
            banner.widthAnchor.constraint(equalToConstant: 1085).isActive = true
            banner.heightAnchor.constraint(equalToConstant: 30).isActive = true
            item.view = banner
        case ID.saver:
            let banner = BannerView(isMoving: false)
            afterOpening { [weak banner] in banner?.startMoving() }
            // The whole Touch Bar, or what macOS leaves of it.
            banner.widthAnchor.constraint(greaterThanOrEqualToConstant: 900).isActive = true
            let whole = banner.widthAnchor.constraint(equalToConstant: 1085)
            whole.priority = .defaultLow
            whole.isActive = true
            banner.heightAnchor.constraint(equalToConstant: 30).isActive = true
            banner.tap = { [weak self] in self?.saver.end() }
            item.view = banner
        case ID.system:
            let page = SystemPage()
            systemPage = page
            let activity = BarButton()
            activity.title = "Activity Monitor"
            activity.bezelColor = theme.button
            wire(activity, #selector(openActivityMonitor))
            item.view = scrolling([page, activity])
        case ID.shelf:
            item.view = makeShelfList()
        case ID.airDrop:
            let button = BarButton()
            wire(button, #selector(airDropAll))
            Icons.airDrop.show(on: button, text: "AirDrop")
            button.bezelColor = .systemBlue
            item.view = button
        case ID.brightness:
            item.view = makeSlider(.brightness)
        case ID.volume:
            item.view = makeSlider(.volume)
        case ID.mute:
            let button = iconButton(Icons.unmuted, #selector(toggleMute(_:)))
            (Volume.isMuted ? Icons.muted : Icons.unmuted).show(on: button)
            item.view = button
        default:
            guard let widget = Prefs.shared.slots.map(\.widget).first(where: { ID.widget($0) == identifier })
            else { return nil }
            item.view = makeView(widget)
        }
        return item
    }

    private func makeView(_ widget: Widget) -> NSView {
        switch widget {
        case .media: return mediaView
        case .previous: return iconButton(Icons.previous, #selector(previousTrack), as: .previous) { Self.skips([-30, -15, -10]) }
        case .next: return iconButton(Icons.next, #selector(nextTrack), as: .next) { Self.skips([10, 15, 30, 60]) }
        case .timer: return timerButton
        case .memory: return systemButton
        case .clips: return iconButton(Icons.clips, #selector(openClips), as: .clips) { [weak self] in self?.clipChoices() }
        case .apps: return iconButton(Icons.apps, #selector(openDock), as: .apps) { Self.appChoices() }
        case .dock: return makeDock(maxWidth: Widget.dock.width)
        case .banner: return iconButton(Icons.banner, #selector(openBanner), as: .banner) { [weak self] in
            Self.bannerStyles { self?.openBanner() }
        }
        case .shelf: return shelfButton
        case .battery: return batteryButton
        case .awake: return awakeButton
        case .calendar: return calendarButton
        case .weather: return weatherButton
        case .visualizer: return iconButton(Icons.visualizer, #selector(openVisualizer), as: .visualizer) { Self.styleChoices() }
        case .output:
            let icon = SoundOutput.current.map { Icons.output($0.symbol) } ?? Icons.output(Widget.output.symbol)
            return iconButton(icon, #selector(nextOutput), as: .output) { [weak self] in self?.outputChoices() }
        case .status:
            let view = StatusView()
            statusView = view
            return view.asButton { [weak self] in self?.openSettings("com.apple.Date-Time-Settings.extension") } hold: { [weak self] in
                .choices([HoldChoice(title: "Wi-Fi") { self?.openSettings("com.apple.wifi-settings-extension") },
                          HoldChoice(title: "Date & Time") { self?.openSettings("com.apple.Date-Time-Settings.extension") },
                          HoldChoice(title: "Battery") { self?.openBatterySettings() }])
            }
        case .todo: return todoButton
        case .agents: return agentsButton
        case .grab: return iconButton(Icons.grab, #selector(grabText), as: .grab)
        case .maths: return iconButton(Icons.maths, #selector(openMaths), as: .maths)
        case .custom: return makeCustom(widget)
        case .controls:
            let stack = NSStackView(views: [
                LevelButton(.brightness) { [weak self] in self?.openSlider($0) },
                LevelButton(.volume) { [weak self] in self?.openSlider($0) },
            ])
            stack.spacing = 8
            return stack
        }
    }

    /// One of the user's own buttons.
    private func makeCustom(_ widget: Widget) -> NSView {
        let button = BarButton()
        guard let custom = widget.custom else { return button }
        button.tap = { custom.run() }
        button.hold = { custom.choices }
        button.dress(as: widget)
        if custom.kind == .app {
            button.image = DockReader.icon(for: URL(fileURLWithPath: custom.target)).shrunk(to: 22)
            button.title = custom.showsTitle ? custom.name : ""
            button.imagePosition = custom.showsTitle ? .imageLeading : .imageOnly
        } else {
            Icons.custom(custom.shownSymbol).show(on: button, text: custom.showsTitle ? custom.name : "")
        }
        button.lineBreakMode = .byTruncatingTail
        button.setAccessibilityLabel(custom.name)
        button.widthAnchor.constraint(equalToConstant: custom.width).isActive = true
        return button
    }

    /// Slower work waits until the Touch Bar has finished moving.
    private func afterOpening(_ work: @escaping @MainActor () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { MainActor.assumeIsolated { work() } }
    }

    private func makeDock(maxWidth: CGFloat?) -> NSView {
        let view = DockView(maxWidth: maxWidth)
        dockView = view
        afterOpening { [weak view] in view?.updateBadges() }
        return view
    }

    private func makeSlider(_ kind: LevelButton.Kind) -> NSView {
        let slider = NSSlider(value: Double(LevelButton.level(kind)), minValue: 0, maxValue: 1,
                              target: self, action: kind == .brightness
                                ? #selector(brightnessSlid(_:)) : #selector(volumeSlid(_:)))
        slider.widthAnchor.constraint(equalToConstant: 260).isActive = true
        slider.setAccessibilityLabel(kind == .brightness ? "Brightness" : "Volume")
        let icon = NSImageView()
        icon.image = (kind == .brightness ? Icons.brightness : Icons.volume).image
        icon.contentTintColor = .white
        let stack = NSStackView(views: [icon, slider])
        stack.spacing = 10
        return stack
    }

    private func scrolling(_ views: [NSView]) -> NSView {
        let stack = NSStackView(views: views)
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.spacing = 8
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 560, height: 30))
        scroll.documentView = stack
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            stack.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            stack.heightAnchor.constraint(equalToConstant: 30),
        ])
        return scroll
    }

    private func iconButton(_ icon: Icon, _ action: Selector, as widget: Widget? = nil,
                            hold: (() -> HoldContent?)? = nil) -> NSButton {
        let button = BarButton()
        wire(button, action)
        button.hold = hold
        button.dress(as: widget)
        icon.show(on: button)
        if icon.image != nil || icon.fallback.count == 1 {
            button.widthAnchor.constraint(equalToConstant: 44).isActive = true
        }
        return button
    }

    private func makeClipList() -> NSView {
        if clips.isEmpty { return NSTextField(labelWithString: "Copy some text and it appears here") }
        let buttons: [NSButton] = clips.enumerated().map { index, text in
            let line = text.trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "\n", with: " ")
            let title = line.count > 22 ? String(line.prefix(22)) + "…" : line
            let button = BarButton()
            button.title = title
            button.bezelColor = theme.button
            wire(button, #selector(copyClip(_:)))
            button.tag = index
            return button
        }
        return scrolling(buttons)
    }

    // MARK: Opening and closing

    @objc private func openIsland() { showMain(animated: true) }

    private func showMain(animated: Bool) {
        guard SystemTouchBar.isAvailable else { if animated { screenIsland.openFromMenu() }; return }
        page = nil
        dockView?.reload()
        show(mainItems, fullWidth: Prefs.shared.fullWidth, from: animated ? -16 : nil)
    }

    /// Puts these items on the Touch Bar, sliding in from one side.
    private func show(_ items: [NSTouchBarItem.Identifier], fullWidth: Bool, from distance: CGFloat?) {
        guard SystemTouchBar.isAvailable else { return }
        HoldPopup.current?.close()
        showCount += 1
        let ids = items.map { NSTouchBarItem.Identifier($0.rawValue + "#\(showCount)") }
        if let bar, bar.isVisible, barIsFullWidth == fullWidth {
            bar.defaultItemIdentifiers = ids
        } else {
            // The width is fixed once a bar is open, so this needs another one. It goes on top
            // first, and only then does the old one leave.
            let old = bar, new = NSTouchBar()
            barIsFullWidth = fullWidth       // the items are made to fit it
            new.delegate = self
            new.defaultItemIdentifiers = ids
            bar = new
            barVisibility = watchVisibility(of: new)
            SystemTouchBar.present(new, fullWidth: fullWidth)
            if let old, old.isVisible {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { SystemTouchBar.dismiss(old) }
            }
        }
        guard let bar, let distance else { return }
        // The items arrive one after another, from the side the page comes from.
        for (index, id) in ids.enumerated() {
            if let view = bar.item(forIdentifier: id)?.view {
                Motion.enter(view, from: distance, delay: min(Double(index) * 0.01, 0.05))
            }
        }
    }

    // MARK: Screen saver

    /// While the visualizer is open and music plays, neither the banner nor the Mac's own screen saver starts.
    private func updateVisualizerAwake() {
        let isOpen = (isBarOpen && page == [ID.visualizer]) || (screenIsland.model.isOpen && screenIsland.model.page == .visualizer)
            || FullVisualizer.shared.isOpen
        let wanted = isOpen && NowPlaying.shared.isPlaying && Prefs.shared.linesAwake
        saver.isBlocked = wanted
        if wanted, visualizerAssertion == nil {
            var assertion = IOPMAssertionID(0)
            if IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                           "Archipelago visualizer" as CFString, &assertion) == kIOReturnSuccess { visualizerAssertion = assertion }
        } else if !wanted, let assertion = visualizerAssertion {
            IOPMAssertionRelease(assertion)
            visualizerAssertion = nil
        }
    }

    private func startSaver() {
        pageBeforeSaver = (page, isBarOpen)
        openPage([ID.saver], fullWidth: true, back: false)
    }

    /// Puts back whatever was on the Touch Bar before.
    private func stopSaver() {
        let before = pageBeforeSaver
        pageBeforeSaver = nil
        if before?.wasOpen == true {
            if let items = before?.items, items != [ID.saver] {
                let isWhole = items == [ID.banner] || items == [ID.visualizer]
                openPage(items, fullWidth: isWhole, back: !isWhole)
            } else {
                openIsland()
            }
        } else if let bar {
            SystemTouchBar.dismiss(bar)
            self.bar = nil
        }
    }

    /// Brings the Control Strip button back whenever the island closes.
    private func watchVisibility(of bar: NSTouchBar) -> NSKeyValueObservation {
        bar.observe(\.isVisible) { [weak self] _, _ in
            DispatchQueue.main.async {
                guard let self, !self.isBarOpen else { return }
                SystemTouchBar.showInControlStrip()
            }
        }
    }

    private func openPage(_ items: [NSTouchBarItem.Identifier], fullWidth: Bool = false,
                          back: Bool = true) {
        page = items
        show((back ? [ID.back] : []) + items, fullWidth: fullWidth || Prefs.shared.fullWidth, from: 22)
    }

    @objc private func closePage() { openIsland() }
    @objc private func openClips() { openPage([ID.clipList]) }
    @objc private func openSystem() {
        stats.read(details: true)
        openPage([ID.system])
    }
    @objc private func openDock() {
        openPage([ID.dockPage])
        afterOpening { [weak self] in self?.dockPage.reload() }
    }
    @objc private func openVisualizer() { openPage([ID.visualizer], fullWidth: true, back: false) }

    private static func styleChoices() -> HoldContent {
        .choices(LineStyle.allCases.map { style in
            HoldChoice(title: style.name, isCurrent: style == Prefs.shared.linesStyle) { Prefs.shared.linesStyle = style }
        })
    }

    private static func colorChoices() -> HoldContent {
        .choices(LinePaint.allCases.map { paint in
            HoldChoice(title: paint.name, image: paint.swatch, isCurrent: paint == Prefs.shared.linesPaint) { Prefs.shared.linesPaint = paint }
        })
    }

    @objc private func openBanner() { openPage([ID.banner], fullWidth: true, back: false) }

    private static func bannerStyles(then done: @escaping () -> Void = {}) -> HoldContent {
        .choices(BannerStyle.allCases.map { style in
            HoldChoice(title: style.name, isCurrent: style.rawValue == Prefs.shared.bannerStyle) {
                Prefs.shared.bannerStyle = style.rawValue
                done()
            }
        })
    }

    private static func bannerColors() -> HoldContent {
        .choices(BannerPaint.allCases.map { paint in
            HoldChoice(title: paint.name, image: paint.swatch, isCurrent: paint.rawValue == Prefs.shared.bannerPaint) {
                Prefs.shared.bannerPaint = paint.rawValue
            }
        })
    }

    // MARK: Shelf

    @objc private func openShelf() {
        openPage(Shelf.shared.items.isEmpty ? [ID.shelf] : [ID.airDrop, ID.shelf])
    }

    @objc private func airDropAll() { Shelf.shared.airDrop() }

    private func updateShelfLabel() {
        let count = Shelf.shared.items.count
        (count == 0 ? Icons.shelf : Icons.shelfFull).show(on: shelfButton, text: "\(count)")
    }

    private func shelfChanged() {
        updateShelfLabel()
        screenIsland.update()
        if isBarOpen, page?.contains(ID.shelf) == true { openShelf() }
    }

    private func makeShelfList() -> NSView {
        let items = Shelf.shared.items
        if items.isEmpty {
            return NSTextField(labelWithString: "Drag files to the top of the screen to park them here")
        }
        return scrolling(items.enumerated().map { index, item in
            let name = item.name.count > 20 ? String(item.name.prefix(19)) + "…" : item.name
            let button = BarButton()
            button.title = name
            button.bezelColor = theme.button
            wire(button, #selector(airDropOne(_:)))
            let picture = item.picture.copy() as? NSImage
            let scale = 22 / max(1, item.picture.size.width, item.picture.size.height)
            picture?.size = NSSize(width: item.picture.size.width * scale, height: item.picture.size.height * scale)
            button.image = picture
            button.imagePosition = .imageLeading
            button.imageHugsTitle = true
            button.tag = index
            button.setAccessibilityLabel("Send \(item.name) with AirDrop")
            return button
        })
    }

    @objc private func airDropOne(_ sender: NSButton) {
        guard Shelf.shared.items.indices.contains(sender.tag) else { return }
        Shelf.shared.airDrop(Shelf.shared.items[sender.tag].url)
    }

    @objc private func openMore() {
        openPage([ID.scroll])
        afterOpening { [weak self] in
            self?.updateCalendarLabel()
            self?.updateWeatherLabel()
        }
    }

    // MARK: Refresh

    @objc private func refresh() {
        let showsDetails = systemPage?.window != nil || Prefs.shared.systemShows.hasHeat || screenIsland.model.isOpen
        stats.read(details: showsDetails)
        updateSystemLabel()
        if let systemPage, systemPage.window != nil { systemPage.update() }
        updateVisualizerAwake()
        screenIsland.checkFullScreen()
        if SystemTouchBar.isAvailable { saver.check() }
        updateTray()
        checkClipboard()
        // These only cost anything while they are on the Touch Bar.
        if let statusView, statusView.window != nil { statusView.update() }
        if let dockView, dockView.window != nil { dockView.updateBadges() }
        if dockPage.window != nil { dockPage.updateBadges() }
        if weatherButton.window != nil || (showsWeatherClosed && !Prefs.shared.city.isEmpty) { updateWeatherLabel() }
        screenIsland.refreshGlow()
    }

    private func updateSystemLabel() {
        Icons.system.show(on: systemButton, text: stats.buttonText)
        systemButton.setAccessibilityLabel("System: CPU \(stats.cpuText), memory \(stats.memoryText)"
            + (stats.heatText.map { ", temperature \($0)" } ?? ""))
        systemButton.bezelColor = stats.color.blended(withFraction: 0.45, of: .black)
    }

    private func updateTray() {
        if let end = powerFlashEnd, end > Date(), let battery {
            let color: NSColor = battery.isPluggedIn ? .systemGreen
                : battery.percent <= lowBatteryPercent ? .systemRed : .darkGray
            showTray(battery.isPluggedIn ? Icons.pluggedIn : Icons.unplugged,
                     text: "\(battery.percent)%", color: color)
        } else if let end = focusEnd {
            showTray(Icons.focusTray, text: clock(until: end).trimmingCharacters(in: .whitespaces), color: theme.activeButton)
        } else {
            showTray(NowPlaying.shared.isPlaying ? Icons.playingTray : Icons.idle,
                     color: stats.memory.pressure > 1 ? stats.memory.color : nil)
        }
    }

    /// A Control Strip slot is about 55 points wide. An icon with text only fits there
    /// without the normal button padding, so that case draws its own background.
    private func showTray(_ icon: Icon, text: String = "", color: NSColor?) {
        let isCompact = !text.isEmpty
        trayButton.isBordered = !isCompact
        let background = color?.blended(withFraction: 0.3, of: .black)
        trayButton.layer?.backgroundColor = isCompact ? background?.cgColor : nil
        trayButton.bezelColor = isCompact ? nil : color
        icon.show(on: trayButton, text: text)
    }

    // MARK: Music

    private func musicChanged(_ isNewTrack: Bool) {
        mediaView.update()
        updateTray()
        let music = NowPlaying.shared
        if isNewTrack, music.isPlaying, Prefs.shared.screenTrackPeek, !screenIsland.model.isOpen {
            screenIsland.tell(.init(symbol: "music.note", text: music.line, color: nil), isKept: false)
        } else {
            screenIsland.update()
        }
    }

    @objc private func previousTrack() { NowPlaying.shared.previous() }
    @objc private func nextTrack() { NowPlaying.shared.next() }

    // MARK: Brightness and volume

    private func openSlider(_ kind: LevelButton.Kind) {
        openPage(kind == .brightness ? [ID.brightness] : [ID.mute, ID.volume])
    }

    @objc private func brightnessSlid(_ slider: NSSlider) {
        LevelButton.set(.brightness, slider.floatValue)
    }

    @objc private func volumeSlid(_ slider: NSSlider) { LevelButton.set(.volume, slider.floatValue) }

    @objc private func toggleMute(_ button: NSButton) {
        Volume.isMuted.toggle()
        (Volume.isMuted ? Icons.muted : Icons.unmuted).show(on: button)
    }

    /// Sends the sound to the next device in the list.
    @objc private func nextOutput() {
        let outputs = SoundOutput.all
        guard outputs.count > 1 else {
            Live.shared.notify("hifispeaker.fill", "No other sound device", nil)
            return
        }
        let now = outputs.firstIndex { $0 == SoundOutput.current } ?? -1
        use(outputs[(now + 1) % outputs.count])
    }

    private func use(_ output: SoundOutput) {
        if output.use() {
            Live.shared.notify(output.symbol, output.name, nil)
        } else {
            Live.shared.notify("exclamationmark.triangle.fill", "Couldn't switch to \(output.name)", .orange)
        }
    }

    /// The button's icon shows where the sound goes, also after a change made elsewhere.
    private func outputChanged() {
        Live.shared.outputSymbol = SoundOutput.current?.symbol ?? Widget.output.symbol
        guard isBarOpen, let bar, let button = bar.itemIdentifiers.first(where: { $0.rawValue.hasPrefix(ID.widget(.output).rawValue + "#") })
            .flatMap({ bar.item(forIdentifier: $0)?.view as? BarButton }), let output = SoundOutput.current else { return }
        Icons.output(output.symbol).show(on: button)
        button.setAccessibilityLabel("Sound output, \(output.name)")
    }

    // MARK: Weather

    private var showsWeatherClosed: Bool { Prefs.shared.closedLeft == .weather || Prefs.shared.closedRight == .weather }

    private func updateWeatherLabel() {
        let place = Prefs.shared.slots.first { $0.widget == .weather }?.place
        guard place != .off || Prefs.shared.islandTools.contains(.weather) || showsWeatherClosed else { return }
        let weather = Weather.shared
        weather.updateIfNeeded { [weak self] in self?.updateWeatherLabel() }
        let text = Prefs.shared.city.isEmpty ? "Choose city" : weather.temperature.map { "\($0)°" } ?? "–°"
        Icons.weather(weather.symbol).show(on: weatherButton, text: text)
    }

    @objc private func openWeather() {
        if Prefs.shared.city.isEmpty { SettingsWindow.show(SystemTouchBar.isAvailable ? .status : .screen); return }
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.weather") {
            NSWorkspace.shared.openApplication(at: url, configuration: .init(), completionHandler: nil)
        }
    }

    // MARK: Focus timer

    @objc private func toggleFocus() {
        if focusEnd == nil { startFocus(minutes: Prefs.shared.focusMinutes) } else { stopFocus() }
        updateTimerLabel()
        updateTray()
    }

    private func startFocus(minutes: Int) {
        focusEnd = Date().addingTimeInterval(TimeInterval(minutes * 60))
        if focusTicker == nil {
            let timer = Timer(timeInterval: 1, target: self, selector: #selector(focusTick),
                              userInfo: nil, repeats: true)
            timer.tolerance = 0.1
            RunLoop.main.add(timer, forMode: .common)
            focusTicker = timer
        }
        updateTimerLabel()
        updateTray()
    }

    @objc private func focusTick() {
        if let end = focusEnd, end <= Date() {
            stopFocus()
            updateTimerLabel()
            Icons.focus.show(on: timerButton, text: "Done!")
            NSSound(named: "Glass")?.play()
            screenIsland.tell(.init(symbol: "checkmark.circle.fill",
                                    text: "Focus done. Take a break", color: .green), isUrgent: true)
            openIsland()                 // the island pops open by itself
        } else {
            updateTimerLabel()
        }
        updateTray()
    }

    private func stopFocus() {
        focusTicker?.invalidate()
        focusTicker = nil
        focusEnd = nil
    }

    private func updateTimerLabel() {
        if let end = focusEnd {
            Icons.stop.show(on: timerButton, text: clock(until: end))
        } else {
            Icons.focus.show(on: timerButton, text: "\(Prefs.shared.focusMinutes)m")
        }
        timerButton.bezelColor = focusEnd == nil ? BarButton.face(.timer) : theme.activeButton
    }

    private func clock(until end: Date) -> String {
        let seconds = max(0, Int(end.timeIntervalSinceNow.rounded(.up)))
        return SystemStats.pad(String(format: "%d:%02d", seconds / 60, seconds % 60), to: 5)
    }

    // MARK: Clipboard

    private func checkClipboard() {
        let board = NSPasteboard.general
        guard board.changeCount != clipboardCount else { return }
        clipboardCount = board.changeCount
        // Password managers mark secrets with these types, so leave those alone.
        let types = Set((board.types ?? []).map { $0.rawValue })
        guard types.isDisjoint(with: ["org.nspasteboard.ConcealedType",
                                      "org.nspasteboard.TransientType"]),
              let text = board.string(forType: .string),
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              text.utf8.count < 100_000
        else { return }
        clips.removeAll { $0 == text }
        clips.insert(text, at: 0)
        clips = Array(clips.prefix(Prefs.shared.maxClips))
    }


    @objc private func copyClip(_ sender: NSButton) {
        guard clips.indices.contains(sender.tag) else { return }
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(clips[sender.tag], forType: .string)
        closePage()
    }

    @objc private func clearClips() { clips.removeAll() }

    // MARK: Battery

    /// macOS calls back when the battery changes, so nothing here polls.
    private func watchPower() {
        let context = Unmanaged.passUnretained(self).toOpaque()
        guard let source = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            let app = Unmanaged<AppDelegate>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { app.powerChanged() }
        }, context)?.takeRetainedValue() else { return }
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
    }

    private func powerChanged() {
        let old = battery
        battery = BatteryStatus.read()
        guard let battery, battery != old else { return }
        updateBatteryLabel()
        guard let old else { return }
        let becameLow = !battery.isPluggedIn
            && old.percent > lowBatteryPercent && battery.percent <= lowBatteryPercent
        if battery.isPluggedIn != old.isPluggedIn || becameLow {
            powerFlashEnd = Date().addingTimeInterval(4)
            screenIsland.tell(.init(
                symbol: battery.isPluggedIn ? "bolt.fill" : becameLow ? "battery.25" : "battery.75",
                text: (battery.isPluggedIn ? "Charging " : becameLow ? "Low battery " : "On battery ")
                    + "\(battery.percent)%",
                color: battery.isPluggedIn ? .green : becameLow ? .red : nil), isUrgent: becameLow)
            updateTray()                 // the regular refresh puts the usual icon back
        }
    }

    private func updateBatteryLabel() {
        guard let battery else {
            Icons.batteryLevels[0].show(on: batteryButton, text: "No battery")
            return
        }
        Icons.battery(battery)
            .show(on: batteryButton, text: SystemStats.pad("\(battery.percent)%", to: 4))
        let isLow = !battery.isPluggedIn && battery.percent <= lowBatteryPercent
        batteryButton.bezelColor = isLow ? .systemRed : BarButton.face(.battery)
    }

    @objc private func openBatterySettings() {
        openSettings("com.apple.Battery-Settings.extension")
    }

    // MARK: Keep awake

    @objc private func toggleAwake() {
        awakeEnd?.invalidate()
        awakeEnd = nil
        if let assertion = awakeAssertion {
            IOPMAssertionRelease(assertion)
            awakeAssertion = nil
        } else {
            // macOS drops this by itself if Archipelago quits.
            var assertion = IOPMAssertionID(0)
            let result = IOPMAssertionCreateWithName(
                kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
                IOPMAssertionLevel(kIOPMAssertionLevelOn),
                "Archipelago keep awake" as CFString, &assertion)
            if result == kIOReturnSuccess { awakeAssertion = assertion }
        }
        updateAwakeLabel()
    }

    private func stayAwake(minutes: Int) {
        if awakeAssertion == nil { toggleAwake() }
        awakeEnd?.invalidate()
        awakeEnd = Timer.scheduledTimer(withTimeInterval: Double(minutes) * 60, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.awakeAssertion != nil else { return }
                self.toggleAwake()
            }
        }
        awakeEnd?.tolerance = 10
    }

    private func updateAwakeLabel() {
        let isOn = awakeAssertion != nil
        Live.shared.isAwake = isOn
        (isOn ? Icons.awakeOn : Icons.awakeOff)
            .show(on: awakeButton, text: isOn ? "Awake on" : "Keep awake")
        awakeButton.bezelColor = isOn ? theme.activeButton : BarButton.face(.awake)
    }

    // MARK: Calendar

    private var canReadCalendar: Bool {
        let status = EKEventStore.authorizationStatus(for: .event)
        if #available(macOS 14.0, *) { return status == .fullAccess }
        return status == .authorized
    }

    /// Reads the calendar when the page opens, or when macOS says it changed.
    private func updateCalendarLabel() {
        guard canReadCalendar else {
            calendarText = "Show next event"
            showCalendar()
            return
        }
        let text = nextEvents().first.map(Self.describe)
        calendarText = text ?? "No events in 24h"
        Live.shared.nextEvent = text
        waitForMeeting()
        showCalendar()
    }

    /// Close to a meeting, the button becomes the way in.
    private func showCalendar() {
        if let meeting = Live.shared.meeting, meeting.isNow {
            Icons.join.show(on: calendarButton, text: "Join " + meeting.title)
            calendarButton.bezelColor = .systemGreen.blended(withFraction: 0.3, of: .black)
        } else {
            Icons.calendar.show(on: calendarButton, text: calendarText)
            calendarButton.bezelColor = BarButton.face(.calendar)
        }
    }

    @objc private func calendarChanged() {
        // These come in bunches.
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(readCalendar), object: nil)
        perform(#selector(readCalendar), with: nil, afterDelay: 1)
    }

    @objc private func readCalendar() { if canReadCalendar { updateCalendarLabel() } }

    /// Finds the next meeting with a link, and wakes up once: ten minutes before it, a minute before, or at its end.
    private func waitForMeeting() {
        let now = Date()
        let search = eventStore.predicateForEvents(withStart: now, end: now.addingTimeInterval(24 * 60 * 60), calendars: nil)
        let next = eventStore.events(matching: search).compactMap(Meeting.init).filter { $0.end > now }.min { $0.start < $1.start }
        if Live.shared.meeting != next { Live.shared.meeting = next }
        meetingTimer?.invalidate()
        // Look again in the morning, even when the calendar doesn't change.
        let moments = next.map { [$0.start - 600, $0.start - 60, $0.end] } ?? []
        let wake = moments.filter { $0 > now + 0.5 }.min() ?? now + 6 * 3600
        let timer = Timer(fire: wake, interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if let next, abs(next.start.timeIntervalSinceNow - 60) < 45, Prefs.shared.meetings {
                    self.screenIsland.tell(.init(symbol: "video.fill", text: "\(next.title) starts in a minute", color: .green), isUrgent: true, page: .home)
                }
                self.updateCalendarLabel()
            }
        }
        timer.tolerance = 2
        RunLoop.main.add(timer, forMode: .common)
        meetingTimer = timer
    }

    private func nextEvents() -> [EKEvent] {
        let now = Date()
        let search = eventStore.predicateForEvents(
            withStart: now, end: now.addingTimeInterval(24 * 60 * 60), calendars: nil)
        return eventStore.events(matching: search).filter { !$0.isAllDay && $0.startDate > now }
            .sorted { $0.startDate < $1.startDate }
    }

    private static func describe(_ event: EKEvent) -> String {
        event.startDate.formatted(date: .omitted, time: .shortened) + " " + (event.title ?? "Event")
    }

    private func openCalendarApp() {
        NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: "/System/Applications/Calendar.app"), configuration: .init(), completionHandler: nil)
    }

    @objc private func calendarTapped() {
        if let meeting = Live.shared.meeting, meeting.isNow {
            NSWorkspace.shared.open(meeting.url)
        } else if canReadCalendar {
            openCalendarApp()
        } else if EKEventStore.authorizationStatus(for: .event) == .notDetermined {
            NSApp.activate(ignoringOtherApps: true)
            let done: @Sendable (Bool, (any Error)?) -> Void = { [weak self] _, _ in
                DispatchQueue.main.async {
                    self?.eventStore.reset()
                    self?.updateCalendarLabel()
                }
            }
            if #available(macOS 14.0, *) {
                eventStore.requestFullAccessToEvents(completion: done)
            } else {
                eventStore.requestAccess(to: .event, completion: done)
            }
        } else {
            openSettings("com.apple.preference.security?Privacy_Calendars")
        }
    }

    // MARK: Other actions

    private func openSettings(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:\(pane)") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func sendEscape() {
        // Sending a key press needs the Accessibility permission; macOS asks the first time.
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        guard AXIsProcessTrustedWithOptions(options) else { return }
        sendKey(53, [])
    }

    private func sendKey(_ key: CGKeyCode, _ flags: CGEventFlags) {
        for isDown in [true, false] {
            let event = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: isDown)
            event?.flags = flags
            event?.post(tap: .cghidEventTap)
        }
    }

    private func sleepDisplay() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        process.arguments = ["displaysleepnow"]
        try? process.run()
    }

    // MARK: For the screen island

    private func perform(_ widget: Widget) {
        switch widget {
        case .battery: openBatterySettings()
        case .weather: openWeather()
        case .output: nextOutput()
        case .memory: openActivityMonitor()
        case .custom: widget.custom?.run()
        case .grab:
            // The island would be in the way of what is under it.
            screenIsland.setOpen(false)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { Grab.start() }
        default: break
        }
    }

    private func choices(for widget: Widget) -> HoldContent? {
        if let button = widths.first(where: { $0.widget == widget })?.button { return button.hold?() }
        switch widget {
        case .visualizer: return Self.styleChoices()
        case .output: return outputChoices()
        case .custom: return widget.custom.map(\.choices) ?? nil
        default: return nil                  // these open a page with everything in it
        }
    }

    private func outputChoices() -> HoldContent {
        let current = SoundOutput.current
        return .choices(SoundOutput.all.map { output in
            HoldChoice(title: output.name, image: Icons.output(output.symbol).image, isCurrent: output == current) { [weak self] in
                self?.use(output)
            }
        })
    }

    // MARK: Press and hold

    private func addHolds() {
        timerButton.hold = { [weak self] in
            guard let self else { return nil }
            @MainActor func start(_ minutes: Int) {
                self.startFocus(minutes: minutes)
                self.updateTimerLabel()
                self.updateTray()
            }
            if let end = self.focusEnd {
                let left = Int(end.timeIntervalSinceNow / 60)
                return .choices([HoldChoice(title: "Stop") { self.toggleFocus() }] + [5, 10, 15, 30].map { extra in
                    HoldChoice(title: "+\(extra)m") { start(left + extra) }
                })
            }
            let usual = Prefs.shared.focusMinutes
            return .choices(Set([5, 10, 15, 25, 45, 60, 90, usual]).sorted().map { minutes in
                HoldChoice(title: "\(minutes)m", isCurrent: minutes == usual) { start(minutes) }
            })
        }
        systemButton.hold = {
            .choices(SystemStats.Shows.offered.map { shows in
                HoldChoice(title: shows.shortName, isCurrent: Prefs.shared.systemShows == shows) { Prefs.shared.systemShows = shows }
            })
        }
        awakeButton.hold = { [weak self] in
            guard let self else { return nil }
            var choices = [(15, "15m"), (30, "30m"), (60, "1h"), (120, "2h"), (240, "4h")].map { minutes, name in
                HoldChoice(title: name) { self.stayAwake(minutes: minutes) }
            }
            choices.append(HoldChoice(title: self.awakeAssertion == nil ? "Until I stop it" : "Turn off") { self.toggleAwake() })
            return .choices(choices)
        }
        batteryButton.hold = { [weak self] in
            .choices([HoldChoice(title: "Battery settings") { self?.openBatterySettings() },
                      HoldChoice(title: "Sleep display") { self?.sleepDisplay() }])
        }
        calendarButton.hold = { [weak self] in
            guard let self, self.canReadCalendar else { return nil }
            let events = self.nextEvents().prefix(4)
            let join = Live.shared.meeting.map { meeting in
                [HoldChoice(title: "Join " + meeting.title, image: Icons.join.image) { NSWorkspace.shared.open(meeting.url) }]
            } ?? []
            return .choices(join + events.map { event in
                HoldChoice(title: Self.describe(event)) { self.openCalendarApp() }
            })
        }
        todoButton.hold = {
            let open = Todos.shared.open.prefix(5)
            guard !open.isEmpty else { return nil }
            return .choices(open.map { item in HoldChoice(title: String(item.text.prefix(24)), image: NSImage(systemSymbolName: "circle", accessibilityDescription: "Not done")) { Todos.shared.toggle(item.id) } })
        }
        agentsButton.hold = {
            let all = Agents.shared.all.prefix(5)
            guard !all.isEmpty else { return nil }
            return .choices(all.map { agent in HoldChoice(title: "\(agent.folder): \(agent.stateName)") { Agents.shared.open(agent) } })
        }
        weatherButton.hold = {
            .choices([HoldChoice(title: "°C", isCurrent: !Prefs.shared.fahrenheit) { Prefs.shared.fahrenheit = false },
                      HoldChoice(title: "°F", isCurrent: Prefs.shared.fahrenheit) { Prefs.shared.fahrenheit = true },
                      HoldChoice(title: "Change city…") { SettingsWindow.show(SystemTouchBar.isAvailable ? .status : .screen) }])
        }
        shelfButton.hold = {
            guard !Shelf.shared.items.isEmpty else { return nil }
            return .choices([HoldChoice(title: "AirDrop all", image: Icons.airDrop.image) { Shelf.shared.airDrop() },
                             HoldChoice(title: "Clear") { Shelf.shared.clear() }])
        }
    }

    private static func skips(_ seconds: [Int]) -> HoldContent? {
        let music = NowPlaying.shared
        guard music.duration > 1 else { return nil }
        return .choices(seconds.map { step in
            HoldChoice(title: step > 0 ? "+\(step)s" : "−\(-step)s") {
                music.seek(to: min(music.duration, max(0, music.position(at: Date()) + Double(step))))
            }
        })
    }

    private func clipChoices() -> HoldContent? {
        .choices(clips.prefix(5).map { text in
            let line = text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " ")
            return HoldChoice(title: String(line.prefix(24))) {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            }
        })
    }

    private static func appChoices() -> HoldContent? {
        .choices(DockReader.apps(finder: Prefs.shared.dockFinder, onlyRunning: true).map { app in
            HoldChoice(title: "", image: DockReader.icon(for: app.url), isCurrent: app.isFront) {
                if !app.isFront { DockReader.open(app) }
            }
        })
    }

    @objc private func openActivityMonitor() {
        NSWorkspace.shared.openApplication(
            at: URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app"),
            configuration: NSWorkspace.OpenConfiguration(), completionHandler: nil)
    }

    private func alert(_ title: String, _ detail: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)  // no Dock icon
    withExtendedLifetime(delegate) { app.run() }
}
