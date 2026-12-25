// Buttons people make themselves: open an app or a website, or run a Shortcut or a script.
import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct CustomButton: Codable, Equatable, Identifiable {
    enum Kind: String, Codable, CaseIterable {
        case app, website, shortcut, script
        var name: String { rawValue.capitalized }
        var symbol: String {
            switch self {
            case .app: return "app"
            case .website: return "globe"
            case .shortcut: return "square.stack.3d.up"
            case .script: return "terminal"
            }
        }
    }

    var id = String(UUID().uuidString.prefix(8))
    var kind = Kind.app
    var target = ""              // a path, an address, a Shortcut's name or a command
    var title = ""               // empty uses the suggestion below
    var symbol = ""              // empty uses the kind's own
    var showsTitle = false

    var name: String {
        let typed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return typed.isEmpty ? suggestedName : typed
    }

    var suggestedName: String {
        switch kind {
        case .app: return target.isEmpty ? "App" : URL(fileURLWithPath: target).deletingPathExtension().lastPathComponent
        case .website:
            guard let host = url?.host else { return "Website" }
            return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        case .shortcut: return target.isEmpty ? "Shortcut" : target
        case .script: return "Script"
        }
    }

    var shownSymbol: String { symbol.isEmpty ? kind.symbol : symbol }

    /// The website, with https added if it was left out.
    var url: URL? {
        let text = target.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        // "mailto:x" has a scheme, "localhost:3000" has a port.
        let hasScheme = text.range(of: "^[A-Za-z][A-Za-z0-9+.-]*:(?![0-9])", options: .regularExpression) != nil
        let isLocal = text.hasPrefix("localhost") || text.hasPrefix("127.0.0.1")     // rarely has https
        guard let url = URL(string: hasScheme ? text : (isLocal ? "http://" : "https://") + text) else { return nil }
        let isWeb = ["http", "https"].contains(url.scheme?.lowercased() ?? "")
        return isWeb && (url.host ?? "").isEmpty ? nil : url
    }

    /// What is still missing, or nil when the button is ready.
    var problem: String? {
        let isEmpty = target.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        switch kind {
        case .app: return isEmpty ? "Choose an app." : nil
        case .website: return isEmpty ? "Type an address." : url == nil ? "That address doesn't look right." : nil
        case .shortcut: return isEmpty ? "Choose a Shortcut." : nil
        case .script: return isEmpty ? "Type a command." : nil
        }
    }

    /// Its width on the Touch Bar, in points.
    var width: CGFloat {
        guard showsTitle else { return 44 }
        let text = (name as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 15)]).width
        return min(200, text.rounded(.up) + 50)
    }
}

// MARK: - Doing it

@MainActor
extension CustomButton {
    private var dockApp: DockApp {
        let url = URL(fileURLWithPath: target).standardizedFileURL
        let id = Bundle(url: url)?.bundleIdentifier
        let running = NSWorkspace.shared.runningApplications.first { $0.bundleURL?.standardizedFileURL == url }
        return DockApp(url: url, bundleID: id, isRunning: running != nil, isFront: running?.isActive == true)
    }

    func run() {
        guard problem == nil else { return fail(problem ?? "") }
        switch kind {
        case .app:
            guard FileManager.default.fileExists(atPath: target) else { return fail("The app isn't there any more") }
            DockReader.open(dockApp)
        case .website:
            if let url, !NSWorkspace.shared.open(url) { fail("Nothing can open that address") }
        case .shortcut: start("/usr/bin/shortcuts", ["run", target])
        case .script: start("/bin/zsh", ["-lc", target])
        }
    }

    /// What holding it offers.
    var choices: HoldContent {
        let edit = HoldChoice(title: "Edit…") { SettingsWindow.show(.layout) }
        switch kind {
        case .app:
            guard case .choices(let list) = DockReader.choices(for: dockApp) else { return .choices([edit]) }
            return .choices(list + [edit])
        case .website:
            return .choices([HoldChoice(title: "Open", isCurrent: true) { run() },
                             HoldChoice(title: "Copy link") {
                                 NSPasteboard.general.clearContents()
                                 NSPasteboard.general.setString(url?.absoluteString ?? target, forType: .string)
                             }, edit])
        case .shortcut, .script: return .choices([HoldChoice(title: "Run", isCurrent: true) { run() }, edit])
        }
    }

    private func fail(_ message: String) { Live.shared.notify("exclamationmark.triangle.fill", "\(name): \(message)", .red) }

    /// Runs in the background and shows the first line it prints at the top of the screen.
    private func start(_ program: String, _ arguments: [String]) {
        let process = Process(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: program)
        process.arguments = arguments
        process.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = output
        do { try process.run() } catch { return fail(error.localizedDescription) }
        let button = self
        DispatchQueue.global(qos: .utility).async {
            // Read everything so the script never blocks, but keep only the start.
            var kept = Data()
            while case let part = output.fileHandleForReading.availableData, !part.isEmpty {
                if kept.count < 4096 { kept.append(part) }
            }
            process.waitUntilExit()
            let status = process.terminationStatus
            let line = String(decoding: kept.prefix(4096), as: UTF8.self).split(whereSeparator: \.isNewline)
                .map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty }
            DispatchQueue.main.async {
                if status != 0 {
                    button.fail(line ?? "stopped with error \(status)")
                } else {
                    Live.shared.notify("checkmark.circle.fill", line ?? "\(button.name) done", .green)
                }
            }
        }
    }

    /// The names of the Shortcuts on this Mac.
    static func shortcuts() async -> [String] {
        await withCheckedContinuation { done in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process(), output = Pipe()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
                process.arguments = ["list"]
                process.standardOutput = output
                process.standardError = FileHandle.nullDevice
                guard (try? process.run()) != nil else { return done.resume(returning: []) }
                let data = output.fileHandleForReading.readDataToEndOfFile()
                done.resume(returning: String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline).map(String.init))
            }
        }
    }
}

// MARK: - Making one

struct ButtonForm: View {
    @State var button: CustomButton
    let isNew: Bool
    let save: (CustomButton) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var shortcuts: [String]?

    private static let symbols = [
        "star.fill", "heart.fill", "bolt.fill", "flame.fill", "sparkles", "house.fill", "briefcase.fill", "book.fill",
        "globe", "link", "envelope.fill", "message.fill", "phone.fill", "video.fill", "camera.fill", "photo.fill",
        "music.note", "headphones", "gamecontroller.fill", "tv", "terminal", "hammer.fill", "ladybug.fill", "gearshape.fill",
        "folder.fill", "doc.fill", "trash.fill", "square.and.arrow.up", "arrow.clockwise", "play.fill", "magnifyingglass",
        "pencil", "lightbulb.fill", "moon.fill", "sun.max.fill", "lock.fill", "cart.fill", "creditcard.fill", "map.fill", "airplane",
    ].filter { NSImage(systemSymbolName: $0, accessibilityDescription: nil) != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(isNew ? "New button" : "Edit button").font(.title3.bold())
            HStack {
                Spacer()
                CustomPicture(button: button).environment(\.colorScheme, .dark)
                    .animation(.spring(response: 0.3, dampingFraction: 0.8), value: button.showsTitle)
                Spacer()
            }
            .padding(.vertical, 10)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.black))

            Picker("Kind", selection: Binding(get: { button.kind }, set: { kind in
                guard kind != button.kind else { return }
                button.kind = kind
                button.target = ""
            })) {
                ForEach(CustomButton.Kind.allCases, id: \.self) { Text($0.name).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden()

            target.frame(height: 100, alignment: .top)

            HStack {
                TextField("Name", text: $button.title, prompt: Text(button.suggestedName))
                    .textFieldStyle(.roundedBorder)
                Toggle("Show it on the button", isOn: $button.showsTitle)
            }
            // The same height for every kind, so the sheet never has to resize.
            Group {
                if button.kind == .app {
                    Text("The button uses the app's own icon.").font(.caption).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                } else {
                    symbolGrid
                }
            }
            .frame(height: 124)

            HStack {
                Button("Try it") { button.run() }.disabled(button.problem != nil)
                if let problem = button.problem { Text(problem).font(.caption).foregroundStyle(.secondary) }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(isNew ? "Add" : "Save") { save(button); dismiss() }
                    .keyboardShortcut(.defaultAction).disabled(button.problem != nil)
            }
        }
        .padding(20)
        .frame(width: 480)
        .task(id: button.kind) {
            if button.kind == .shortcut && shortcuts == nil { shortcuts = await CustomButton.shortcuts() }
        }
    }

    @ViewBuilder private var target: some View {
        switch button.kind {
        case .app:
            HStack {
                Text(button.target.isEmpty ? "No app chosen" : button.suggestedName)
                    .foregroundStyle(button.target.isEmpty ? .secondary : .primary)
                Spacer()
                Button("Choose app…", action: chooseApp)
            }
        case .website:
            TextField("Address", text: $button.target, prompt: Text("youtube.com")).textFieldStyle(.roundedBorder)
        case .shortcut:
            if let shortcuts, shortcuts.isEmpty {
                HStack {
                    Text("You have no Shortcuts yet.").foregroundStyle(.secondary)
                    Spacer()
                    Button("Open Shortcuts") { NSWorkspace.shared.open(URL(string: "shortcuts://")!) }
                }
            } else {
                Picker("Shortcut", selection: $button.target) {
                    Text(shortcuts == nil ? "Loading…" : "Choose…").tag("")
                    // Keep one that was renamed or deleted visible, so it can be changed.
                    if !button.target.isEmpty, shortcuts?.contains(button.target) != true { Text(button.target).tag(button.target) }
                    ForEach(shortcuts ?? [], id: \.self) { Text($0).tag($0) }
                }
            }
        case .script:
            VStack(alignment: .leading, spacing: 6) {
                TextField("Command", text: $button.target, prompt: Text("open ~/Downloads"), axis: .vertical)
                    .font(.system(size: 12, design: .monospaced)).lineLimit(2...5).textFieldStyle(.roundedBorder)
                Text("Runs with zsh in your home folder, with your own permissions. The first line it prints shows at the top of the screen. Don't put passwords here.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var symbolGrid: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 10), spacing: 4) {
            ForEach(Self.symbols, id: \.self) { symbol in
                let isOn = button.shownSymbol == symbol
                Button { button.symbol = symbol } label: {
                    Image(systemName: symbol).font(.system(size: 14)).foregroundStyle(isOn ? Color.white : .primary)
                        .frame(maxWidth: .infinity).frame(height: 28)
                        .background(RoundedRectangle(cornerRadius: 6).fill(isOn ? Color.accentColor : .primary.opacity(0.06)))
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
                .accessibilityLabel(symbol.replacingOccurrences(of: ".", with: " "))
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
    }

    private func chooseApp() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.prompt = "Choose"
        if panel.runModal() == .OK, let url = panel.url { button.target = url.path }
    }
}

/// A made button as it looks on the Touch Bar.
struct CustomPicture: View {
    @ObservedObject private var prefs = Prefs.shared
    let button: CustomButton
    private var widget: Widget { .custom(button.id) }
    var body: some View {
        BarKey(width: button.width, color: BarButton.face(widget).map(Color.init(nsColor:))) {
            HStack(spacing: 7) {
                if button.kind == .app && !button.target.isEmpty {
                    Image(nsImage: DockReader.icon(for: URL(fileURLWithPath: button.target))).resizable().frame(width: 22, height: 22)
                } else {
                    Image(systemName: button.shownSymbol).foregroundStyle(prefs.colors == .icons ? Color(nsColor: widget.color) : .white)
                }
                if button.showsTitle { Text(button.name) }
            }
        }
    }
}
