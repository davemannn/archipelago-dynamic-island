// TouchIsland: a live island for the MacBook Pro Touch Bar.
// Personal use only: relies on private Apple APIs to show outside the active app.
import AppKit
import ApplicationServices
import EventKit
import IOKit.ps
import IOKit.pwr_mgt
import ServiceManagement

// MARK: - Settings you can change

let focusMinutes = 25
let refreshSeconds: TimeInterval = 2
let maxClips = 6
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

    static func present(_ bar: NSTouchBar) {
        if let symbol = dlsym(dfr, "DFRSystemModalShowsCloseBoxWhenFrontMost") {
            typealias ShowCloseBox = @convention(c) (Bool) -> Void
            unsafeBitCast(symbol, to: ShowCloseBox.self)(true)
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

    init(_ symbol: String, fallback: String, label: String, size: CGFloat = 15) {
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)?
            .withSymbolConfiguration(.init(pointSize: size, weight: .regular))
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
    static let next = Icon("forward.fill", fallback: "⏭", label: "Next track")
    static let focus = Icon("timer", fallback: "Focus", label: "Start focus timer")
    static let stop = Icon("stop.fill", fallback: "■", label: "Stop focus timer")
    static let memory = Icon("memorychip", fallback: "", label: "Memory used")
    static let clips = Icon("doc.on.clipboard", fallback: "Clips", label: "Clipboard history")
    static let more = Icon("ellipsis", fallback: "⋯", label: "Battery, keep awake and calendar")
    static let back = Icon("chevron.left", fallback: "‹ Back", label: "Back")

    static let charging = Icon("battery.100.bolt", fallback: "⚡︎", label: "Battery, plugged in")
    static let batteryLevels = [0, 25, 50, 75, 100].map {
        Icon("battery.\($0)", fallback: "Battery", label: "Battery")
    }
    static let awakeOff = Icon("cup.and.saucer", fallback: "", label: "Keep the Mac awake")
    static let awakeOn = Icon("cup.and.saucer.fill", fallback: "", label: "Stop keeping the Mac awake")
    static let calendar = Icon("calendar", fallback: "", label: "Next event")
}

// MARK: - App

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSTouchBarDelegate {

    private enum ID {
        static let esc = NSTouchBarItem.Identifier("local.touchisland.esc")
        static let media = NSTouchBarItem.Identifier("local.touchisland.media")
        static let next = NSTouchBarItem.Identifier("local.touchisland.next")
        static let timer = NSTouchBarItem.Identifier("local.touchisland.timer")
        static let memory = NSTouchBarItem.Identifier("local.touchisland.memory")
        static let clips = NSTouchBarItem.Identifier("local.touchisland.clips")
        static let back = NSTouchBarItem.Identifier("local.touchisland.back")
        static let clipList = NSTouchBarItem.Identifier("local.touchisland.cliplist")
        static let more = NSTouchBarItem.Identifier("local.touchisland.more")
        static let battery = NSTouchBarItem.Identifier("local.touchisland.battery")
        static let awake = NSTouchBarItem.Identifier("local.touchisland.awake")
        static let calendar = NSTouchBarItem.Identifier("local.touchisland.calendar")
    }

    private var statusItem: NSStatusItem!
    private var loginItem: NSMenuItem!
    private var trayItem: NSCustomTouchBarItem!
    private let mainBar = NSTouchBar()
    private var pageBar: NSTouchBar?     // the clipboard or "more" page, when one is open
    private var visibility: [NSKeyValueObservation] = []

    private let trayButton = NSButton(title: "", target: nil, action: nil)
    private let mediaButton = NSButton(title: "", target: nil, action: nil)
    private let timerButton = NSButton(title: "", target: nil, action: nil)
    private let memoryButton = NSButton(title: "RAM", target: nil, action: nil)
    private let batteryButton = NSButton(title: "", target: nil, action: nil)
    private let awakeButton = NSButton(title: "", target: nil, action: nil)
    private let calendarButton = NSButton(title: "", target: nil, action: nil)

    private var memory = MemoryStatus()
    private var player: String?          // "Music" or "Spotify"
    private var isPlaying = false
    private var focusEnd: Date?
    private var ticker: Timer?
    private var focusTicker: Timer?
    private var clips: [String] = []     // memory only, never written to disk
    private var clipboardCount = NSPasteboard.general.changeCount
    private var battery = BatteryStatus.read()
    private var powerFlashEnd: Date?     // the Control Strip shows the battery until then
    private var awakeAssertion: IOPMAssertionID?
    private lazy var eventStore = EKEventStore()

    // MARK: Start-up

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildMenu()
        wire(trayButton, #selector(openIsland))
        wire(mediaButton, #selector(playPause))
        wire(timerButton, #selector(toggleFocus))
        wire(memoryButton, #selector(openActivityMonitor))
        wire(batteryButton, #selector(openBatterySettings))
        wire(awakeButton, #selector(toggleAwake))
        wire(calendarButton, #selector(calendarTapped))
        mediaButton.lineBreakMode = .byTruncatingTail
        mediaButton.widthAnchor.constraint(equalToConstant: 170).isActive = true
        calendarButton.lineBreakMode = .byTruncatingTail
        calendarButton.widthAnchor.constraint(lessThanOrEqualToConstant: 280).isActive = true
        trayButton.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        trayButton.wantsLayer = true
        trayButton.layer?.cornerRadius = 6
        Icons.noMusic.show(on: mediaButton, text: "Nothing playing")

        watchVisibility(of: mainBar)
        mainBar.delegate = self
        mainBar.defaultItemIdentifiers = [
            ID.esc, ID.media, ID.next, ID.timer, ID.memory, ID.clips, ID.more,
        ]

        trayItem = NSCustomTouchBarItem(identifier: SystemTouchBar.trayID)
        trayItem.view = trayButton
        if !SystemTouchBar.addToControlStrip(trayItem) {
            alert("The Touch Bar could not be reached",
                  "This version of macOS doesn't offer the private calls TouchIsland uses.")
        }

        let center = DistributedNotificationCenter.default()
        center.addObserver(self, selector: #selector(musicChanged(_:)),
                           name: Notification.Name("com.apple.Music.playerInfo"), object: nil)
        center.addObserver(self, selector: #selector(spotifyChanged(_:)),
                           name: Notification.Name("com.spotify.client.PlaybackStateChanged"),
                           object: nil)

        let timer = Timer(timeInterval: refreshSeconds, target: self,
                          selector: #selector(refresh), userInfo: nil, repeats: true)
        timer.tolerance = 0.5            // lets macOS batch wake-ups and save battery
        RunLoop.main.add(timer, forMode: .common)
        ticker = timer
        updateTimerLabel()
        updateBatteryLabel()
        updateAwakeLabel()
        watchPower()
        refresh()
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
        menu.addItem(withTitle: "Clear clipboard history", action: #selector(clearClips),
                     keyEquivalent: "").target = self
        loginItem = menu.addItem(withTitle: "Open at login", action: #selector(toggleLogin),
                                 keyEquivalent: "")
        loginItem.target = self
        loginItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit TouchIsland",
                     action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem.menu = menu
    }

    // MARK: Touch Bar contents

    func touchBar(_ touchBar: NSTouchBar,
                  makeItemForIdentifier identifier: NSTouchBarItem.Identifier) -> NSTouchBarItem? {
        let item = NSCustomTouchBarItem(identifier: identifier)
        switch identifier {
        case ID.esc:
            let button = NSButton(title: "esc", target: self, action: #selector(sendEscape))
            button.widthAnchor.constraint(equalToConstant: 48).isActive = true
            button.setAccessibilityLabel("Escape")
            item.view = button
        case ID.media:
            item.view = mediaButton
        case ID.next:
            item.view = iconButton(Icons.next, #selector(nextTrack))
        case ID.timer:
            item.view = timerButton
        case ID.memory:
            item.view = memoryButton
        case ID.clips:
            item.view = iconButton(Icons.clips, #selector(openClips))
        case ID.back:
            item.view = iconButton(Icons.back, #selector(closePage))
        case ID.clipList:
            item.view = makeClipList()
        case ID.more:
            item.view = iconButton(Icons.more, #selector(openMore))
        case ID.battery:
            item.view = batteryButton
        case ID.awake:
            item.view = awakeButton
        case ID.calendar:
            item.view = calendarButton
        default:
            return nil
        }
        return item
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
        let stack = NSStackView(views: buttons)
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

    @objc private func openIsland() {
        if let pageBar { SystemTouchBar.dismiss(pageBar) }
        pageBar = nil
        SystemTouchBar.present(mainBar)
    }

    /// Brings the Control Strip button back whenever the island or a page closes.
    private func watchVisibility(of bar: NSTouchBar) {
        visibility.append(bar.observe(\.isVisible) { [weak self] _, _ in
            DispatchQueue.main.async {
                guard let self, !self.mainBar.isVisible, self.pageBar?.isVisible != true
                else { return }
                SystemTouchBar.showInControlStrip()
            }
        })
    }

    private func openPage(_ items: [NSTouchBarItem.Identifier]) {
        let bar = NSTouchBar()
        bar.delegate = self
        bar.defaultItemIdentifiers = [ID.back] + items
        pageBar = bar
        visibility.removeLast(visibility.count - 1)   // drop the previous page, keep mainBar
        watchVisibility(of: bar)
        SystemTouchBar.dismiss(mainBar)
        SystemTouchBar.present(bar)
    }

    @objc private func closePage() { openIsland() }

    // MARK: Refresh

    @objc private func refresh() {
        memory = MemoryStatus.read()
        let text = memory.swapGB >= 0.1
            ? String(format: "%.1f GB +%.1f swap", memory.usedGB, memory.swapGB)
            : String(format: "%.1f GB", memory.usedGB)
        Icons.memory.show(on: memoryButton, text: text)
        memoryButton.bezelColor = memory.color.blended(withFraction: 0.45, of: .black)
        updateTray()
        checkClipboard()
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
            showTray(isPlaying ? Icons.playingTray : Icons.idle,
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

    @objc private func musicChanged(_ note: Notification) { trackChanged(note, from: "Music") }
    @objc private func spotifyChanged(_ note: Notification) { trackChanged(note, from: "Spotify") }

    private func trackChanged(_ note: Notification, from app: String) {
        let state = note.userInfo?["Player State"] as? String ?? "Stopped"
        // Ignore one player pausing while the other one is playing.
        if state != "Playing", isPlaying, player != app { return }
        isPlaying = state == "Playing"
        if state == "Stopped" {
            player = nil
            Icons.noMusic.show(on: mediaButton, text: "Nothing playing")
        } else {
            player = app
            let name = note.userInfo?["Name"] as? String ?? "Unknown track"
            let artist = note.userInfo?["Artist"] as? String ?? ""
            let text = artist.isEmpty ? name : "\(name) · \(artist)"
            (isPlaying ? Icons.pause : Icons.play).show(on: mediaButton, text: text)
        }
        updateTray()
    }

    @objc private func playPause() { tellPlayer("playpause") }
    @objc private func nextTrack() { tellPlayer("next track") }

    private func tellPlayer(_ command: String) {
        guard let player else { return }
        var error: NSDictionary?
        NSAppleScript(source: "tell application \"\(player)\" to \(command)")?
            .executeAndReturnError(&error)
        if let error { NSLog("TouchIsland: %@", error) }
    }

    // MARK: Focus timer

    @objc private func toggleFocus() {
        if focusEnd == nil {
            focusEnd = Date().addingTimeInterval(TimeInterval(focusMinutes * 60))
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
            Icons.focus.show(on: timerButton, text: "\(focusMinutes)m")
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
        if clips.count > maxClips { clips.removeLast() }
    }

    @objc private func openClips() { openPage([ID.clipList]) }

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
            updateTray()                 // the regular refresh puts the usual icon back
        }
    }

    private func updateBatteryLabel() {
        guard let battery else {
            Icons.batteryLevels[0].show(on: batteryButton, text: "No battery")
            return
        }
        let level = min(4, max(0, (battery.percent + 12) / 25))
        (battery.isPluggedIn ? Icons.charging : Icons.batteryLevels[level])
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

    @objc private func openMore() {
        updateCalendarLabel()
        openPage([ID.battery, ID.awake, ID.calendar])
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

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            alert("Could not change the login setting", error.localizedDescription)
        }
        loginItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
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
