// A place to park files for a moment. It only remembers where they are: nothing is copied,
// moved or deleted, and the list is forgotten when Archipelago quits.
import AppKit
import QuickLookThumbnailing

@MainActor
final class Shelf: ObservableObject {
    static let shared = Shelf()

    struct Item: Identifiable {
        let url: URL
        var picture: NSImage
        var id: URL { url }
        var name: String { url.lastPathComponent }
    }

    @Published private(set) var items: [Item] = []
    var onChange: () -> Void = {}

    func add(_ urls: [URL]) {
        for url in urls.map(\.standardizedFileURL) where !items.contains(where: { $0.url == url }) {
            items.append(Item(url: url, picture: NSWorkspace.shared.icon(forFile: url.path)))
            loadPreview(url)
        }
        onChange()
    }

    func remove(_ url: URL) {
        items.removeAll { $0.url == url }
        onChange()
    }

    func clear() {
        items.removeAll()
        onChange()
    }

    /// Opens the AirDrop window for one file, or for everything on the shelf.
    func airDrop(_ only: URL? = nil) {
        items.removeAll { !FileManager.default.fileExists(atPath: $0.url.path) }
        onChange()
        send(only.map { [$0] } ?? items.map(\.url))
    }

    /// Opens the AirDrop window for these files, whether they are on the shelf or not.
    func send(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        NSApp.activate(ignoringOtherApps: true)
        if let service = NSSharingService(named: .sendViaAirDrop), service.canPerform(withItems: urls) {
            service.perform(withItems: urls)
        } else {
            Live.shared.notify("exclamationmark.triangle.fill", "AirDrop needs Wi-Fi and Bluetooth on", .orange)
        }
    }

    /// For the AirDrop button while the shelf is empty.
    func chooseAndSend() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.prompt = "AirDrop"
        panel.message = "Choose files to send with AirDrop"
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK { send(panel.urls) }
    }

    private func loadPreview(_ url: URL) {
        let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: 56, height: 56),
                                                   scale: 2, representationTypes: .thumbnail)
        Task {
            guard let preview = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request),
                  let index = self.items.firstIndex(where: { $0.url == url }) else { return }
            self.items[index].picture = preview.nsImage
            self.onChange()
        }
    }
}

/// Notices when a file starts being dragged anywhere, so the island can offer itself.
@MainActor
final class DragWatcher {
    var changed: (_ isDragging: Bool) -> Void = { _ in }
    private var monitor: Any?
    private var lastCount = NSPasteboard(name: .drag).changeCount
    private var lastCheck = Date.distantPast
    private var isDragging = false

    func set(_ on: Bool) {
        if on, monitor == nil {
            // Runs only while the mouse button is down and moving.
            monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDragged, .leftMouseUp]) {
                [weak self] event in
                let isUp = event.type == .leftMouseUp
                MainActor.assumeIsolated { self?.mouse(isUp: isUp) }
            }
        } else if !on, let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
    }

    private func mouse(isUp: Bool) {
        if isUp {
            guard isDragging else { return }
            isDragging = false
            changed(false)
            return
        }
        guard !isDragging, Date().timeIntervalSince(lastCheck) > 0.15 else { return }
        lastCheck = Date()
        let board = NSPasteboard(name: .drag)
        guard board.changeCount != lastCount else { return }
        lastCount = board.changeCount
        if board.types?.contains(.fileURL) == true {
            isDragging = true
            changed(true)
        }
    }
}
