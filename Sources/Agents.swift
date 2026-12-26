// Shows what Claude Code is doing. It keeps a small file for each session with its state, and macOS tells
// us when one changes. Only the state, the name and the folder are read, never a conversation.
import AppKit
import SwiftUI

struct Agent: Identifiable, Equatable {
    enum State: Equatable { case working, waiting, idle }
    let id: pid_t
    let name: String, folder: String
    let state: State
    let since: Date

    var stateName: String { state == .working ? "Working" : state == .waiting ? "Waiting for you" : "Ready" }
    var color: Color { state == .working ? .orange : state == .waiting ? .red : .green }

    init(id: pid_t, name: String, folder: String, state: State, since: Date) {
        (self.id, self.name, self.folder, self.state, self.since) = (id, name, folder, state, since)
    }

    init?(_ data: Data) {
        guard let info = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let pid = info["pid"] as? Int,
              let status = info["status"] as? String else { return nil }
        id = pid_t(pid)
        folder = URL(fileURLWithPath: info["cwd"] as? String ?? "").lastPathComponent
        name = (info["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? folder
        let asks = info["waitingFor"] != nil && !(info["waitingFor"] is NSNull)
        state = asks || status.contains("wait") || status.contains("action") ? .waiting : status == "idle" ? .idle : .working
        let time = info["statusUpdatedAt"] as? Double ?? info["updatedAt"] as? Double ?? 0
        since = time > 0 ? Date(timeIntervalSince1970: time / 1000) : Date()
    }
}

@MainActor
final class Agents: ObservableObject {
    static let shared = Agents()
    @Published private(set) var all: [Agent] = []
    var changed: () -> Void = {}
    /// Finished, or needs an answer.
    var tell: (_ symbol: String, _ text: String, _ color: Color?) -> Void = { _, _, _ in }
    private var stream: FSEventStreamRef?
    static let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/sessions")

    var working: Int { all.filter { $0.state == .working }.count }
    var waiting: Int { all.filter { $0.state == .waiting }.count }
    var summary: String { waiting > 0 ? "\(waiting) waiting" : working > 0 ? "\(working) working" : all.isEmpty ? "No agents" : "Ready" }

    func update() {
        guard Prefs.shared.agents else {
            stop()
            if !all.isEmpty { all = []; changed() }
            return
        }
        if stream == nil { watch() }
        read(isFirst: all.isEmpty)
    }

    private func watch() {
        guard FileManager.default.fileExists(atPath: Self.folder.path) else { return }
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        stream = FSEventStreamCreate(nil, { _, info, _, _, _, _ in
            guard let info else { return }
            let agents = Unmanaged<Agents>.fromOpaque(info).takeUnretainedValue()
            MainActor.assumeIsolated { agents.read(isFirst: false) }
        }, &context, [Self.folder.path] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.4,
           FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents))
        guard let stream else { return }
        FSEventStreamSetDispatchQueue(stream, .main)
        FSEventStreamStart(stream)
    }

    private func stop() {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }

    private func read(isFirst: Bool) {
        let files = (try? FileManager.default.contentsOfDirectory(at: Self.folder, includingPropertiesForKeys: nil)) ?? []
        // Next to these are keys, which are none of our business.
        let found = files.filter { $0.pathExtension == "json" }.compactMap { (try? Data(contentsOf: $0)).flatMap(Agent.init) }
            .filter { Self.isRunning($0.id) }
            .sorted { ($0.state == .waiting ? 0 : $0.state == .working ? 1 : 2, $1.since) < ($1.state == .waiting ? 0 : $1.state == .working ? 1 : 2, $0.since) }
        guard found != all else { return }
        let before = all
        all = found
        changed()
        guard !isFirst else { return }
        for agent in found {
            guard let was = before.first(where: { $0.id == agent.id }), was.state != agent.state else { continue }
            if agent.state == .waiting {
                tell("hand.raised.fill", "Claude needs you: \(agent.folder)", .orange)
            } else if agent.state == .idle, was.state == .waiting || agent.since.timeIntervalSince(was.since) > 15 {
                tell("checkmark.circle.fill", "Claude is done: \(agent.folder)", .green)
            }
        }
    }

    /// A session that crashed leaves its file behind.
    private static func isRunning(_ id: pid_t) -> Bool {
        var path = [CChar](repeating: 0, count: 4096)
        guard proc_pidpath(id, &path, UInt32(path.count)) > 0 else { return false }
        return String(cString: path).lowercased().contains("claude") || String(cString: path).hasSuffix("/node")
    }

    /// Brings the app it runs in to the front, such as Terminal or VS Code.
    func open(_ agent: Agent) {
        var id = agent.id
        for _ in 0..<12 where id > 1 {
            if let app = NSRunningApplication(processIdentifier: id), app.activationPolicy == .regular { app.activate(options: []); return }
            var info = proc_bsdinfo()
            guard proc_pidinfo(id, PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdinfo>.size)) > 0 else { return }
            id = pid_t(info.pbi_ppid)
        }
    }
}
