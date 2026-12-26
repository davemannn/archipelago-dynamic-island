// What the closed island shows on its left and right while nothing plays.
import SwiftUI

enum ClosedSlot: String, CaseIterable, Identifiable {
    case none, eyes, clock, date, weather, battery, cpu, todo, agents
    var id: String { rawValue }
    var name: String {
        switch self {
        case .none: return "Nothing"
        case .eyes: return "Eyes"
        case .clock: return "Clock"
        case .date: return "Date"
        case .weather: return "Weather"
        case .battery: return "Battery"
        case .cpu: return "Processor"
        case .todo: return "To-dos left"
        case .agents: return "Claude Code"
        }
    }
    /// Fixed, so a changing value never makes the island jump.
    var width: CGFloat {
        switch self {
        case .none: return 0
        case .eyes: return Eyes.size.width
        case .clock: return 60
        case .date: return 76
        case .weather: return 50
        case .battery, .cpu: return 56
        case .todo, .agents: return 40
        }
    }
}

struct ClosedSlotView: View {
    let slot: ClosedSlot
    let ink: Color
    @ObservedObject private var live = Live.shared
    @ObservedObject private var prefs = Prefs.shared
    @ObservedObject private var weather = Weather.shared
    @ObservedObject private var todos = Todos.shared
    @ObservedObject private var agents = Agents.shared

    var body: some View {
        Group {
            switch slot {
            case .none: EmptyView()
            case .eyes: Eyes(kind: prefs.eyes).frame(height: Eyes.size.height)
            case .clock: TimelineView(.everyMinute) { Text($0.date, format: .dateTime.hour().minute()) }
            case .date: TimelineView(.everyMinute) { Text($0.date, format: .dateTime.weekday(.abbreviated).day().month(.abbreviated)) }
            case .weather: label(weather.symbol, weather.temperature.map { "\($0)°" } ?? "–°")
            case .battery:
                if let battery = live.battery { label(battery.isPluggedIn ? "bolt.fill" : "battery.75", "\(battery.percent)%", battery.isPluggedIn ? .green : battery.percent <= lowBatteryPercent ? .red : nil) }
            case .cpu: Processor(ink: ink)
            case .todo: label("checklist", "\(todos.open.count)")
            case .agents:
                label("terminal", agents.waiting > 0 ? "\(agents.waiting)" : agents.working > 0 ? "\(agents.working)" : "–", agents.waiting > 0 ? .red : agents.working > 0 ? .orange : nil)
                    .accessibilityLabel("Claude Code: \(agents.summary)")
            }
        }
        .font(.system(size: 12, weight: .medium)).monospacedDigit().foregroundStyle(ink).lineLimit(1).minimumScaleFactor(0.8)
        .frame(width: slot.width)
    }

    private func label(_ symbol: String, _ text: String, _ color: Color? = nil) -> some View {
        HStack(spacing: 4) { Image(systemName: symbol).font(.system(size: 11)).foregroundStyle(color ?? ink.opacity(0.75)); Text(text) }
    }

    /// Apart, so only this one draws again with every reading.
    private struct Processor: View {
        @ObservedObject private var stats = SystemStats.shared
        let ink: Color
        var body: some View {
            HStack(spacing: 4) { Image(systemName: "cpu").font(.system(size: 11)).foregroundStyle(ink.opacity(0.75)); Text(stats.cpuText) }
        }
    }
}
