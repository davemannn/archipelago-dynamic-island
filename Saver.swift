// The Touch Bar screen saver: after a while without input, the name banner takes over.
import AppKit

@MainActor
final class Saver {
    var start: () -> Void = {}
    var stop: () -> Void = {}
    private(set) var isRunning = false
    private var monitor: Any?
    private var isPreview = false

    private static let library = dlopen(
        "/System/Library/PrivateFrameworks/DFRFoundation.framework/DFRFoundation", RTLD_LAZY)

    /// Seconds since the last key, click, touch or pointer movement.
    static var idleSeconds: Double {
        CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
    }

    /// Called from the app's normal two-second refresh, so this adds no timer of its own.
    func check() {
        let idle = Self.idleSeconds
        if isRunning {
            if CGDisplayIsAsleep(CGMainDisplayID()) != 0 || (!isPreview && idle < 2) || (isPreview && idle < 1.5) {
                end()
            } else {
                if idle > 5 { isPreview = false }
                if Prefs.shared.saverKeepLit { Self.keepLit() }
            }
            return
        }
        let limit = Prefs.shared.saverMinutes * 60
        if limit > 0, idle >= limit, CGDisplayIsAsleep(CGMainDisplayID()) == 0 { begin() }
    }

    /// Starts now, from the Settings window.
    func preview() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            self?.isPreview = true
            self?.begin()
        }
    }

    private func begin() {
        guard !isRunning else { return }
        isRunning = true
        if Prefs.shared.saverKeepLit { Self.keepLit() }
        start()
        // Ends at once when the pointer moves. Keys are noticed at the next refresh.
        monitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.mouseMoved, .leftMouseDown, .rightMouseDown, .scrollWheel, .keyDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.end() }
        }
    }

    func end() {
        guard isRunning else { return }
        isRunning = false
        isPreview = false
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        stop()
    }

    /// Asks the Touch Bar for full brightness. Private API, skipped if missing.
    private static func keepLit() {
        guard let symbol = dlsym(library, "DFRSetDimmingStep") else { return }
        typealias SetStep = @convention(c) (Int64, Double) -> Void
        unsafeBitCast(symbol, to: SetStep.self)(0, 0.3)
    }
}
