// The Touch Bar screen saver: after a while without input, the name banner takes over.
// macOS dims the Touch Bar after 60 seconds without input and turns it off at about 75. Setting the
// dimming step and declaring user activity don't prevent it, and synthetic events don't wake it again.
import AppKit

@MainActor
final class Saver {
    var start: () -> Void = {}
    var stop: () -> Void = {}
    private(set) var isRunning = false
    var isBlocked = false                    // by the visualizer
    private var monitor: Any?
    private var isPreview = false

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
            }
            return
        }
        let limit = Prefs.shared.saverMinutes * 60
        if !isBlocked, limit > 0, idle >= limit, CGDisplayIsAsleep(CGMainDisplayID()) == 0 { begin() }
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
}
