// Volume, brightness, Wi-Fi, the Dock and the weather.
import AppKit
import AudioToolbox
import CoreAudio
import CoreWLAN

enum Web {
    static func fetch(_ url: URL) async -> Data? {
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")   // says nothing about you
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return data
    }
}

// MARK: - Volume

enum Volume {
    fileprivate static func address(_ selector: AudioObjectPropertySelector,
                                _ scope: AudioObjectPropertyScope = kAudioDevicePropertyScopeOutput)
        -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope,
                                   mElement: kAudioObjectPropertyElementMain)
    }

    private static var device: AudioObjectID? {
        var id = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var place = address(kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal)
        let result = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject), &place, 0, nil, &size, &id)
        return result == noErr && id != kAudioObjectUnknown ? id : nil
    }

    static var level: Float {
        get {
            guard let device else { return 0 }
            var value: Float32 = 0
            var size = UInt32(MemoryLayout<Float32>.size)
            var place = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume)
            AudioObjectGetPropertyData(device, &place, 0, nil, &size, &value)
            return value
        }
        set {
            guard let device else { return }
            var value = Float32(min(1, max(0, newValue)))
            var place = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume)
            AudioObjectSetPropertyData(device, &place, 0, nil,
                                       UInt32(MemoryLayout<Float32>.size), &value)
        }
    }

    static var isMuted: Bool {
        get {
            guard let device else { return false }
            var value: UInt32 = 0
            var size = UInt32(MemoryLayout<UInt32>.size)
            var place = address(kAudioDevicePropertyMute)
            AudioObjectGetPropertyData(device, &place, 0, nil, &size, &value)
            return value != 0
        }
        set {
            guard let device else { return }
            var value: UInt32 = newValue ? 1 : 0
            var place = address(kAudioDevicePropertyMute)
            AudioObjectSetPropertyData(device, &place, 0, nil,
                                       UInt32(MemoryLayout<UInt32>.size), &value)
        }
    }
}

// MARK: - Where sound goes

struct SoundOutput: Identifiable, Equatable {
    let id: AudioObjectID
    let name: String
    let symbol: String

    private static let system = AudioObjectID(kAudioObjectSystemObject)

    private static func number(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector,
                               _ scope: AudioObjectPropertyScope) -> UInt32? {
        var value: UInt32 = 0, size = UInt32(MemoryLayout<UInt32>.size)
        var place = Volume.address(selector, scope)
        return AudioObjectGetPropertyData(id, &place, 0, nil, &size, &value) == noErr ? value : nil
    }

    private init?(_ id: AudioObjectID) {
        // The same test macOS uses for its own list of outputs.
        guard Self.number(id, kAudioDevicePropertyDeviceCanBeDefaultDevice, kAudioDevicePropertyScopeOutput) == 1 else { return nil }
        var name: Unmanaged<CFString>?, size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        var place = Volume.address(kAudioObjectPropertyName, kAudioObjectPropertyScopeGlobal)
        guard AudioObjectGetPropertyData(id, &place, 0, nil, &size, &name) == noErr,
              let name = name?.takeRetainedValue() as String? else { return nil }
        guard name != Beat.deviceName else { return nil }        // our own, for listening
        self.id = id
        self.name = name
        let lower = name.lowercased()
        switch Self.number(id, kAudioDevicePropertyTransportType, kAudioObjectPropertyScopeGlobal) {
        case kAudioDeviceTransportTypeBuiltIn:
            let plug: UInt32 = 0x6864706E                    // "hdpn", something is in the headphone socket
            let isPlugged = Self.number(id, kAudioDevicePropertyDataSource, kAudioDevicePropertyScopeOutput) == plug
            symbol = isPlugged || lower.contains("headphone") ? "headphones" : "hifispeaker.fill"
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE:
            symbol = lower.contains("airpods max") ? "airpodsmax" : lower.contains("airpods pro") ? "airpodspro"
                : lower.contains("airpods") ? "airpods" : lower.contains("speaker") ? "hifispeaker.2.fill" : "headphones"
        case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort: symbol = "tv"
        case kAudioDeviceTransportTypeAirPlay: symbol = "airplayaudio"
        default: symbol = "hifispeaker.2.fill"
        }
    }

    static var all: [SoundOutput] {
        var place = Volume.address(kAudioHardwarePropertyDevices, kAudioObjectPropertyScopeGlobal), size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &place, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &place, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.compactMap(SoundOutput.init)
    }

    static var current: SoundOutput? {
        number(system, kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal).flatMap(SoundOutput.init)
    }

    static var currentUID: String? {
        guard let id = number(system, kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal) else { return nil }
        var text: Unmanaged<CFString>?, size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        var place = Volume.address(kAudioDevicePropertyDeviceUID, kAudioObjectPropertyScopeGlobal)
        guard AudioObjectGetPropertyData(id, &place, 0, nil, &size, &text) == noErr else { return nil }
        return text?.takeRetainedValue() as String?
    }

    /// Sends the sound here. False if macOS refused.
    @discardableResult func use() -> Bool {
        var id = self.id
        var place = Volume.address(kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal)
        return AudioObjectSetPropertyData(Self.system, &place, 0, nil, UInt32(MemoryLayout<AudioObjectID>.size), &id) == noErr
    }

    /// macOS calls back when the output changes, so nothing polls.
    static func watch(_ changed: @escaping @MainActor () -> Void) {
        var place = Volume.address(kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal)
        AudioObjectAddPropertyListenerBlock(system, &place, .main) { _, _ in MainActor.assumeIsolated { changed() } }
    }
}

// MARK: - Brightness (private API, looked up at runtime and skipped if missing)

enum Brightness {
    private static let library = dlopen(
        "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY)

    /// The built-in screen, even when an external one is the main display.
    private static var display: CGDirectDisplayID {
        var ids = [CGDirectDisplayID](repeating: 0, count: 8)
        var count: UInt32 = 0
        CGGetOnlineDisplayList(8, &ids, &count)
        return ids.prefix(Int(count)).first { CGDisplayIsBuiltin($0) != 0 } ?? CGMainDisplayID()
    }

    static var level: Float {
        get {
            guard let symbol = dlsym(library, "DisplayServicesGetBrightness") else { return 0 }
            typealias Get = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
            var value: Float = 0
            _ = unsafeBitCast(symbol, to: Get.self)(display, &value)
            return value
        }
        set {
            guard let symbol = dlsym(library, "DisplayServicesSetBrightness") else { return }
            typealias Set = @convention(c) (CGDirectDisplayID, Float) -> Int32
            _ = unsafeBitCast(symbol, to: Set.self)(display, min(1, max(0.02, newValue)))
        }
    }
}

// MARK: - Wi-Fi

enum Wifi {
    /// Signal from 0 to 1, or nil when off or not connected. The network's name isn't read.
    static var strength: Double? {
        guard let wifi = CWWiFiClient.shared().interface(), wifi.powerOn() else { return nil }
        let signal = wifi.rssiValue()
        return signal == 0 ? nil : min(1, max(0.1, Double(signal + 90) / 45))
    }
}

// MARK: - Dock

extension NSImage {
    /// A small picture of exactly the size needed, at double resolution.
    func shrunk(to side: CGFloat) -> NSImage {
        let size = NSSize(width: side, height: side)
        guard let pixels = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(side * 2), pixelsHigh: Int(side * 2), bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0) else { return self }
        pixels.size = size               // before the context is made, so it draws at double size
        guard let context = NSGraphicsContext(bitmapImageRep: pixels) else { return self }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.imageInterpolation = .high
        draw(in: NSRect(origin: .zero, size: size))
        NSGraphicsContext.restoreGraphicsState()
        let small = NSImage(size: size)
        small.addRepresentation(pixels)
        return small
    }
}

struct DockApp: Equatable {
    let url: URL
    let bundleID: String?
    var isRunning: Bool
    var isFront: Bool
    var name: String { url.deletingPathExtension().lastPathComponent }
}

@MainActor
enum DockReader {
    private static var icons: [URL: NSImage] = [:]

    static func icon(for url: URL) -> NSImage {
        if let icon = icons[url] { return icon }
        let full = NSWorkspace.shared.icon(forFile: url.path)
        // Shrunk once here. Drawing the full icons made the Dock page stutter as it opened.
        let icon = full.shrunk(to: 26)
        icons[url] = icon
        return icon
    }

    /// The apps kept in the Dock, in order, then any others that are running.
    static func apps(finder: Bool, onlyRunning: Bool) -> [DockApp] {
        let running = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && $0.bundleURL != nil
        }
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        var result: [DockApp] = []
        func add(_ url: URL, _ id: String?) {
            let url = url.standardizedFileURL
            guard !result.contains(where: { $0.url == url || (id != nil && $0.bundleID == id) })
            else { return }
            let isRunning = running.contains {
                $0.bundleIdentifier == id && id != nil || $0.bundleURL?.standardizedFileURL == url
            }
            if onlyRunning && !isRunning { return }
            result.append(DockApp(url: url, bundleID: id, isRunning: isRunning,
                                  isFront: id != nil && id == front))
        }
        let finderID = "com.apple.finder"
        if finder { add(URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app"), finderID) }
        let kept = CFPreferencesCopyAppValue("persistent-apps" as CFString, "com.apple.dock" as CFString)
        for tile in kept as? [[String: Any]] ?? [] {
            guard let data = tile["tile-data"] as? [String: Any],
                  let file = data["file-data"] as? [String: Any],
                  let address = file["_CFURLString"] as? String,
                  let url = URL(string: address), url.isFileURL,
                  FileManager.default.fileExists(atPath: url.path) else { continue }
            add(url, data["bundle-identifier"] as? String)
        }
        for app in running where app.bundleIdentifier != finderID {
            if let url = app.bundleURL { add(url, app.bundleIdentifier) }
        }
        return result
    }

    /// Unread badges by app name. Needs the Accessibility permission, and never asks for it.
    static func badges() -> [String: String] {
        guard AXIsProcessTrusted(),
              let dock = NSRunningApplication.runningApplications(
                withBundleIdentifier: "com.apple.dock").first else { return [:] }
        func value(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
            var result: CFTypeRef?
            AXUIElementCopyAttributeValue(element, name as CFString, &result)
            return result
        }
        let app = AXUIElementCreateApplication(dock.processIdentifier)
        AXUIElementSetMessagingTimeout(app, 0.25)
        var found: [String: String] = [:]
        for list in value(app, kAXChildrenAttribute) as? [AXUIElement] ?? [] {
            for item in value(list, kAXChildrenAttribute) as? [AXUIElement] ?? [] {
                if let badge = value(item, "AXStatusLabel") as? String, !badge.isEmpty,
                   let name = value(item, kAXTitleAttribute) as? String { found[name] = badge }
            }
        }
        return found
    }

    /// What holding a Dock icon offers.
    static func choices(for app: DockApp) -> HoldContent {
        let running = NSWorkspace.shared.runningApplications.first {
            $0.bundleURL?.standardizedFileURL == app.url || (app.bundleID != nil && $0.bundleIdentifier == app.bundleID)
        }
        var choices = [HoldChoice(title: app.isFront ? "All windows" : "Open", isCurrent: true) { open(app) }]
        choices.append(HoldChoice(title: "Show in Finder") {
            NSWorkspace.shared.activateFileViewerSelecting([app.url])
        })
        if let running {
            choices.append(HoldChoice(title: running.isHidden ? "Show" : "Hide") {
                if running.isHidden { running.unhide() } else { running.hide() }
            })
            if app.bundleID != "com.apple.finder" { choices.append(HoldChoice(title: "Quit") { running.terminate() }) }
        }
        return .choices(choices)
    }

    static func open(_ app: DockApp) {
        if app.isFront {                     // like Pock, tapping the front app shows its windows
            if let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CoreDockSendNotification") {
                typealias Send = @convention(c) (CFString, Int32) -> Void
                unsafeBitCast(symbol, to: Send.self)("com.apple.expose.front.awake" as CFString, 0)
            }
            return
        }
        NSWorkspace.shared.openApplication(at: app.url, configuration: .init(), completionHandler: nil)
    }
}

// MARK: - Weather (open-meteo.com, no account; only the chosen city's position is sent)

struct City: Identifiable, Decodable {
    let id: Int
    let name: String
    let latitude: Double
    let longitude: Double
    let country: String?
    let admin1: String?
    var label: String { [name, admin1, country].compactMap { $0 }.joined(separator: ", ") }
}

@MainActor
final class Weather: ObservableObject {
    static let shared = Weather()
    @Published private(set) var temperature: Int?
    @Published private(set) var symbol = "cloud"
    private var lastTry = Date.distantPast
    private var lastPlace = ""

    /// Safe to call often: it only asks the service every 30 minutes, or when the place changes.
    func updateIfNeeded(then done: @escaping () -> Void) {
        let prefs = Prefs.shared
        guard !prefs.city.isEmpty else { temperature = nil; return }
        let place = "\(prefs.latitude),\(prefs.longitude),\(prefs.fahrenheit)"
        guard place != lastPlace || Date().timeIntervalSince(lastTry) > 1800 else { return }
        lastTry = Date()
        lastPlace = place
        let unit = prefs.fahrenheit ? "fahrenheit" : "celsius"
        guard let url = URL(string: "https://api.open-meteo.com/v1/forecast?latitude=\(prefs.latitude)"
            + "&longitude=\(prefs.longitude)&current=temperature_2m,weather_code,is_day"
            + "&temperature_unit=\(unit)") else { return }
        struct Reply: Decodable {
            struct Current: Decodable { let temperature_2m: Double; let weather_code: Int; let is_day: Int }
            let current: Current
        }
        Task {
            guard let data = await Web.fetch(url), place == self.lastPlace,
                  let now = try? JSONDecoder().decode(Reply.self, from: data).current else { return }
            self.temperature = Int(now.temperature_2m.rounded())
            self.symbol = Self.symbol(code: now.weather_code, isDay: now.is_day == 1)
            done()
        }
    }

    static func search(_ name: String) async -> [City] {
        var parts = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")!
        parts.queryItems = [URLQueryItem(name: "name", value: name), URLQueryItem(name: "count", value: "6")]
        struct Reply: Decodable { let results: [City]? }
        guard let url = parts.url, let data = await Web.fetch(url) else { return [] }
        return (try? JSONDecoder().decode(Reply.self, from: data).results) ?? []
    }

    private static func symbol(code: Int, isDay: Bool) -> String {
        switch code {
        case 0, 1: return isDay ? "sun.max.fill" : "moon.stars.fill"
        case 2: return isDay ? "cloud.sun.fill" : "cloud.moon.fill"
        case 45, 48: return "cloud.fog.fill"
        case 51...57: return "cloud.drizzle.fill"
        case 61...67, 80...82: return "cloud.rain.fill"
        case 71...77, 85, 86: return "cloud.snow.fill"
        case 95...99: return "cloud.bolt.rain.fill"
        default: return "cloud.fill"
        }
    }
}
