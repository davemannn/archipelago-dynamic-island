// A short to-do list, and a nudge to drink some water. Saved on this Mac only.
import AppKit
import SwiftUI

struct Todo: Codable, Identifiable, Equatable {
    var id = UUID()
    var text: String
    var due: Date?
    var isDone = false
    var wasReminded = false

    /// "Call mum tomorrow 6pm" becomes "Call mum", due tomorrow at six.
    static func read(_ typed: String, now: Date = Date()) -> Todo? {
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        // "in 20 minutes" isn't something macOS finds by itself.
        if let match = text.range(of: #"\s*\bin (\d{1,3}) ?(m|min|mins|minutes?|h|hrs?|hours?)$"#, options: [.regularExpression, .caseInsensitive]) {
            let part = text[match].lowercased(), number = Double(part.filter(\.isNumber)) ?? 0
            let isHours = part.range(of: #"\d ?h"#, options: .regularExpression) != nil
            let rest = text[..<match.lowerBound].trimmingCharacters(in: .whitespaces)
            if !rest.isEmpty { return Todo(text: rest, due: now.addingTimeInterval(number * (isHours ? 3600 : 60))) }
        }
        let whole = NSRange(text.startIndex..., in: text)
        if let finder = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue),
           let match = finder.matches(in: text, range: whole).last, let date = match.date, date > now, let range = Range(match.range, in: text) {
            var rest = text
            rest.removeSubrange(range)
            rest = rest.replacingOccurrences(of: #"\s+(at|on|by)\s*$"#, with: "", options: [.regularExpression, .caseInsensitive])
                .replacingOccurrences(of: #"\s{2,}"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
            if !rest.isEmpty { return Todo(text: rest, due: date) }
        }
        return Todo(text: text)
    }
}

@MainActor
final class Todos: ObservableObject {
    static let shared = Todos()
    @Published private(set) var items: [Todo] = [] { didSet { save(); changed(); wait() } }
    @Published private(set) var glasses = 0
    var changed: () -> Void = {}
    var remind: (_ symbol: String, _ text: String) -> Void = { _, _ in }
    private var timer: Timer?, waterTimer: Timer?
    private let store = UserDefaults.standard

    var open: [Todo] { items.filter { !$0.isDone }.sorted { ($0.due ?? .distantFuture) < ($1.due ?? .distantFuture) } }
    /// What's left first, then what was done.
    var sorted: [Todo] { open + items.filter(\.isDone) }

    private init() {
        items = (try? JSONDecoder().decode([Todo].self, from: store.data(forKey: "todos") ?? Data())) ?? []
        glasses = store.string(forKey: "waterDay") == Self.today ? store.integer(forKey: "glasses") : 0
        wait()
    }

    private func save() { if let data = try? JSONEncoder().encode(items) { store.set(data, forKey: "todos") } }

    func add(_ typed: String) { if let todo = Todo.read(typed), items.count < 200 { items.append(todo) } }
    func toggle(_ id: UUID) { if let at = items.firstIndex(where: { $0.id == id }) { items[at].isDone.toggle() } }
    func remove(_ id: UUID) { items.removeAll { $0.id == id } }
    func clearDone() { items.removeAll(where: \.isDone) }

    /// One timer, for whatever is due first.
    private func wait() {
        timer?.invalidate()
        guard let next = items.filter({ !$0.isDone && !$0.wasReminded }).compactMap(\.due).min() else { return }
        let timer = Timer(fire: max(next, Date().addingTimeInterval(0.5)), interval: 0, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.due() } }
        timer.tolerance = 1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func due() {
        let now = Date(), ready = items.filter { !$0.isDone && !$0.wasReminded && ($0.due ?? .distantFuture) <= now }
        guard !ready.isEmpty else { return wait() }
        remind("checklist", ready.count == 1 ? ready[0].text : "\(ready.count) to-dos are due")
        items = items.map { item in
            var item = item
            if ready.contains(where: { $0.id == item.id }) { item.wasReminded = true }
            return item
        }
    }

    // MARK: Water

    private static var today: String { Date().formatted(.iso8601.year().month().day()) }

    func drink(_ count: Int = 1) {
        if store.string(forKey: "waterDay") != Self.today { glasses = 0 }
        glasses = max(0, glasses + count)
        store.set(Self.today, forKey: "waterDay")
        store.set(glasses, forKey: "glasses")
        waitForWater()
    }

    /// Starts again after every glass, and after the setting changes.
    func waitForWater() {
        waterTimer?.invalidate()
        let minutes = Prefs.shared.waterMinutes
        guard minutes > 0 else { return }
        waterTimer = Timer.scheduledTimer(withTimeInterval: minutes * 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                // Nobody there, no need to nudge.
                guard let self, Saver.idleSeconds < 300 else { return }
                if self.store.string(forKey: "waterDay") != Self.today { self.glasses = 0 }
                self.remind("drop.fill", "Time for some water")
            }
        }
        waterTimer?.tolerance = 30
    }
}
