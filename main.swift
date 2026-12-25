// TouchIsland: a live island for the MacBook Pro Touch Bar.
// Personal use only: relies on private Apple APIs to show outside the active app.
import AppKit
import ApplicationServices
import EventKit
import IOKit.ps
import IOKit.pwr_mgt

// MARK: - Settings you can change

// Everything else is in the Settings window.
let refreshSeconds: TimeInterval = 2
let lowBatteryPercent = 20

// MARK: - Private Touch Bar API (every call is looked up at runtime and skipped if missing)

@MainActor
enum SystemTouchBar {
    static let trayID = NSTouchBarItem.Identifier("local.touchisland.tray")

    private static let dfr = dlopen(
        "/System/Library/PrivateFrameworks/DFRFoundation.framework/DFRFoundation", RTLD_LAZY)

    private static func implementation(_ cls: AnyClass, _ name: String) -> (Selector, IMP)? {
        let selector = NSSelectorFromString(name)
        guard let method = class_getClassMethod(cls, selector) else {
            NSLog("TouchIsland: this macOS has no %@", name)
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

    init(_ symbol: String, fallback: String, label: String, size: CGFloat = 15,
         strength: Double? = nil) {
        let plain = strength.map {
            NSImage(systemSymbolName: symbol, variableValue: $0, accessibilityDescription: label)
        } ?? NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        image = plain?.withSymbolConfiguration(.init(pointSize: size, weight: .regular))
        image?.isTemplate = true
        self.fallback = fallback
        self.label = label
    }

    @MainActor
    func show(on button: NSButton, text: String = "") {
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
    static let idle = Icon("circle.circle", fallback: "◉", label: "Open TouchIsland")
    static let playingTray = Icon("music.note", fallback: "♪", label: "Open TouchIsland, music playing")
    static let focusTray = Icon("timer", fallback: "", label: "Open TouchIsland, focus timer", size: 11)
    static let pluggedIn = Icon("bolt.fill", fallback: "⚡︎", label: "Charger connected", size: 11)
    static let unplugged = Icon("battery.50", fallback: "", label: "On battery", size: 11)

    static let noMusic = Icon("music.note", fallback: "♪", label: "Music")
    static let play = Icon("play.fill", fallback: "▶", label: "Play")
    static let pause = Icon("pause.fill", fallback: "❚❚", label: "Pause")
    static let previous = Icon("backward.fill", fallback: "⏮", label: "Previous track")
    static let next = Icon("forward.fill", fallback: "⏭", label: "Next track")
    static let focus = Icon("timer", fallback: "Focus", label: "Start focus timer")
    static let stop = Icon("stop.fill", fallback: "■", label: "Stop focus timer")
    static let memory = Icon("memorychip", fallback: "", label: "Memory used")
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
final class AppDelegate: NSObject, NSApplicationDelegate, NSTouchBarDelegate {

    private enum ID {
        static let esc = NSTouchBarItem.Identifier("local.touchisland.esc")
        static let more = NSTouchBarItem.Identifier("local.touchisland.more")
        static let back = NSTouchBarItem.Identifier("local.touchisland.back")
        static let scroll = NSTouchBarItem.Identifier("local.touchisland.scroll")
        static let clipList = NSTouchBarItem.Identifier("local.touchisland.cliplist")
        static let dockPage = NSTouchBarItem.Identifier("local.touchisland.dockpage")
        static let brightness = NSTouchBarItem.Identifier("local.touchisland.brightness")
        static let volume = NSTouchBarItem.Identifier("local.touchisland.volume")
        static let banner = NSTouchBarItem.Identifier("local.touchisland.bannerpage")
        static let shelf = NSTouchBarItem.Identifier("local.touchisland.shelfpage")
        static let airDrop = NSTouchBarItem.Identifier("local.touchisland.airdrop")
        static let mute = NSTouchBarItem.Identifier("local.touchisland.mute")

        static func widget(_ widget: Widget) -> NSTouchBarItem.Identifier {
            NSTouchBarItem.Identifier("local.touchisland.widget." + widget.rawValue)
        }
    }

    private var statusItem: NSStatusItem!
    private var trayItem: NSCustomTouchBarItem!
    private var mainBar = NSTouchBar()
    private var pageBar: NSTouchBar?     // the page on top of the main one, when one is open
    private var pageItems: [NSTouchBarItem.Identifier] = []
    private var mainVisibility: NSKeyValueObservation?
    private var pageVisibility: NSKeyValueObservation?
    private let screenIsland = ScreenIsland()

    private let trayButton = NSButton(title: "", target: nil, action: nil)
    private let timerButton = NSButton(title: "", target: nil, action: nil)
    private let memoryButton = NSButton(title: "RAM", target: nil, action: nil)
    private let batteryButton = NSButton(title: "", target: nil, action: nil)
    private let awakeButton = NSButton(title: "", target: nil, action: nil)
    private let calendarButton = NSButton(title: "", target: nil, action: nil)
    private let weatherButton = NSButton(title: "", target: nil, action: nil)
    private let shelfButton = NSButton(title: "", target: nil, action: nil)
    private let dragWatcher = DragWatcher()
    private let mediaView = MediaView()
    private weak var dockView: DockView?
    private weak var statusView: StatusView?

    private var memory = MemoryStatus()
    private var focusEnd: Date? { didSet { Live.shared.focusEnd = focusEnd; screenIsland.update() } }
    private var ticker: Timer?
    private var focusTicker: Timer?
    private var clips: [String] = []     // memory only, never written to disk
    private var clipboardCount = NSPasteboard.general.changeCount
    private var battery = BatteryStatus.read() { didSet { Live.shared.battery = battery } }
    private var powerFlashEnd: Date?     // the Control Strip shows the battery until then
    private var awakeAssertion: IOPMAssertionID?
    private lazy var eventStore = EKEventStore()

    // MARK: Start-up

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildMenu()
        wire(trayButton, #selector(openIsland))
        wire(timerButton, #selector(toggleFocus))
        wire(memoryButton, #selector(openActivityMonitor))
        wire(batteryButton, #selector(openBatterySettings))
        wire(awakeButton, #selector(toggleAwake))
        wire(calendarButton, #selector(calendarTapped))
        wire(weatherButton, #selector(openWeather))
        wire(shelfButton, #selector(openShelf))
        calendarButton.lineBreakMode = .byTruncatingTail
        calendarButton.widthAnchor.constraint(lessThanOrEqualToConstant: 280).isActive = true
        trayButton.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        trayButton.wantsLayer = true
        trayButton.layer?.cornerRadius = 6

        trayItem = NSCustomTouchBarItem(identifier: SystemTouchBar.trayID)
        trayItem.view = trayButton
        if !SystemTouchBar.addToControlStrip(trayItem) {
            alert("The Touch Bar could not be reached",
                  "This version of macOS doesn't offer the private calls TouchIsland uses.")
        }

        buildMainBar()
        connectScreenIsland()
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
        watchPower()
        refresh()
        if Prefs.shared.openAtStart { openIsland() }
    }

    /// Opening the app again, for example from Spotlight, opens the island.
    func applicationShouldHandleReopen(_ sender: NSApplication,
                                       hasVisibleWindows: Bool) -> Bool {
        openIsland()
        return false
    }

    private func wire(_ button: NSButton, _ action: Selector) {
        button.target = self
        button.action = action
    }

    private func buildMenu() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button { Icons.idle.show(on: button) }
        let menu = NSMenu()
        menu.addItem(withTitle: "Open island", action: #selector(openIsland), keyEquivalent: "")
            .target = self
        menu.addItem(withTitle: "Show name banner", action: #selector(openBanner), keyEquivalent: "")
            .target = self
        menu.addItem(withTitle: "Clear clipboard history", action: #selector(clearClips),
                     keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Settings…", action: #selector(openAppSettings),
                     keyEquivalent: ",").target = self
        menu.addItem(withTitle: "Quit TouchIsland",
                     action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem.menu = menu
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
        live.willOpen = { [weak self] in
            self?.updateCalendarLabel()
            NowPlaying.shared.readCurrentDetails()   // corrects the position after seeking elsewhere
        }
        Shelf.shared.onChange = { [weak self] in self?.shelfChanged() }
        dragWatcher.changed = { [weak self] in self?.screenIsland.offerDrop($0) }
        dragWatcher.set(Prefs.shared.screenIsland && Prefs.shared.shelf)
        screenIsland.update()
    }

    // MARK: Settings

    @objc private func openAppSettings() { SettingsWindow.show() }
    @objc private func screensChanged() { screenIsland.update() }

    @objc private func prefsChanged() {
        clips = Array(clips.prefix(Prefs.shared.maxClips))
        mediaView.update()
        updateTimerLabel()
        updateBatteryLabel()
        updateWeatherLabel()
        screenIsland.update()
        dragWatcher.set(Prefs.shared.screenIsland && Prefs.shared.shelf)
        // The banner follows its own settings, so leave it running.
        if pageBar?.isVisible == true, pageItems == [ID.banner] { return }
        // Swap in a rebuilt bar, and keep the island open if it was.
        let wasOpen = mainBar.isVisible || pageBar?.isVisible == true
        if wasOpen {
            if let pageBar { SystemTouchBar.dismiss(pageBar) }
            SystemTouchBar.dismiss(mainBar)
        }
        pageBar = nil
        buildMainBar()
        refresh()
        if wasOpen { openIsland() }
    }

    // MARK: Touch Bar contents

    private func buildMainBar() {
        let prefs = Prefs.shared
        let bar = NSTouchBar()
        bar.delegate = self
        bar.defaultItemIdentifiers = [ID.esc] + prefs.widgets(in: .main).map(ID.widget)
            + (prefs.widgets(in: .more).isEmpty ? [] : [ID.more])
        mainBar = bar
        mainVisibility = watchVisibility(of: bar)
    }

    func touchBar(_ touchBar: NSTouchBar,
                  makeItemForIdentifier identifier: NSTouchBarItem.Identifier) -> NSTouchBarItem? {
        let item = NSCustomTouchBarItem(identifier: identifier)
        switch identifier {
        case ID.esc:
            let button = NSButton(title: "esc", target: self, action: #selector(sendEscape))
            button.widthAnchor.constraint(equalToConstant: 48).isActive = true
            button.setAccessibilityLabel("Escape")
            item.view = button
        case ID.more:
            item.view = iconButton(Icons.more, #selector(openMore))
        case ID.back:
            item.view = iconButton(Icons.back, #selector(closePage))
        case ID.scroll:
            item.view = scrolling(Prefs.shared.widgets(in: .more).map(makeView))
        case ID.clipList:
            item.view = makeClipList()
        case ID.dockPage:
            item.view = makeDock(maxWidth: nil)
        case ID.banner:
            let banner = BannerView()
            banner.widthAnchor.constraint(equalToConstant: 940).isActive = true
            banner.heightAnchor.constraint(equalToConstant: 30).isActive = true
            item.view = banner
        case ID.shelf:
            item.view = makeShelfList()
        case ID.airDrop:
            let button = NSButton(title: "", target: self, action: #selector(airDropAll))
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
            guard let widget = Widget.allCases.first(where: { ID.widget($0) == identifier })
            else { return nil }
            item.view = makeView(widget)
        }
        return item
    }

    private func makeView(_ widget: Widget) -> NSView {
        switch widget {
        case .media: return mediaView
        case .previous: return iconButton(Icons.previous, #selector(previousTrack))
        case .next: return iconButton(Icons.next, #selector(nextTrack))
        case .timer: return timerButton
        case .memory: return memoryButton
        case .clips: return iconButton(Icons.clips, #selector(openClips))
        case .apps: return iconButton(Icons.apps, #selector(openDock))
        case .dock: return makeDock(maxWidth: Widget.dock.width)
        case .banner: return iconButton(Icons.banner, #selector(openBanner))
        case .shelf: return shelfButton
        case .battery: return batteryButton
        case .awake: return awakeButton
        case .calendar: return calendarButton
        case .weather: return weatherButton
        case .status:
            let view = StatusView()
            statusView = view
            return view
        case .controls:
            let stack = NSStackView(views: [
                LevelButton(.brightness, target: self, action: #selector(openSlider(_:))),
                LevelButton(.volume, target: self, action: #selector(openSlider(_:))),
            ])
            stack.spacing = 8
            return stack
        }
    }

    private func makeDock(maxWidth: CGFloat?) -> NSView {
        let view = DockView(maxWidth: maxWidth)
        dockView = view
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

    private func iconButton(_ icon: Icon, _ action: Selector) -> NSButton {
        let button = NSButton(title: "", target: self, action: action)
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
            let button = NSButton(title: title, target: self, action: #selector(copyClip(_:)))
            button.tag = index
            return button
        }
        return scrolling(buttons)
    }

    // MARK: Opening and closing

    @objc private func openIsland() {
        if let pageBar { SystemTouchBar.dismiss(pageBar) }
        pageBar = nil
        dockView?.reload()
        SystemTouchBar.present(mainBar, fullWidth: Prefs.shared.fullWidth)
    }

    /// Brings the Control Strip button back whenever the island or a page closes.
    private func watchVisibility(of bar: NSTouchBar) -> NSKeyValueObservation {
        bar.observe(\.isVisible) { [weak self] _, _ in
            DispatchQueue.main.async {
                guard let self, !self.mainBar.isVisible, self.pageBar?.isVisible != true
                else { return }
                SystemTouchBar.showInControlStrip()
            }
        }
    }

    private func openPage(_ items: [NSTouchBarItem.Identifier], fullWidth: Bool = false) {
        pageItems = items
        let bar = NSTouchBar()
        bar.delegate = self
        bar.defaultItemIdentifiers = [ID.back] + items
        SystemTouchBar.dismiss(pageBar ?? mainBar)
        pageBar = bar
        pageVisibility = watchVisibility(of: bar)
        SystemTouchBar.present(bar, fullWidth: fullWidth || Prefs.shared.fullWidth)
    }

    @objc private func closePage() { openIsland() }
    @objc private func openClips() { openPage([ID.clipList]) }
    @objc private func openDock() { openPage([ID.dockPage]) }
    @objc private func openBanner() { openPage([ID.banner], fullWidth: true) }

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
        if pageBar?.isVisible == true, pageItems.contains(ID.shelf) { openShelf() }
    }

    private func makeShelfList() -> NSView {
        let items = Shelf.shared.items
        if items.isEmpty {
            return NSTextField(labelWithString: "Drag files to the top of the screen to park them here")
        }
        return scrolling(items.enumerated().map { index, item in
            let name = item.name.count > 20 ? String(item.name.prefix(19)) + "…" : item.name
            let button = NSButton(title: name, target: self, action: #selector(airDropOne(_:)))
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
        updateCalendarLabel()
        updateWeatherLabel()
        openPage([ID.scroll])
    }

    // MARK: Refresh

    @objc private func refresh() {
        memory = MemoryStatus.read()
        let text = Prefs.shared.showSwap && memory.swapGB >= 0.1
            ? String(format: "%.1f GB +%.1f swap", memory.usedGB, memory.swapGB)
            : String(format: "%.1f GB", memory.usedGB)
        Icons.memory.show(on: memoryButton, text: text)
        memoryButton.bezelColor = memory.color.blended(withFraction: 0.45, of: .black)
        updateTray()
        checkClipboard()
        // These only cost anything while they are on the Touch Bar.
        if let statusView, statusView.window != nil { statusView.update() }
        if let dockView, dockView.window != nil { dockView.updateBadges() }
        if weatherButton.window != nil { updateWeatherLabel() }
    }

    private func updateTray() {
        if let end = powerFlashEnd, end > Date(), let battery {
            let color: NSColor = battery.isPluggedIn ? .systemGreen
                : battery.percent <= lowBatteryPercent ? .systemRed : .darkGray
            showTray(battery.isPluggedIn ? Icons.pluggedIn : Icons.unplugged,
                     text: "\(battery.percent)%", color: color)
        } else if let end = focusEnd {
            showTray(Icons.focusTray, text: clock(until: end), color: .systemIndigo)
        } else {
            showTray(NowPlaying.shared.isPlaying ? Icons.playingTray : Icons.idle,
                     color: memory.pressure > 1 ? memory.color : nil)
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
            screenIsland.show(.init(symbol: "music.note", text: music.line, color: .white))
        } else {
            screenIsland.update()
        }
    }

    @objc private func previousTrack() { NowPlaying.shared.previous() }
    @objc private func nextTrack() { NowPlaying.shared.next() }

    // MARK: Brightness and volume

    @objc private func openSlider(_ sender: LevelButton) {
        openPage(sender.kind == .brightness ? [ID.brightness] : [ID.mute, ID.volume])
    }

    @objc private func brightnessSlid(_ slider: NSSlider) {
        LevelButton.set(.brightness, slider.floatValue)
    }

    @objc private func volumeSlid(_ slider: NSSlider) { LevelButton.set(.volume, slider.floatValue) }

    @objc private func toggleMute(_ button: NSButton) {
        Volume.isMuted.toggle()
        (Volume.isMuted ? Icons.muted : Icons.unmuted).show(on: button)
    }

    // MARK: Weather

    private func updateWeatherLabel() {
        let place = Prefs.shared.slots.first { $0.widget == .weather }?.place
        guard place != .off else { return }
        let weather = Weather.shared
        weather.updateIfNeeded { [weak self] in self?.updateWeatherLabel() }
        let text = Prefs.shared.city.isEmpty ? "Choose city" : weather.temperature.map { "\($0)°" } ?? "–°"
        Icons.weather(weather.symbol).show(on: weatherButton, text: text)
    }

    @objc private func openWeather() {
        if Prefs.shared.city.isEmpty { SettingsWindow.show(); return }
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.weather") {
            NSWorkspace.shared.openApplication(at: url, configuration: .init(), completionHandler: nil)
        }
    }

    // MARK: Focus timer

    @objc private func toggleFocus() {
        if focusEnd == nil {
            focusEnd = Date().addingTimeInterval(TimeInterval(Prefs.shared.focusMinutes * 60))
            let timer = Timer(timeInterval: 1, target: self, selector: #selector(focusTick),
                              userInfo: nil, repeats: true)
            timer.tolerance = 0.1
            RunLoop.main.add(timer, forMode: .common)
            focusTicker = timer
        } else {
            stopFocus()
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
            screenIsland.show(.init(symbol: "checkmark.circle.fill",
                                    text: "Focus done. Take a break", color: .green))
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
        timerButton.bezelColor = focusEnd == nil ? nil : .systemIndigo
    }

    private func clock(until end: Date) -> String {
        let seconds = max(0, Int(end.timeIntervalSinceNow.rounded(.up)))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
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
            screenIsland.show(.init(
                symbol: battery.isPluggedIn ? "bolt.fill" : becameLow ? "battery.25" : "battery.75",
                text: (battery.isPluggedIn ? "Charging " : becameLow ? "Low battery " : "On battery ")
                    + "\(battery.percent)%",
                color: battery.isPluggedIn ? .green : becameLow ? .red : .white))
            updateTray()                 // the regular refresh puts the usual icon back
        }
    }

    private func updateBatteryLabel() {
        guard let battery else {
            Icons.batteryLevels[0].show(on: batteryButton, text: "No battery")
            return
        }
        Icons.battery(battery)
            .show(on: batteryButton, text: "\(battery.percent)%")
        let isLow = !battery.isPluggedIn && battery.percent <= lowBatteryPercent
        batteryButton.bezelColor = isLow ? .systemRed : nil
    }

    @objc private func openBatterySettings() {
        openSettings("com.apple.Battery-Settings.extension")
    }

    // MARK: Keep awake

    @objc private func toggleAwake() {
        if let assertion = awakeAssertion {
            IOPMAssertionRelease(assertion)
            awakeAssertion = nil
        } else {
            // macOS drops this by itself if TouchIsland quits.
            var assertion = IOPMAssertionID(0)
            let result = IOPMAssertionCreateWithName(
                kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
                IOPMAssertionLevel(kIOPMAssertionLevelOn),
                "TouchIsland keep awake" as CFString, &assertion)
            if result == kIOReturnSuccess { awakeAssertion = assertion }
        }
        updateAwakeLabel()
    }

    private func updateAwakeLabel() {
        let isOn = awakeAssertion != nil
        Live.shared.isAwake = isOn
        (isOn ? Icons.awakeOn : Icons.awakeOff)
            .show(on: awakeButton, text: isOn ? "Awake on" : "Awake off")
        awakeButton.bezelColor = isOn ? .systemIndigo : nil
    }

    // MARK: Calendar

    private var canReadCalendar: Bool {
        let status = EKEventStore.authorizationStatus(for: .event)
        if #available(macOS 14.0, *) { return status == .fullAccess }
        return status == .authorized
    }

    /// Reads the calendar only when the page opens.
    private func updateCalendarLabel() {
        guard canReadCalendar else {
            Icons.calendar.show(on: calendarButton, text: "Show next event")
            return
        }
        let now = Date()
        let search = eventStore.predicateForEvents(
            withStart: now, end: now.addingTimeInterval(24 * 60 * 60), calendars: nil)
        let event = eventStore.events(matching: search)
            .filter { !$0.isAllDay && $0.startDate > now }
            .min { $0.startDate < $1.startDate }
        let text = event.map {
            $0.startDate.formatted(date: .omitted, time: .shortened) + " " + ($0.title ?? "Event")
        }
        Icons.calendar.show(on: calendarButton, text: text ?? "No events in 24h")
        Live.shared.nextEvent = text
    }

    @objc private func calendarTapped() {
        if canReadCalendar {
            NSWorkspace.shared.openApplication(
                at: URL(fileURLWithPath: "/System/Applications/Calendar.app"),
                configuration: NSWorkspace.OpenConfiguration(), completionHandler: nil)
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
        for isDown in [true, false] {
            CGEvent(keyboardEventSource: nil, virtualKey: 53, keyDown: isDown)?
                .post(tap: .cghidEventTap)
        }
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
