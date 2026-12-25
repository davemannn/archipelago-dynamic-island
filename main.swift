// TouchIsland: a live island for the MacBook Pro Touch Bar.
// Personal use only: relies on private Apple APIs to show outside the active app.
import AppKit
import ApplicationServices
import ServiceManagement

// MARK: - Settings you can change

let focusMinutes = 25
let refreshSeconds: TimeInterval = 2
let maxClips = 6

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
        guard let (selector, imp) = implementation(NSTouchBarItem.self, "addSystemTrayItem:"),
              let symbol = dlsym(dfr, "DFRElementSetControlStripPresenceForIdentifier")
        else { return false }
        typealias Add = @convention(c) (AnyClass, Selector, NSTouchBarItem) -> Void
        unsafeBitCast(imp, to: Add.self)(NSTouchBarItem.self, selector, item)
        typealias SetPresence = @convention(c) (NSString, Bool) -> Void
        unsafeBitCast(symbol, to: SetPresence.self)(item.identifier.rawValue as NSString, true)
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
    }

    private var statusItem: NSStatusItem!
    private var loginItem: NSMenuItem!
    private var trayItem: NSCustomTouchBarItem!
    private let mainBar = NSTouchBar()
    private var clipsBar: NSTouchBar?

    private let trayButton = NSButton(title: "◉", target: nil, action: nil)
    private let mediaButton = NSButton(title: "♪ Nothing playing", target: nil, action: nil)
    private let timerButton = NSButton(title: "", target: nil, action: nil)
    private let memoryButton = NSButton(title: "RAM", target: nil, action: nil)

    private var memory = MemoryStatus()
    private var player: String?          // "Music" or "Spotify"
    private var isPlaying = false
    private var focusEnd: Date?
    private var ticker: Timer?
    private var focusTicker: Timer?
    private var clips: [String] = []     // memory only, never written to disk
    private var clipboardCount = NSPasteboard.general.changeCount

    // MARK: Start-up

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildMenu()
        wire(trayButton, #selector(openIsland))
        wire(mediaButton, #selector(playPause))
        wire(timerButton, #selector(toggleFocus))
        wire(memoryButton, #selector(openActivityMonitor))
        mediaButton.lineBreakMode = .byTruncatingTail
        mediaButton.widthAnchor.constraint(equalToConstant: 200).isActive = true

        mainBar.delegate = self
        mainBar.defaultItemIdentifiers = [
            ID.esc, ID.media, ID.next, ID.timer, ID.memory, ID.clips,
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
        refresh()
    }

    private func wire(_ button: NSButton, _ action: Selector) {
        button.target = self
        button.action = action
    }

    private func buildMenu() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.title = "◉"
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
            item.view = NSButton(title: "esc", target: self, action: #selector(sendEscape))
        case ID.media:
            item.view = mediaButton
        case ID.next:
            item.view = NSButton(title: "⏭", target: self, action: #selector(nextTrack))
        case ID.timer:
            item.view = timerButton
        case ID.memory:
            item.view = memoryButton
        case ID.clips:
            item.view = NSButton(title: "Clips", target: self, action: #selector(openClips))
        case ID.back:
            item.view = NSButton(title: "‹ Back", target: self, action: #selector(closeClips))
        case ID.clipList:
            item.view = makeClipList()
        default:
            return nil
        }
        return item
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
        stack.translatesAutoresizingMaskIntoConstraints = true
        stack.spacing = 8
        stack.frame = NSRect(origin: .zero, size: stack.fittingSize)
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 560, height: 30))
        scroll.documentView = stack
        return scroll
    }

    @objc private func openIsland() { SystemTouchBar.present(mainBar) }

    // MARK: Refresh

    @objc private func refresh() {
        memory = MemoryStatus.read()
        memoryButton.title = memory.swapGB >= 0.1
            ? String(format: "%.1f GB +%.1f swap", memory.usedGB, memory.swapGB)
            : String(format: "%.1f GB", memory.usedGB)
        memoryButton.bezelColor = memory.color.blended(withFraction: 0.45, of: .black)
        updateTray()
        checkClipboard()
    }

    private func updateTray() {
        if let end = focusEnd {
            trayButton.title = clock(until: end)
            trayButton.bezelColor = .systemIndigo
        } else {
            trayButton.title = isPlaying ? "♪" : "◉"
            trayButton.bezelColor = memory.pressure > 1 ? memory.color : nil
        }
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
            mediaButton.title = "♪ Nothing playing"
        } else {
            player = app
            let name = note.userInfo?["Name"] as? String ?? "Unknown track"
            let artist = note.userInfo?["Artist"] as? String ?? ""
            let text = artist.isEmpty ? name : "\(name) · \(artist)"
            mediaButton.title = (isPlaying ? "❚❚ " : "▶ ") + text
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
            timerButton.title = "Done! Take a break"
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
        timerButton.title = focusEnd.map { "■ " + clock(until: $0) } ?? "Focus \(focusMinutes)m"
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

    @objc private func openClips() {
        let bar = NSTouchBar()
        bar.delegate = self
        bar.defaultItemIdentifiers = [ID.back, ID.clipList]
        clipsBar = bar
        SystemTouchBar.dismiss(mainBar)
        SystemTouchBar.present(bar)
    }

    @objc private func closeClips() {
        if let clipsBar { SystemTouchBar.dismiss(clipsBar) }
        clipsBar = nil
        openIsland()
    }

    @objc private func copyClip(_ sender: NSButton) {
        guard clips.indices.contains(sender.tag) else { return }
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(clips[sender.tag], forType: .string)
        closeClips()
    }

    @objc private func clearClips() { clips.removeAll() }

    // MARK: Other actions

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
