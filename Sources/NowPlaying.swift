// What any app is playing, including a browser. The helper reports changes, so nothing polls.
// If the helper can't run, this falls back to asking Music and Spotify directly.
import AppKit

@MainActor
final class NowPlaying: NSObject, ObservableObject {
    static let shared = NowPlaying()

    @Published private(set) var player: String?          // a bundle ID, or "Music" or "Spotify" in the fallback
    @Published private(set) var isPlaying = false
    @Published private(set) var title = ""
    @Published private(set) var artist = ""
    @Published private(set) var album = ""
    @Published private(set) var art: NSImage?
    @Published private(set) var tint: NSColor?
    @Published private(set) var duration: Double = 0
    private var position: Double = 0
    private var positionDate = Date()

    var onChange: ((_ isNewTrack: Bool) -> Void)?

    private static let bundleIDs = ["Music": "com.apple.Music", "Spotify": "com.spotify.client"]
    private var trackKey = ""

    private var helper: Process?
    private var helperInput: FileHandle?
    private var helperStarts = 0
    private var usesHelper = false

    /// Everything there is to say about it, for the moving line on the island.
    var details: String { [title, artist, album == title ? "" : album].filter { !$0.isEmpty }.joined(separator: "  ·  ") }
    var line: String { artist.isEmpty ? title : "\(title) · \(artist)" }

    func position(at date: Date) -> Double {
        let elapsed = isPlaying ? date.timeIntervalSince(positionDate) : 0
        return min(max(0, position + elapsed), max(duration, 0))
    }

    func start() {
        signal(SIGPIPE, SIG_IGN)             // a helper that quit must not take the app with it
        if !startHelper() { startFallback() }
    }

    // MARK: Helper

    private func startHelper() -> Bool {
        guard let library = Bundle.main.privateFrameworksURL?
                .appendingPathComponent("NowPlayingHelper.dylib"),
              FileManager.default.fileExists(atPath: library.path) else { return false }
        let process = Process(), input = Pipe(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        process.arguments = ["-e", """
            require DynaLoader;
            my $l = DynaLoader::dl_load_file($ARGV[0], 0) or die DynaLoader::dl_error();
            my $s = DynaLoader::dl_find_symbol($l, "archipelago_run") or die;
            DynaLoader::dl_install_xsub("main::run", $s);
            run();
            """, library.path]
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        let lines = LineReader { [weak self] line in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.helperSaid(line) } }
        }
        output.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil } else { lines.add(data) }
        }
        process.terminationHandler = { [weak self] _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.helperStopped() } }
        }
        helperStarts += 1
        guard (try? process.run()) != nil else { return false }
        helper = process
        helperInput = input.fileHandleForWriting
        usesHelper = true
        return true
    }

    private func helperStopped() {
        helper = nil
        helperInput = nil
        usesHelper = false
        clear()
        if helperStarts < 4 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
                MainActor.assumeIsolated { if self?.startHelper() == false { self?.startFallback() } }
            }
        } else {
            NSLog("Archipelago: the now playing helper keeps stopping, using Music and Spotify only")
            startFallback()
        }
    }

    private func helperSaid(_ line: Data) {
        guard usesHelper,
              let info = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] else { return }
        let name = info["title"] as? String ?? ""
        let app = info["app"] as? String ?? ""
        guard !name.isEmpty, !app.isEmpty else {
            if player != nil { clear() }
            return
        }
        player = app
        isPlaying = info["playing"] as? Bool ?? false
        setTrack(title: name, artist: info["artist"] as? String ?? "")
        let record = info["album"] as? String ?? ""
        if album != record { album = record }
        duration = info["duration"] as? Double ?? 0
        position = info["elapsed"] as? Double ?? 0
        positionDate = (info["time"] as? Double).map(Date.init(timeIntervalSince1970:)) ?? Date()
        if let text = info["art"] as? String, let data = Data(base64Encoded: text) {
            setArt(NSImage(data: data))
        }
        onChange?(false)
    }

    /// Splits what the helper writes into lines.
    private final class LineReader: @unchecked Sendable {     // used from one queue only
        private var rest = Data()
        private let found: (Data) -> Void
        init(_ found: @escaping (Data) -> Void) { self.found = found }
        func add(_ data: Data) {
            rest.append(data)
            while let end = rest.firstIndex(of: 10) {
                found(Data(rest[rest.startIndex..<end]))
                rest = Data(rest[rest.index(after: end)...])
            }
        }
    }

    // MARK: Fallback

    private func startFallback() {
        let center = DistributedNotificationCenter.default()
        center.addObserver(self, selector: #selector(musicChanged(_:)),
                           name: Notification.Name("com.apple.Music.playerInfo"), object: nil)
        center.addObserver(self, selector: #selector(spotifyChanged(_:)),
                           name: Notification.Name("com.spotify.client.PlaybackStateChanged"),
                           object: nil)
        // Pick up a track that was already playing.
        for app in ["Music", "Spotify"] where player == nil && isRunning(app) {
            readDetails(from: app)
        }
    }

    // MARK: Notifications

    @objc private func musicChanged(_ note: Notification) { changed(note.userInfo, from: "Music") }
    @objc private func spotifyChanged(_ note: Notification) { changed(note.userInfo, from: "Spotify") }

    func changed(_ info: [AnyHashable: Any]?, from app: String) {
        let state = info?["Player State"] as? String ?? "Stopped"
        // Ignore one player pausing while the other one is playing.
        if state != "Playing", isPlaying, player != app { return }
        if state == "Stopped" {
            clear()
            return
        }
        position = position(at: Date())
        positionDate = Date()
        isPlaying = state == "Playing"
        player = app
        setTrack(title: info?["Name"] as? String ?? "Unknown track",
                 artist: info?["Artist"] as? String ?? "")
        // Artwork and position need a question to the player. Wait a moment, because
        // players often send several notifications for one change.
        NSObject.cancelPreviousPerformRequests(withTarget: self)
        perform(#selector(readCurrentDetails), with: nil, afterDelay: 0.3)
    }

    private func clear() {
        player = nil
        isPlaying = false
        title = ""
        artist = ""
        album = ""
        art = nil
        tint = nil
        duration = 0
        position = 0
        trackKey = ""
        onChange?(false)
    }

    private func setTrack(title: String, artist: String) {
        let key = title + "\n" + artist
        let isNew = key != trackKey
        if isNew {
            trackKey = key
            self.title = title
            self.artist = artist
            art = nil
            tint = nil
            position = 0
            duration = 0
        }
        onChange?(isNew)
    }

    // MARK: Asking the player

    @objc func readCurrentDetails() {
        if !usesHelper, let player { readDetails(from: player) }
    }

    private func readDetails(from app: String) {
        guard isRunning(app) else { return }
        let picture = app == "Music" ? "raw data of artwork 1 of current track"
            : "artwork url of current track"
        guard let reply = run("""
            tell application "\(app)"
                if player state is stopped then return {}
                set coverResult to ""
                try
                    set coverResult to \(picture)
                end try
                return {player state is playing, name of current track, artist of current track, ¬
                    player position, duration of current track, coverResult}
            end tell
            """), reply.numberOfItems == 6 else { return }
        player = app
        isPlaying = reply.atIndex(1)?.booleanValue ?? false
        setTrack(title: reply.atIndex(2)?.stringValue ?? "Unknown track",
                 artist: reply.atIndex(3)?.stringValue ?? "")
        position = reply.atIndex(4)?.doubleValue ?? 0
        positionDate = Date()
        let length = reply.atIndex(5)?.doubleValue ?? 0
        duration = app == "Spotify" ? length / 1000 : length

        guard art == nil, let picture = reply.atIndex(6) else { onChange?(false); return }
        if app == "Music" {
            setArt(NSImage(data: picture.data))
        } else if let address = picture.stringValue, let url = URL(string: address) {
            let key = trackKey
            Task {
                guard let data = await Web.fetch(url), key == self.trackKey else { return }
                self.setArt(NSImage(data: data))
            }
        }
        onChange?(false)
    }

    private func setArt(_ image: NSImage?) {
        guard let image, let small = image.thumbnail(side: 256) else { return }
        art = small
        tint = small.averageColor
        onChange?(false)
    }

    // MARK: Controls

    func playPause() { tell("playpause", "toggle") }
    func next() { tell("next track", "next") }
    func previous() { tell("previous track", "previous") }

    func seek(to seconds: Double) {
        tell("set player position to \(Int(seconds))", "seek \(Int(seconds))")
        position = seconds
        positionDate = Date()
        objectWillChange.send()
    }

    func openPlayer() {
        guard let player,
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.bundleIDs[player] ?? player) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: .init(), completionHandler: nil)
    }

    private func isRunning(_ app: String) -> Bool {
        !NSRunningApplication.runningApplications(
            withBundleIdentifier: Self.bundleIDs[app] ?? "").isEmpty
    }

    private func tell(_ command: String, _ helperCommand: String) {
        if usesHelper {
            try? helperInput?.write(contentsOf: Data((helperCommand + "\n").utf8))
            return
        }
        guard let player, isRunning(player) else { return }
        _ = run("tell application \"\(player)\" to \(command)")
    }

    private func run(_ source: String) -> NSAppleEventDescriptor? {
        var error: NSDictionary?
        let reply = NSAppleScript(source: source)?.executeAndReturnError(&error)
        if let error { NSLog("Archipelago: %@", error) }
        return error == nil ? reply : nil
    }
}

// MARK: - Pictures

extension NSImage {
    /// A small square copy, so large artwork isn't kept in memory.
    func thumbnail(side: Int) -> NSImage? {
        guard size.width > 0, size.height > 0, let rep = NSBitmapImageRep.square(side) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSGraphicsContext.current?.imageInterpolation = .high
        let crop = min(size.width, size.height)
        let source = NSRect(x: (size.width - crop) / 2, y: (size.height - crop) / 2,
                            width: crop, height: crop)
        draw(in: NSRect(x: 0, y: 0, width: side, height: side), from: source,
             operation: .copy, fraction: 1)
        let result = NSImage(size: NSSize(width: side, height: side))
        result.addRepresentation(rep)
        return result
    }

    /// The average colour, brightened if needed so it stays visible on black.
    var averageColor: NSColor? {
        guard let rep = (thumbnail(side: 1)?.representations.first) as? NSBitmapImageRep,
              let color = rep.colorAt(x: 0, y: 0)?.usingColorSpace(.deviceRGB) else { return nil }
        return NSColor(hue: color.hueComponent,
                       saturation: min(1, color.saturationComponent * 1.4),
                       brightness: max(0.65, color.brightnessComponent), alpha: 1)
    }

    /// A copy with rounded corners at the size a button shows it.
    func rounded(side: CGFloat, radius: CGFloat) -> NSImage {
        NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).addClip()
            self.draw(in: rect)
            return true
        }
    }
}

extension NSBitmapImageRep {
    static func square(_ side: Int) -> NSBitmapImageRep? {
        NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side,
                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
    }
}

// MARK: - Moving bars

/// Four bars that move while music plays. Core Animation runs them, so the app itself stays idle.
/// They are decoration and don't follow the actual sound.
final class BarsView: NSView {
    private let bars = (0..<4).map { _ in CALayer() }
    private let heights: [[CGFloat]] = [
        [0.35, 0.9, 0.5, 1.0, 0.4, 0.75, 0.35], [0.8, 0.4, 1.0, 0.55, 0.9, 0.35, 0.8],
        [0.5, 1.0, 0.35, 0.8, 0.6, 1.0, 0.5], [0.9, 0.45, 0.75, 0.35, 0.85, 0.5, 0.9],
    ]
    var color: NSColor = .white {
        didSet { bars.forEach { $0.backgroundColor = color.cgColor } }
    }
    var isMoving = false { didSet { if isMoving != oldValue { animate() } } }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        for bar in bars {
            bar.backgroundColor = color.cgColor
            bar.cornerRadius = 1.25
            layer?.addSublayer(bar)
        }
    }
    required init?(coder: NSCoder) { nil }

    override var intrinsicContentSize: NSSize { NSSize(width: 16, height: 16) }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (index, bar) in bars.enumerated() {
            bar.bounds = CGRect(x: 0, y: 0, width: 2.5, height: 16)
            bar.position = CGPoint(x: bounds.midX - 6.75 + CGFloat(index) * 4.5, y: bounds.midY)
            bar.transform = CATransform3DMakeScale(1, 0.25, 1)
        }
        CATransaction.commit()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        animate()                            // a layer loses its animations when it leaves a window
    }

    private func animate() {
        bars.forEach { $0.removeAllAnimations() }
        guard isMoving, window != nil,
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        for (index, bar) in bars.enumerated() {
            let animation = CAKeyframeAnimation(keyPath: "transform.scale.y")
            animation.values = heights[index]
            animation.duration = 1.9 + Double(index) * 0.23
            animation.repeatCount = .infinity
            animation.calculationMode = .cubic
            animation.isRemovedOnCompletion = false
            animation.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 24)
            bar.add(animation, forKey: "move")
        }
    }
}
