// The island at the top of the screen. It rests small, and opens when the pointer reaches it.
import AppKit
import Combine
import SwiftUI

/// What the rest of the app tells the island.
@MainActor
final class Live: ObservableObject {
    static let shared = Live()
    struct Notice: Equatable { let symbol: String; let text: String; let color: Color? }

    @Published var focusEnd: Date?
    @Published var battery: BatteryStatus?
    @Published var isAwake = false
    @Published var nextEvent: String?
    @Published var notice: Notice?
    @Published var clips: [String] = []      // in memory only, like the list it comes from
    @Published var outputSymbol = "hifispeaker.fill"
    @Published var meeting: Meeting?         // the next one with a link
    struct Message: Identifiable { let id = UUID(); let notice: Notice; let date = Date() }
    @Published var messages: [Message] = []  // the last few, newest first, in memory only

    // Set by the app delegate.
    var toggleFocus: () -> Void = {}
    var toggleAwake: () -> Void = {}
    var openCalendar: () -> Void = {}
    var openSettings: () -> Void = {}
    var previewSaver: () -> Void = {}
    var willOpen: () -> Void = {}
    var openIslandSettings: () -> Void = {}
    var openPage: (IslandPage) -> Void = { _ in }
    var copyClip: (String) -> Void = { _ in }
    var forgetClip: (String) -> Void = { _ in }
    var useOutput: (SoundOutput) -> Void = { _ in }
    /// The same as tapping or holding the button on the Touch Bar.
    var perform: (Widget) -> Void = { _ in }
    var choices: (Widget) -> HoldContent? = { _ in nil }
    var notify: (_ symbol: String, _ text: String, _ color: Color?) -> Void = { _, _, _ in }
    /// Urgent ones also show over a full-screen video. The others wait, or are left out if they aren't worth keeping.
    var tell: (_ notice: Notice, _ isUrgent: Bool, _ isKept: Bool, _ page: IslandPage?) -> Void = { _, _, _, _ in }
}

@MainActor
final class IslandModel: ObservableObject {
    @Published var isOpen = false
    @Published var size = CGSize(width: 90, height: 5)
    @Published var page = IslandPage.home
    var showsShelf: Bool {
        get { page == .shelf }
        set { page = newValue ? .shelf : .home }
    }
    func show(_ page: IslandPage) { withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) { self.page = page } }
    @Published var isOfferingDrop = false    // a file is being dragged somewhere
    @Published var isSettled = false         // open, and done moving
    @Published var isDropTarget = false      // and it is over the island now
    @Published var isOverAirDrop = false     // on its right end, which sends the file instead
    @Published var notch: CGSize?            // of the screen it is on, if that has one
    static let content = CGSize(width: 500, height: 166)

    /// Below a notch, everything moves down so the camera hides nothing.
    var topInset: CGFloat { notch.map { $0.height - 6 } ?? 0 }
    var openSize: CGSize {
        CGSize(width: max(Self.content.width, (notch?.width ?? 0) + 160), height: Self.content.height + topInset)
    }

    /// The size while closed.
    var restingSize: CGSize {
        let live = Live.shared, isPlaying = NowPlaying.shared.player != nil, hasTimer = live.focusEnd != nil
        let hasWords = isPlaying && Lyrics.shared.state == .found
        let slots = [Prefs.shared.closedLeft, Prefs.shared.closedRight].filter { $0 != .none }
        if let notch {
            // Messages go under the notch. Small things sit on both sides of it.
            if isOfferingDrop { return CGSize(width: max(260, notch.width + 60), height: notch.height + 34) }
            if live.notice != nil { return CGSize(width: max(320, notch.width + 100), height: notch.height + 28) }
            if hasWords { return CGSize(width: notch.width + 160, height: notch.height + 26) }      // too long for beside it
            if !isPlaying, !hasTimer, let widest = slots.map(\.width).max() { return CGSize(width: notch.width + (widest + 26) * 2, height: notch.height) }
            if isPlaying && Prefs.shared.screenSong { return CGSize(width: notch.width + 300, height: notch.height) }
            let side: CGFloat = hasTimer ? (isPlaying && Prefs.shared.showBars ? 92 : 68) : isPlaying ? 42 : 0
            return CGSize(width: notch.width + side * 2, height: notch.height)
        }
        if isOfferingDrop { return CGSize(width: 260, height: 34) }
        let height = ScreenIsland.menuBarHeight
        if live.notice != nil { return CGSize(width: 300, height: height) }
        if hasWords { return CGSize(width: 420, height: height) }
        if isPlaying && Prefs.shared.screenSong { return CGSize(width: 320, height: height) }
        if isPlaying || hasTimer { return CGSize(width: hasTimer ? 220 : 190, height: height) }
        if !slots.isEmpty { return CGSize(width: slots.reduce(32) { $0 + $1.width } + (slots.count > 1 ? 24 : 0), height: height) }
        return CGSize(width: 90, height: 5)
    }

    static let opening = Animation.spring(response: 0.28, dampingFraction: 0.84)
    static let closing = Animation.spring(response: 0.22, dampingFraction: 1)
    private var settle: DispatchWorkItem?

    /// Opens or closes, then starts the banner and the slower work once everything is in place.
    func animate(open: Bool, size: CGSize, then done: @escaping () -> Void = {}) {
        settle?.cancel()
        isSettled = false
        withAnimation(open ? Self.opening : Self.closing) {
            isOpen = open
            self.size = size
        }
        guard open else { return }
        let work = DispatchWorkItem { [weak self] in
            withAnimation(.easeOut(duration: 0.25)) { self?.isSettled = true }
            done()
        }
        settle = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.42, execute: work)
    }

    let isPreview: Bool
    init(isPreview: Bool = false) { self.isPreview = isPreview }
}

// MARK: - Window

@MainActor
final class ScreenIsland {
    private final class Panel: NSPanel {
        /// Only for the pages with something to type in. The app you were in stays the active one.
        var takesKeys = false
        var leave: () -> Void = {}
        override var canBecomeKey: Bool { takesKeys }
        override func cancelOperation(_ sender: Any?) { leave() }
        override func resignKey() { super.resignKey(); if takesKeys { leave() } }
        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            if event.modifierFlags.intersection([.command, .control, .option, .shift]) == .command {
                let actions: [String: Selector] = ["x": #selector(NSText.cut(_:)), "c": #selector(NSText.copy(_:)), "v": #selector(NSText.paste(_:)),
                                                   "a": #selector(NSText.selectAll(_:)), "z": Selector(("undo:"))]
                if let action = actions[event.charactersIgnoringModifiers ?? ""], NSApp.sendAction(action, to: nil, from: self) { return true }
            }
            return super.performKeyEquivalent(with: event)
        }
        override func constrainFrameRect(_ rect: NSRect, to screen: NSScreen?) -> NSRect { rect }
    }

    private final class Host: NSHostingView<IslandView> {
        var pointerMoved: () -> Void = {}
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            for area in trackingAreas where area.owner === self && area.userInfo?["island"] != nil {
                removeTrackingArea(area)
            }
            addTrackingArea(NSTrackingArea(
                rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                owner: self, userInfo: ["island": true]))
        }
        // Files dropped anywhere on the island.
        var dragOver: (Bool) -> Void = { _ in }
        var dragMoved: (NSPoint) -> Void = { _ in }
        var dropped: ([URL]) -> Void = { _ in }
        private func accepts(_ info: NSDraggingInfo) -> Bool {
            Prefs.shared.shelf && info.draggingSource == nil
                && info.draggingPasteboard.canReadObject(forClasses: [NSURL.self],
                                                         options: [.urlReadingFileURLsOnly: true])
        }
        override func draggingEntered(_ info: NSDraggingInfo) -> NSDragOperation {
            guard accepts(info) else { return [] }
            dragOver(true)
            return .copy
        }
        override func draggingUpdated(_ info: NSDraggingInfo) -> NSDragOperation {
            guard accepts(info) else { return [] }
            dragMoved(convert(info.draggingLocation, from: nil))
            return .copy
        }
        override func draggingExited(_ info: NSDraggingInfo?) { dragOver(false) }
        override func prepareForDragOperation(_ info: NSDraggingInfo) -> Bool { accepts(info) }
        override func performDragOperation(_ info: NSDraggingInfo) -> Bool {
            dragMoved(convert(info.draggingLocation, from: nil))
            let urls = info.draggingPasteboard.readObjects(
                forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
            dropped(urls)
            return !urls.isEmpty
        }
        override func mouseEntered(with event: NSEvent) { super.mouseEntered(with: event); pointerMoved() }
        override func mouseExited(with event: NSEvent) { super.mouseExited(with: event); pointerMoved() }
    }

    let model = IslandModel()
    private var panel: Panel?
    private var hoverCheck: DispatchWorkItem?
    private var shrink: DispatchWorkItem?
    private var shrinkTarget = CGSize.zero
    private var noticeEnd: DispatchWorkItem?
    private var openCheck: Timer?
    private var staysUntil = Date.distantPast
    private var isFullScreen = false
    private var isMenuOpen = false           // a right-click menu may reach outside the island
    private lazy var glow = IslandGlow(model)
    private var isUrgent = false             // the message shows even over a full-screen app
    private var noticePage: IslandPage?      // what opens when you go to the message
    private var missed: [(notice: Live.Notice, page: IslandPage?)] = []
    private var pageWatch: AnyCancellable?
    private var isTyping: Bool { panel?.takesKeys == true && panel?.isKeyWindow == true }

    init() {
        pageWatch = model.$page.combineLatest(model.$isOpen).receive(on: DispatchQueue.main).sink { [weak self] _ in
            MainActor.assumeIsolated { self?.followPage() }
        }
        for (name, isOpen) in [(NSMenu.didBeginTrackingNotification, true), (NSMenu.didEndTrackingNotification, false)] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.isMenuOpen = isOpen }
            }
        }
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didActivateApplicationNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.checkFullScreen() }
            }
        }
    }

    /// Follows the settings and whatever is happening. Safe to call often.
    func update() {
        let prefs = Prefs.shared
        guard prefs.screenIsland else {
            panel?.orderOut(nil)
            panel = nil
            glow.hide()
            return
        }
        if FullVisualizer.shared.isOpen && !isUrgent {    // nothing on top of that
            panel?.orderOut(nil)
            glow.hide()
            return
        }
        let hasContent = NowPlaying.shared.player != nil || Live.shared.focusEnd != nil
            || Live.shared.notice != nil || model.isOfferingDrop
        isFullScreen = FullScreen.isOn(Self.screen)
        if !model.isOpen && ((!hasContent && !prefs.screenIdle) || (isFullScreen && !prefs.screenFullScreen && !isUrgent)) {
            panel?.orderOut(nil)
            glow.hide()
            return
        }
        defer { catchUp() }
        let notch = Self.notch(of: Self.screen)
        if model.notch != notch { model.notch = notch }
        let panel = self.panel ?? makePanel()
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        if prefs.screenFullScreen || isUrgent { panel.collectionBehavior.insert(.fullScreenAuxiliary) }
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + (FullVisualizer.shared.isOpen ? 5 : 3))
        panel.orderFrontRegardless()
        resize()
        glow.update(behind: panel, on: Self.screen)
    }

    /// Notices when the sound can't be heard, and breathes instead.
    func refreshGlow() { if let panel, panel.isVisible { glow.update(behind: panel, on: Self.screen) } }

    // MARK: Typing

    /// Takes the keyboard for the pages with a text field, and gives it back after them.
    private func followPage() {
        guard let panel else { return }
        let wanted = model.isOpen && (model.page == .maths || model.page == .todo)
        guard wanted != panel.takesKeys else { return }
        panel.takesKeys = wanted
        if wanted {
            panel.makeKey()
        } else if panel.isKeyWindow {
            // A window that leaves for a moment hands the keyboard back to the app in front.
            panel.orderOut(nil)
            panel.orderFrontRegardless()
        }
    }

    // MARK: Quiet

    /// Something fills the screen, and the user wants to be left alone meanwhile.
    private var isBusy: Bool { Prefs.shared.quiet && (FullVisualizer.shared.isOpen || FullScreen.isOn(Self.screen)) }

    /// The app's messages. The rest of the time they show at once.
    func tell(_ notice: Live.Notice, isUrgent: Bool = false, isKept: Bool = true, page: IslandPage? = nil) {
        if isKept { Live.shared.messages = Array(([Live.Message(notice: notice)] + Live.shared.messages).prefix(20)) }
        if !isUrgent, isBusy {
            if isKept { missed.append((notice, page)) }
        } else {
            show(notice, isUrgent: isUrgent, page: page)
        }
    }

    /// What came in while something filled the screen, as one message.
    private func catchUp() {
        guard !missed.isEmpty, Live.shared.notice == nil, !isBusy else { return }
        let waited = missed
        missed = []
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            if waited.count == 1 { self?.show(waited[0].notice, page: waited[0].page) } else {
                self?.show(.init(symbol: "bell.badge.fill", text: "\(waited.count) messages while you were busy", color: nil), page: .messages)
            }
        }
    }

    /// Hides for a full-screen app and comes back after it. macOS shows the island there without being asked.
    func checkFullScreen() {
        if Prefs.shared.screenIsland, FullScreen.isOn(Self.screen) != isFullScreen { update() }
    }

    /// Shows a short message, such as the charger being connected.
    func show(_ notice: Live.Notice, isUrgent: Bool = false, page: IslandPage? = nil) {
        noticeEnd?.cancel()
        self.isUrgent = isUrgent
        noticePage = page
        Live.shared.notice = notice
        update()
        let end = DispatchWorkItem { [weak self] in
            Live.shared.notice = nil
            self?.isUrgent = false
            self?.noticePage = nil
            self?.update()
        }
        noticeEnd = end
        DispatchQueue.main.asyncAfter(deadline: .now() + (isUrgent ? 6 : 3.5), execute: end)
    }

    func setOpen(_ open: Bool) {
        guard open != model.isOpen else { return }
        openCheck?.invalidate()
        openCheck = nil
        if open {
            // Back to the first page, but files on the shelf and a running visualizer stay.
            let stays = model.page == .visualizer || (model.page == .shelf && (!Shelf.shared.items.isEmpty || model.isDropTarget))
            if !stays { model.page = .home }
            if Live.shared.notice != nil, let page = noticePage { model.page = page }
            // Dragging can hide the pointer leaving, so also look once a second while open.
            let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.closeIfPointerLeft() }
            }
            RunLoop.main.add(timer, forMode: .common)
            openCheck = timer
        }
        if open {
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
        // Make room first, then animate inside it.
        if open { place(model.openSize) }
        // Reading the calendar and the player is slow, so it waits for the movement to finish.
        model.animate(open: open, size: open ? model.openSize : model.restingSize) { Live.shared.willOpen() }
        update()
    }

    // MARK: Files

    /// Grows a target to aim for while a file is being dragged.
    func offerDrop(_ offering: Bool) {
        // Give a drop that is just landing time to arrive first.
        DispatchQueue.main.asyncAfter(deadline: .now() + (offering ? 0 : 0.3)) { [weak self] in
            self?.model.isOfferingDrop = offering
            self?.update()
        }
    }

    private func dragOver(_ isOver: Bool) {
        model.isDropTarget = isOver
        if !isOver { model.isOverAirDrop = false }
        if isOver {
            model.showsShelf = true
            setOpen(true)
        }
    }

    /// The AirDrop box is at the right end of the open shelf.
    private func dragMoved(to point: NSPoint) {
        let width = panel?.frame.width ?? 0
        let edge = (width + IslandModel.content.width) / 2 - IslandView.shelfMargin - IslandView.airDropWidth - 6
        let isOver = model.isOpen && point.x > edge
        if model.isOverAirDrop != isOver { model.isOverAirDrop = isOver }
    }

    private func dropped(_ urls: [URL]) {
        let sends = model.isOverAirDrop
        model.isDropTarget = false
        model.isOverAirDrop = false
        if sends {
            setOpen(false)
            // Let the drag finish first, or its end takes the AirDrop window's focus away.
            DispatchQueue.main.async { Shelf.shared.send(urls) }
        } else {
            model.showsShelf = true
            Shelf.shared.add(urls)
        }
    }

    /// Opened from the menu, so the pointer isn't on it yet. It waits a few seconds for it.
    func openFromMenu(_ page: IslandPage? = nil) {
        guard Prefs.shared.screenIsland else { return SettingsWindow.show(.screen) }
        if model.isOpen, let page { return model.show(page) }
        staysUntil = Date().addingTimeInterval(6)
        setOpen(true)
        if let page { model.show(page) }
    }

    private func closeIfPointerLeft() {
        guard staysUntil < Date(), !isMenuOpen, !isTyping, let panel, NSEvent.pressedMouseButtons == 0,
              !panel.frame.insetBy(dx: -1, dy: -1).contains(NSEvent.mouseLocation) else { return }
        model.isDropTarget = false
        setOpen(false)
    }

    // MARK: Size

    /// The one with the menu bar. That's the built-in display, or whichever one is set as main.
    private static var screen: NSScreen? { NSScreen.screens.first }

    static var menuBarHeight: CGFloat {
        min(38, max(24, (screen.map { $0.frame.maxY - $0.visibleFrame.maxY }) ?? 24))
    }

    /// The notch's size, measured from the free space macOS reports on either side of it.
    static func notch(of screen: NSScreen?) -> CGSize? {
        guard let screen, screen.safeAreaInsets.top > 0,
              let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea else { return nil }
        let width = screen.frame.width - left.width - right.width
        return width > 0 ? CGSize(width: width, height: screen.safeAreaInsets.top) : nil
    }

    private func resize() {
        let target = model.isOpen ? model.openSize : model.restingSize
        // A shrink that was planned for another size would cut off what is showing now.
        if shrinkTarget != target {
            shrink?.cancel()
            shrink = nil
        }
        // The frame differs too when the screen itself changed.
        guard model.size != target || panel?.frame != frame(for: target) else { return }
        // The window only stays larger than the island while it animates, so it never
        // blocks clicks on the menu bar.
        let now = panel?.frame.size ?? .zero
        place(CGSize(width: max(target.width, model.size.width, now.width),
                     height: max(target.height, model.size.height, now.height)))
        if model.size != target { withAnimation(IslandModel.opening) { model.size = target } }
        // Already on its way there. Starting over would keep the window large for longer.
        if shrink != nil && shrinkTarget == target { return }
        shrink?.cancel()
        shrinkTarget = target
        let work = DispatchWorkItem { [weak self] in
            self?.shrink = nil
            self?.place(target)
        }
        shrink = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    private func place(_ size: CGSize) {
        guard let panel, let frame = frame(for: size) else { return }
        if panel.frame != frame { panel.setFrame(frame, display: true) }
    }

    private func frame(for size: CGSize) -> NSRect? {
        guard let screen = Self.screen else { return nil }
        return NSRect(x: (screen.frame.midX - size.width / 2).rounded(),
                      y: screen.frame.maxY - size.height, width: size.width, height: size.height)
    }

    // MARK: Pointer

    private func pointerMoved() {
        guard Prefs.shared.screenHover || model.isOpen else { return }
        hoverCheck?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, let panel = self.panel else { return }
            // One point of slack, because the pointer can rest on the very top edge.
            let isInside = panel.frame.insetBy(dx: -1, dy: -1).contains(NSEvent.mouseLocation)
            // Keep the shelf in place while something is dragged off it.
            if !isInside && (NSEvent.pressedMouseButtons != 0 || self.isMenuOpen || self.isTyping) { return }
            self.setOpen(isInside)
        }
        hoverCheck = work
        DispatchQueue.main.asyncAfter(deadline: .now() + (model.isOpen ? 0.2 : 0.06), execute: work)
    }

    private func makePanel() -> Panel {
        let panel = Panel(contentRect: NSRect(origin: .zero, size: model.size),
                          styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        let host = Host(rootView: IslandView(model: model, tap: { [weak self] in self?.setOpen(true) }))
        host.sizingOptions = []
        host.pointerMoved = { [weak self] in self?.pointerMoved() }
        host.dragOver = { [weak self] in self?.dragOver($0) }
        host.dragMoved = { [weak self] in self?.dragMoved(to: $0) }
        host.dropped = { [weak self] in self?.dropped($0) }
        host.registerForDraggedTypes([.fileURL])
        panel.leave = { [weak self] in self?.setOpen(false) }
        panel.contentView = host
        self.panel = panel
        place(model.size)
        return panel
    }

    var windowNumber: Int? { panel?.windowNumber }
}

// MARK: - Shape

/// Flat against the top of the screen, with small outward curves there and round corners below.
struct IslandShape: Shape {
    var top: CGFloat
    var bottom: CGFloat
    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(top, bottom) }
        set { top = newValue.first; bottom = newValue.second }
    }

    func path(in rect: CGRect) -> Path {
        let top = min(top, rect.height / 2)
        let bottom = min(bottom, rect.height - top)
        let left = rect.minX + top, right = rect.maxX - top
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addQuadCurve(to: CGPoint(x: left, y: rect.minY + top), control: CGPoint(x: left, y: rect.minY))
        path.addLine(to: CGPoint(x: left, y: rect.maxY - bottom))
        path.addQuadCurve(to: CGPoint(x: left + bottom, y: rect.maxY), control: CGPoint(x: left, y: rect.maxY))
        path.addLine(to: CGPoint(x: right - bottom, y: rect.maxY))
        path.addQuadCurve(to: CGPoint(x: right, y: rect.maxY - bottom), control: CGPoint(x: right, y: rect.maxY))
        path.addLine(to: CGPoint(x: right, y: rect.minY + top))
        path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY), control: CGPoint(x: right, y: rect.minY))
        path.closeSubpath()
        return path
    }
}

// MARK: - Contents

struct Bars: NSViewRepresentable {
    let isMoving: Bool
    let color: NSColor
    func makeNSView(context: Context) -> BarsView { BarsView() }
    func updateNSView(_ view: BarsView, context: Context) {
        view.color = color
        view.isMoving = isMoving
    }
}

struct IslandView: View {
    @ObservedObject var model: IslandModel
    @ObservedObject private var music = NowPlaying.shared
    @ObservedObject private var live = Live.shared
    @ObservedObject private var prefs = Prefs.shared
    @ObservedObject private var shelf = Shelf.shared
    @ObservedObject private var themes = Themes.shared
    @ObservedObject private var lyrics = Lyrics.shared
    @Namespace private var space
    static let bannerHeight: CGFloat = 92
    static let shelfMargin: CGFloat = 32, airDropWidth: CGFloat = 104
    let tap: () -> Void

    private var look: Theme { model.notch == nil ? themes.current : themes.current.besideNotch }
    private var ink: Color { Color(nsColor: look.ink) }

    private var tint: Color {
        prefs.tintFromArt ? music.tint.map { Color(nsColor: $0) } ?? ink : ink
    }

    var body: some View {
        ZStack(alignment: .top) {
            LinearGradient(colors: [Color(nsColor: look.top), Color(nsColor: look.bottom)],
                           startPoint: .top, endPoint: .bottom)
            if model.isOpen {
                Group { pageView }.id(model.page)
                    .padding(.top, model.topInset)
                    .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .top)))
            } else {
                resting.padding(.top, isBelowNotch ? model.notch?.height ?? 0 : 0).transition(.opacity)
            }
        }
        .frame(width: model.size.width, height: model.size.height)
        .clipShape(IslandShape(top: model.isOpen ? 12 : 6, bottom: model.isOpen ? 26 : 10))
        .contentShape(Rectangle())
        .onTapGesture { if !model.isOpen { tap() } }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(appName)
    }

    // MARK: Resting

    private var hasWords: Bool { music.player != nil && lyrics.state == .found }
    private var isBelowNotch: Bool { model.isOfferingDrop || live.notice != nil || hasWords }

    @ViewBuilder private var resting: some View {
        if model.isOfferingDrop {
            Label("Drop files here", systemImage: "tray.and.arrow.down.fill")
                .font(.system(size: 13, weight: .semibold)).foregroundStyle(ink)
                .frame(maxHeight: .infinity)
        } else if let notice = live.notice {
            HStack(spacing: 8) {
                Image(systemName: notice.symbol).foregroundStyle(notice.color ?? ink)
                Spacer(minLength: 4)
                Text(notice.text).lineLimit(1)
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(ink)
            .padding(.horizontal, 18)
            .frame(maxHeight: .infinity)
        } else if hasWords {
            HStack(spacing: 8) {
                artwork(side: 18, radius: 4)
                let text = lyrics.shown ?? music.line
                Text(text).font(.system(size: 13, weight: .semibold)).foregroundStyle(ink.opacity(lyrics.shown == nil ? 0.6 : 1))
                    .lineLimit(1).minimumScaleFactor(0.7).id(text)
                    .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: 9)), removal: .opacity.combined(with: .offset(y: -9))))
                    .frame(maxWidth: .infinity)
                if let end = live.focusEnd {
                    Text(timerInterval: Date()...max(end, Date()), countsDown: true).font(.system(size: 12, weight: .medium)).monospacedDigit()
                        .foregroundStyle(ink).multilineTextAlignment(.trailing).frame(width: 44, alignment: .trailing)
                }
                if prefs.showBars { Bars(isMoving: music.isPlaying, color: NSColor(tint)).frame(width: 18, height: 16) }
            }
            .animation(.easeOut(duration: 0.25), value: lyrics.shown)
            .padding(.horizontal, 15).frame(maxHeight: .infinity)
        } else if music.player != nil || live.focusEnd != nil {
            HStack(spacing: 6) {
                if music.player != nil {
                    artwork(side: 18, radius: 4)
                } else {
                    Image(systemName: "timer").foregroundStyle(Color.themeAccent)
                }
                if music.player != nil && prefs.screenSong {
                    // Beside a notch, this fills exactly what is left of the left side.
                    Marquee(text: music.details, color: look.ink, isMoving: music.isPlaying)
                        .frame(width: model.notch == nil ? nil : 105).frame(maxHeight: .infinity)
                        .accessibilityLabel(music.details)
                    if let notch = model.notch {
                        Color.clear.frame(width: notch.width)
                        Spacer(minLength: 0)
                    }
                    if live.focusEnd == nil { timeLeft }
                } else {
                    Spacer(minLength: 0)
                }
                if let end = live.focusEnd {
                    Text(timerInterval: Date()...max(end, Date()), countsDown: true)
                        .font(.system(size: 12, weight: .medium)).monospacedDigit()
                        .foregroundStyle(ink)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 44, alignment: .trailing)
                }
                if music.player != nil && prefs.showBars {
                    Bars(isMoving: music.isPlaying, color: NSColor(tint)).frame(width: 18, height: 16)
                }
            }
            .padding(.horizontal, 15)
            .frame(maxHeight: .infinity)
        } else if prefs.closedLeft != .none || prefs.closedRight != .none {
            HStack(spacing: 0) {
                let isAlone = prefs.closedLeft == .none || prefs.closedRight == .none
                if prefs.closedLeft != .none { ClosedSlotView(slot: prefs.closedLeft, ink: ink) }
                if !isAlone || model.notch != nil { Spacer(minLength: 0) }
                if prefs.closedRight != .none { ClosedSlotView(slot: prefs.closedRight, ink: ink) }
            }
            .padding(.horizontal, 16).frame(maxHeight: .infinity)
        }
    }

    /// How long the song still takes. It counts down by itself.
    @ViewBuilder private var timeLeft: some View {
        let left = music.duration - music.position(at: Date())
        if left > 0 {
            Group {
                if music.isPlaying {
                    Text(timerInterval: Date()...Date().addingTimeInterval(left), countsDown: true)
                } else {
                    Text(Duration.seconds(left), format: .time(pattern: left < 3600 ? .minuteSecond : .hourMinuteSecond))
                }
            }
            .font(.system(size: 11)).monospacedDigit().foregroundStyle(ink.opacity(0.6)).lineLimit(1)
            .multilineTextAlignment(.trailing).frame(width: left < 3600 ? 36 : 50, alignment: .trailing)
        }
    }

    // MARK: Open

    @ViewBuilder private var pageView: some View {
        switch model.page {
        case .shelf where prefs.shelf: shelfPage
        case .clips:
            page("Clipboard history") { ClipGrid(ink: ink) } extra: {
                if live.clips.count > 1 {
                    Button("Copy all") { live.copyClip(live.clips.reversed().joined(separator: "\n")) }
                        .help("Copies everything in the list as one text, oldest first")
                }
                if !live.clips.isEmpty { Button("Clear") { live.clips.forEach(live.forgetClip) } }
            }
        case .apps: page("Dock") { AppGrid(ink: ink) } extra: {}
        case .controls: page("Brightness and sound") { ControlsPage(ink: ink) } extra: {}
        case .stats:
            page("System stats") { StatsPage(ink: ink) } extra: { Button("Activity Monitor") { live.perform(.memory) } }
        case .visualizer: page("Visualizer") { VisualizerBox() } extra: {
                StyleMenu()
                IslandButton(symbol: "arrow.up.left.and.arrow.down.right", label: "Full screen", color: ink) { FullVisualizer.shared.open() }
            }
        case .todo:
            page("To-do") { TodoPage(ink: ink) } extra: {
                WaterButton()
                if Todos.shared.items.contains(where: \.isDone) { Button("Clear done") { Todos.shared.clearDone() } }
            }
        case .maths: page("Quick maths") { MathsPage(ink: ink) } extra: {}
        case .agents: page("Claude Code") { AgentsPage(ink: ink) } extra: {}
        case .messages: page("Messages") { MessagesPage(ink: ink) } extra: {
                if !live.messages.isEmpty { Button("Clear") { live.messages = [] } }
            }
        case .more: page("Everything else") { MorePage(model: model, ink: ink) } extra: {}
        default: open
        }
    }

    private func page<V: View, E: View>(_ title: String, @ViewBuilder _ contents: @escaping () -> V,
                                        @ViewBuilder extra: @escaping () -> E) -> some View {
        IslandPageView(model: model, title: title, ink: ink, contents: contents, extra: extra)
    }

    @ViewBuilder private var open: some View {
        if music.player == nil { idle } else { player }
    }

    /// Nothing is playing, so the name gets the whole wall. Tap it for another style.
    private var idle: some View {
        VStack(spacing: 10) {
            Group {
                switch prefs.islandIdle {
                case .banner: Banner(isMoving: model.isSettled)
                case .visualizer: VisualizerBox()
                case .clips where !live.clips.isEmpty: ClipGrid(ink: ink)
                default: clock
                }
            }
            .frame(height: Self.bannerHeight).transition(.opacity)
            tools
        }
        .padding(.horizontal, 28)
        .padding(.top, 14)
        .padding(.bottom, 10)
        .frame(width: IslandModel.content.width, height: IslandModel.content.height)
    }

    /// Instead of the banner, for those who turned it off.
    private var clock: some View {
        TimelineView(.everyMinute) { context in
            HStack(alignment: .center) {
                Text(context.date, format: .dateTime.hour().minute())
                    .font(.system(size: 50, weight: .semibold, design: .rounded)).monospacedDigit()
                Spacer()
                VStack(alignment: .trailing, spacing: 3) {
                    Text(context.date, format: .dateTime.weekday(.wide)).font(.system(size: 17, weight: .semibold))
                    Text(context.date, format: .dateTime.day().month(.wide)).font(.system(size: 14)).opacity(0.65)
                }
            }
            .foregroundStyle(ink)
            .frame(maxHeight: .infinity)
        }
    }

    private var player: some View {
        VStack(spacing: 8) {
          HStack(alignment: .center, spacing: 18) {
            artwork(side: 100, radius: 14)
                .background {
                    if prefs.screenGlow, model.isSettled, let art = music.art {
                        Image(nsImage: art).resizable().blur(radius: 28).opacity(0.55).scaleEffect(1.25).transition(.opacity)
                    }
                }
                .onTapGesture { music.openPlayer() }
                .accessibilityLabel("Open the player")
            VStack(alignment: .leading, spacing: 7) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(music.title)
                            .font(.system(size: 14, weight: .semibold)).foregroundStyle(ink)
                        Text(music.artist)
                            .font(.system(size: 12)).foregroundStyle(ink.opacity(0.6))
                    }
                    .lineLimit(1)
                    .id(music.title)
                    .transition(.push(from: .trailing))
                    .animation(.spring(response: 0.45, dampingFraction: 0.85), value: music.title)
                    Spacer(minLength: 0)
                    if prefs.showBars && music.isPlaying {
                        Bars(isMoving: true, color: NSColor(tint)).frame(width: 18, height: 16)
                    }
                }
                if music.duration > 0 { Progress(music: music, tint: tint, ink: ink) }
                HStack(spacing: 26) {
                    control("backward.fill", "Previous track", 14) { music.previous() }
                    control(music.isPlaying ? "pause.fill" : "play.fill",
                            music.isPlaying ? "Pause" : "Play", 20) { music.playPause() }
                    control("forward.fill", "Next track", 14) { music.next() }
                }
                .frame(maxWidth: .infinity)
            }
          }
          tools
        }
        .padding(.horizontal, 30)
        .padding(.top, 12)
        .padding(.bottom, 12)
        .frame(width: IslandModel.content.width, height: IslandModel.content.height)
    }

    // MARK: Shelf

    private var shelfPage: some View {
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) { ForEach(shelf.items) { ShelfTile(item: $0, ink: ink) } }
                        .padding(.horizontal, 2)
                        .frame(minHeight: 96, alignment: .leading)
                }
                .overlay {
                    if shelf.items.isEmpty || model.isDropTarget {
                        let isTarget = model.isDropTarget && !model.isOverAirDrop
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(ink.opacity(isTarget ? 0.9 : 0.3),
                                          style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
                        if shelf.items.isEmpty {
                            Label(model.isDropTarget ? "Keep it here" : "Drop files here", systemImage: "tray.and.arrow.down")
                                .font(.system(size: 13, weight: .medium)).foregroundStyle(ink.opacity(isTarget ? 1 : 0.7))
                        }
                    }
                }
                airDropBox
            }
            .frame(height: 96)
            HStack(spacing: 14) {
                control("chevron.left", "Back to the player", 13) { model.showsShelf = false }
                Text(shelf.items.isEmpty ? "The shelf is empty" : shelf.items.count == 1 ? "1 file" : "\(shelf.items.count) files")
                    .font(.system(size: 11, weight: .medium)).foregroundStyle(ink.opacity(0.6))
                Spacer()
                if !shelf.items.isEmpty {
                    Button("Clear") { shelf.clear() }
                        .font(.system(size: 12)).foregroundStyle(ink.opacity(0.7))
                        .help("Takes the files off the shelf. The files themselves stay where they are.")
                }
            }
            .buttonStyle(PressStyle())
        }
        .padding(.horizontal, Self.shelfMargin)
        .padding(.top, 14)
        .padding(.bottom, 12)
        .frame(width: IslandModel.content.width, height: IslandModel.content.height)
    }

    /// Drop a file on it to send it straight away, or click it to send what is on the shelf.
    private var airDropBox: some View {
        let isTarget = model.isDropTarget && model.isOverAirDrop
        return Button { if shelf.items.isEmpty { shelf.chooseAndSend() } else { shelf.airDrop() } } label: {
            VStack(spacing: 5) {
                Image(systemName: "dot.radiowaves.left.and.right").font(.system(size: 24, weight: .medium))
                Text("AirDrop").font(.system(size: 12, weight: .semibold))
                Text(model.isDropTarget ? "Drop to send" : shelf.items.isEmpty ? "Choose files…"
                     : shelf.items.count == 1 ? "Send the file" : "Send all \(shelf.items.count)")
                    .font(.system(size: 10)).opacity(0.8)
            }
            .foregroundStyle(.white)
            .frame(width: Self.airDropWidth, height: 96)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.themeAccent.opacity(isTarget || !model.isDropTarget ? 1 : 0.6)))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(isTarget ? 0.9 : 0), lineWidth: 2))
        }
        .buttonStyle(PressStyle())
        .animation(.easeOut(duration: 0.15), value: isTarget)
        .help(shelf.items.isEmpty ? "Choose files and send them with AirDrop" : "Send everything on the shelf with AirDrop")
    }

    private var tools: some View { IslandTools(model: model, ink: ink) }

    private func control(_ symbol: String, _ label: String, _ size: CGFloat, isOn: Bool = false,
                         _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: size, weight: .medium))
                .id(symbol).transition(.scale(scale: 0.5).combined(with: .opacity))
                .animation(.spring(response: 0.3, dampingFraction: 0.6), value: symbol)
                .foregroundStyle(isOn ? Color.themeAccent : ink)
                .frame(minWidth: 24, minHeight: 22).contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .help(label)
        .accessibilityLabel(label)
    }

    private func artwork(side: CGFloat, radius: CGFloat) -> some View {
        ZStack {
            if let art = music.art {
                Image(nsImage: art).resizable().transition(.opacity)
            } else {
                LinearGradient(colors: [ink.opacity(0.22), ink.opacity(0.10)],
                               startPoint: .top, endPoint: .bottom)
                Image(systemName: "music.note").font(.system(size: side * 0.42))
                    .foregroundStyle(ink.opacity(0.6))
            }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .matchedGeometryEffect(id: "art", in: space)
        .scaleEffect(music.player == nil || music.isPlaying ? 1 : 0.92)
        .animation(.spring(response: 0.4, dampingFraction: 0.7), value: music.isPlaying)
    }
}

/// Drag it out to use the file, click to open it, or hover for the remove button.
private struct ShelfTile: View {
    let item: Shelf.Item
    let ink: Color
    @State private var isHovered = false

    var body: some View {
        VStack(spacing: 5) {
            Image(nsImage: item.picture).resizable().aspectRatio(contentMode: .fit)
                .frame(width: 56, height: 56)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            Text(item.name).font(.system(size: 10)).lineLimit(1).truncationMode(.middle)
                .foregroundStyle(ink.opacity(0.8))
        }
        .frame(width: 78, height: 90)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(ink.opacity(isHovered ? 0.12 : 0)))
        .contentShape(Rectangle())
        .onTapGesture { NSWorkspace.shared.open(item.url) }
        .onDrag { NSItemProvider(object: item.url as NSURL) }
        .overlay(alignment: .topTrailing) {
            if isHovered {
                Button { Shelf.shared.remove(item.url) } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 14))
                        .symbolRenderingMode(.palette).foregroundStyle(.white, .gray)
                }
                .buttonStyle(.plain).accessibilityLabel("Take \(item.name) off the shelf")
            }
        }
        .onHover { isHovered = $0 }
        .contextMenu {
            Button("AirDrop") { Shelf.shared.airDrop(item.url) }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
            Button("Take off the shelf") { Shelf.shared.remove(item.url) }
        }
        .help(item.name)
        .accessibilityLabel(item.name)
    }
}

struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.82 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.6), value: configuration.isPressed)
    }
}

/// Exists only while the island is open, so its one-second updates stop when it closes.
struct Progress: View {
    @ObservedObject var music: NowPlaying
    let tint: Color
    let ink: Color
    @State private var dragged: Double?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let position = dragged.map { $0 * music.duration } ?? music.position(at: context.date)
            HStack(spacing: 8) {
                Text(time(position))
                GeometryReader { area in
                    ZStack(alignment: .leading) {
                        Capsule().fill(ink.opacity(0.18))
                        Capsule().fill(tint)
                            .frame(width: area.size.width * min(1, position / max(1, music.duration)))
                    }
                    .frame(height: dragged == nil ? 4 : 7)
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0)
                        .onChanged { dragged = min(1, max(0, $0.location.x / area.size.width)) }
                        .onEnded { _ in
                            if let dragged { music.seek(to: dragged * music.duration) }
                            dragged = nil
                        })
                }
                .frame(height: 12)
                Text("-" + time(music.duration - position))
            }
            .font(.system(size: 10)).monospacedDigit()
            .foregroundStyle(ink.opacity(0.55))
        }
    }

    private func time(_ seconds: Double) -> String {
        let whole = max(0, Int(seconds))
        return String(format: "%d:%02d", whole / 60, whole % 60)
    }
}
