// Whether an app fills the whole screen, such as a video. The island stays out of the way then.
import AppKit

@MainActor
enum FullScreen {
    private typealias Connection = @convention(c) () -> Int32
    private typealias Spaces = @convention(c) (Int32) -> Unmanaged<CFArray>?
    private static let library = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)
    private static let connection = dlsym(library, "SLSMainConnectionID").map { unsafeBitCast($0, to: Connection.self) }
    private static let spaces = dlsym(library, "SLSCopyManagedDisplaySpaces").map { unsafeBitCast($0, to: Spaces.self) }

    static func isOn(_ screen: NSScreen?) -> Bool {
        guard let screen, let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
        else { return false }
        return hasOwnSpace(id) || isCovered(id)
    }

    /// The green button, and videos in most browsers: macOS gives them a space of their own.
    private static func hasOwnSpace(_ id: CGDirectDisplayID) -> Bool {
        guard let connection, let spaces,
              let displays = spaces(connection())?.takeRetainedValue() as? [[String: Any]] else { return false }
        let name = CGDisplayCreateUUIDFromDisplayID(id).map { CFUUIDCreateString(nil, $0.takeRetainedValue()) as String }
        // There is only one entry when all displays share their spaces.
        let display = displays.first { $0["Display Identifier"] as? String == name } ?? (displays.count == 1 ? displays.first : nil)
        return (display?["Current Space"] as? [String: Any])?["type"] as? Int == 4
    }

    /// Some players and games cover the screen with an ordinary window instead.
    private static func isCovered(_ id: CGDirectDisplayID) -> Bool {
        guard let front = NSWorkspace.shared.frontmostApplication?.processIdentifier, front != getpid(),
              let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
        else { return false }
        let screen = CGDisplayBounds(id)
        return windows.contains { window in
            guard window[kCGWindowOwnerPID as String] as? pid_t == front, window[kCGWindowLayer as String] as? Int == 0,
                  let bounds = window[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds) else { return false }
            return frame.contains(screen)
        }
    }
}
