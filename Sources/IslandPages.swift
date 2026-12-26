// What opens inside the screen island: the row of buttons, and the pages behind them.
import AppKit
import SwiftUI

enum IslandPage: Equatable { case home, shelf, clips, apps, controls, stats, visualizer, todo, maths, agents, messages, more }

/// What the open island shows while nothing plays.
enum IslandIdle: String, CaseIterable, Identifiable {
    case clips, banner, clock, visualizer
    var id: String { rawValue }
    var name: String {
        switch self {
        case .clips: return "Clipboard history"
        case .banner: return "Name banner"
        case .clock: return "Time and date"
        case .visualizer: return "Visualizer"
        }
    }
}

extension Widget {
    /// Everything that can go on the island's row, readings first. Music has its own place there.
    @MainActor static var forIsland: [Widget] {
        [.battery, .memory, .calendar, .weather, .shelf, .clips, .visualizer, .timer, .awake, .apps, .controls, .output, .todo, .maths, .grab, .agents]
            + Prefs.shared.buttons.map { .custom($0.id) }
    }
    static let islandDefault: [Widget] = [.battery, .memory, .calendar, .shelf, .clips, .visualizer, .awake]

    /// Shows text, so it goes on the left.
    var isReading: Bool { [.battery, .memory, .calendar, .weather].contains(self) }

    var islandPage: IslandPage? {
        switch self {
        case .shelf: return .shelf
        case .clips: return .clips
        case .apps: return .apps
        case .controls: return .controls
        case .memory: return .stats
        case .visualizer: return .visualizer
        case .todo: return .todo
        case .maths: return .maths
        case .agents: return .agents
        default: return nil
        }
    }
}

extension View {
    /// Right-click for what holding the button offers on the Touch Bar.
    @ViewBuilder func choices(for widget: Widget) -> some View {
        contextMenu {
            if case .choices(let choices)? = Live.shared.choices(widget) {
                ForEach(Array(choices.enumerated()), id: \.offset) { _, choice in
                    Button { choice.pick() } label: {
                        if choice.isCurrent { Label(choice.title, systemImage: "checkmark") } else { Text(choice.title) }
                    }
                }
            }
            Divider()
            Button("Arrange the island…") { Live.shared.openIslandSettings() }
        }
    }
}

// MARK: - The row

struct IslandTools: View {
    @ObservedObject var model: IslandModel
    @ObservedObject private var live = Live.shared
    @ObservedObject private var prefs = Prefs.shared
    @ObservedObject private var shelf = Shelf.shared
    @ObservedObject private var weather = Weather.shared
    let ink: Color

    private var shown: [Widget] {
        var list = prefs.islandTools.filter { ($0 != .shelf || prefs.shelf) && ($0 != .battery || live.battery != nil) }
        // A running timer always has a way to stop it.
        if live.focusEnd != nil, !list.contains(.timer) { list.append(.timer) }
        if live.meeting?.isNow == true, !list.contains(.calendar) { list.append(.calendar) }      // and a meeting a way in
        // The way into a meeting needs the room.
        if live.meeting?.isNow == true { list.removeAll { $0 == .memory } }
        return list
    }

    var body: some View {
        HStack(spacing: 10) {
            GeometryReader { area in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(shown.filter(\.isReading)) { reading($0).choices(for: $0) }
                        Spacer(minLength: 0)
                        ForEach(shown.filter { !$0.isReading }) { button($0).choices(for: $0) }
                    }
                    .frame(minWidth: area.size.width, minHeight: 24)
                }
            }
            .frame(height: 24)
            IslandButton(symbol: "ellipsis", label: "Everything else", color: ink) { model.show(.more) }
            IslandButton(symbol: "gearshape", label: "Settings", color: ink) { live.openSettings() }
        }
        .buttonStyle(.plain)
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(ink.opacity(0.7))
    }

    private func color(_ widget: Widget, isOn: Bool = false) -> Color {
        isOn ? .themeAccent : prefs.islandColors ? Color(nsColor: widget.color) : ink
    }

    @ViewBuilder private func reading(_ widget: Widget) -> some View {
        switch widget {
        case .battery:
            if let battery = live.battery {
                Button { live.perform(.battery) } label: {
                    Label { Text(SystemStats.pad("\(battery.percent)%", to: 4)).monospacedDigit() } icon: {
                        Image(systemName: battery.isPluggedIn ? "bolt.fill" : "battery.75").frame(width: 18)
                    }
                    .fixedSize()
                    .foregroundStyle(battery.isPluggedIn ? .green : battery.percent <= lowBatteryPercent ? .red : ink.opacity(0.7))
                }
                .help("Battery")
            }
        case .memory:
            Button { model.show(.stats) } label: { StatsLabel(color: prefs.islandColors ? color(.memory) : nil) }.help("System stats")
        case .calendar:
            if let meeting = live.meeting, meeting.isNow {
                Button { NSWorkspace.shared.open(meeting.url) } label: {
                    Label("Join \(meeting.title)", systemImage: "video.fill").lineLimit(1).foregroundStyle(.white)
                        .padding(.horizontal, 9).frame(height: 22).background(Capsule().fill(.green.opacity(0.75))).frame(maxWidth: 170, alignment: .leading)
                }
                .help("Opens the \(meeting.service) link")
            } else if let event = live.nextEvent {
                Button { live.openCalendar() } label: {
                    Label { Text(event) } icon: { Image(systemName: "calendar").foregroundStyle(color(.calendar).opacity(0.8)) }
                        .lineLimit(1).frame(maxWidth: 130, alignment: .leading)
                }
                .help(event)
            }
        case .weather:
            Button { live.perform(.weather) } label: {
                Label { Text(weather.temperature.map { "\($0)°" } ?? "–°").monospacedDigit() } icon: {
                    Image(systemName: weather.symbol).foregroundStyle(color(.weather).opacity(0.8))
                }
                .fixedSize()
            }
            .help(prefs.city.isEmpty ? "Choose a city" : prefs.city)
        default: EmptyView()
        }
    }

    @ViewBuilder private func button(_ widget: Widget) -> some View {
        switch widget {
        case .timer:
            IslandButton(symbol: "timer", label: live.focusEnd == nil ? "Start the \(prefs.focusMinutes)-minute focus timer" : "Stop the focus timer",
                         color: color(widget, isOn: live.focusEnd != nil)) { live.toggleFocus() }
        case .awake:
            IslandButton(symbol: live.isAwake ? "cup.and.saucer.fill" : "cup.and.saucer", label: live.isAwake ? "Let the Mac sleep" : "Keep the Mac awake",
                         color: color(widget, isOn: live.isAwake)) { live.toggleAwake() }
        case .shelf:
            IslandButton(symbol: shelf.items.isEmpty ? "tray" : "tray.full.fill", label: "File shelf and AirDrop", color: color(widget)) { model.show(.shelf) }
        case .output:
            IslandButton(symbol: live.outputSymbol, label: "Sound output: \(SoundOutput.current?.name ?? "none"). Click for the next one",
                         color: color(widget)) { live.perform(.output) }
        case .custom:
            if let custom = widget.custom {
                if custom.kind == .app {
                    Button { custom.run() } label: {
                        Image(nsImage: DockReader.icon(for: URL(fileURLWithPath: custom.target))).resizable().frame(width: 18, height: 18)
                            .frame(minWidth: 24, minHeight: 22)
                    }
                    .buttonStyle(PressStyle()).help(custom.name).accessibilityLabel(custom.name)
                } else {
                    IslandButton(symbol: custom.shownSymbol, label: custom.name, color: color(widget)) { custom.run() }
                }
            }
        default:
            IslandButton(symbol: widget.symbol, label: widget.name, color: color(widget)) {
                if let page = widget.islandPage { model.show(page) } else { live.perform(widget) }
            }
        }
    }
}

struct IslandButton: View {
    let symbol: String
    let label: String
    var size: CGFloat = 13
    let color: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: size, weight: .medium))
                .id(symbol).transition(.scale(scale: 0.5).combined(with: .opacity))
                .animation(.spring(response: 0.3, dampingFraction: 0.6), value: symbol)
                .foregroundStyle(color)
                .frame(minWidth: 24, minHeight: 22).contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .help(label)
        .accessibilityLabel(label)
    }
}

/// Exists only while the island is open, so it costs nothing when closed.
private struct StatsLabel: View {
    @ObservedObject private var stats = SystemStats.shared
    @ObservedObject private var prefs = Prefs.shared
    let color: Color?
    var body: some View {
        // The text keeps its length, so what is beside it stays where it is.
        Label { Text(stats.buttonText) } icon: { if let color { Image(systemName: "cpu").foregroundStyle(color) } else { Image(systemName: "cpu") } }
            .monospacedDigit().contentTransition(.numericText())
            .animation(.easeOut(duration: 0.3), value: stats.cpu)
            .lineLimit(1).fixedSize()
    }
}

// MARK: - Pages

/// A page with its contents above a line with the way back.
struct IslandPageView<Contents: View, Extra: View>: View {
    @ObservedObject var model: IslandModel
    let title: String
    let ink: Color
    @ViewBuilder let contents: () -> Contents
    @ViewBuilder let extra: () -> Extra

    var body: some View {
        VStack(spacing: 8) {
            contents().frame(maxWidth: .infinity, maxHeight: .infinity)
            HStack(spacing: 14) {
                IslandButton(symbol: "chevron.left", label: "Back", color: ink) { model.show(.home) }
                Text(title).font(.system(size: 11, weight: .medium)).foregroundStyle(ink.opacity(0.6))
                Spacer()
                extra().font(.system(size: 12)).foregroundStyle(ink.opacity(0.7)).buttonStyle(PressStyle())
            }
            .frame(height: 22)
        }
        .padding(.horizontal, IslandView.shelfMargin).padding(.top, 14).padding(.bottom, 12)
        .frame(width: IslandModel.content.width, height: IslandModel.content.height)
    }
}

/// What was copied lately, two in a row. Click one to copy it again.
struct ClipGrid: View {
    @ObservedObject private var live = Live.shared
    @State private var copied: String?
    let ink: Color

    var body: some View {
        if live.clips.isEmpty {
            Label("Copy some text and it appears here", systemImage: "doc.on.clipboard")
                .font(.system(size: 13)).foregroundStyle(ink.opacity(0.6)).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView(.vertical, showsIndicators: false) {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
                    ForEach(live.clips, id: \.self, content: card)
                }
            }
        }
    }

    private func card(_ text: String) -> some View {
        Button {
            live.copyClip(text)
            withAnimation(.easeOut(duration: 0.12)) { copied = text }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { if copied == text { withAnimation { copied = nil } } }
        } label: {
            HStack(spacing: 6) {
                Text(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200).replacingOccurrences(of: "\n", with: " "))
                    .font(.system(size: 11)).lineLimit(1)
                Spacer(minLength: 0)
                if copied == text { Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(Color.themeAccent) }
            }
            .foregroundStyle(ink).padding(.horizontal, 9).frame(height: 26)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(ink.opacity(copied == text ? 0.18 : 0.09)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(String(text.prefix(500)))
        .accessibilityLabel("Copy \(String(text.prefix(60)))")
        .contextMenu {
            Button("Copy") { live.copyClip(text) }
            Button("Forget this one") { live.forgetClip(text) }
        }
    }
}

struct AppGrid: View {
    @ObservedObject private var prefs = Prefs.shared
    let ink: Color
    @State private var apps: [DockApp] = []
    @State private var badges: [String: String] = [:]

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 10), spacing: 4) {
                ForEach(apps, id: \.url) { app in
                    Button { DockReader.open(app) } label: {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: app.url.path)).resizable().frame(width: 34, height: 34)
                            .frame(height: 44, alignment: .top)
                            .overlay(alignment: .bottom) {
                                if app.isRunning { Circle().fill(app.isFront ? Color.themeAccent : ink.opacity(0.6)).frame(width: 4, height: 4) }
                            }
                            .overlay(alignment: .topTrailing) {
                                if prefs.dockBadges, let badge = badges[app.name] {
                                    Text(badge).font(.system(size: 9, weight: .semibold)).foregroundStyle(.white)
                                        .padding(.horizontal, 4).frame(minWidth: 14, minHeight: 14).background(Capsule().fill(.red))
                                }
                            }
                    }
                    .buttonStyle(PressStyle()).help(app.name).accessibilityLabel(app.name)
                    .contextMenu {
                        if case .choices(let choices) = DockReader.choices(for: app) {
                            ForEach(Array(choices.enumerated()), id: \.offset) { _, choice in Button(choice.title) { choice.pick() } }
                        }
                    }
                }
            }
        }
        .onAppear {
            apps = DockReader.apps(finder: prefs.dockFinder, onlyRunning: prefs.dockOnlyRunning)
            badges = DockReader.badges()
        }
    }
}

struct ControlsPage: View {
    let ink: Color
    @ObservedObject private var live = Live.shared
    @State private var brightness = Double(Brightness.level)
    @State private var volume = Double(Volume.level)
    @State private var isMuted = Volume.isMuted
    @State private var outputs = SoundOutput.all
    @State private var current = SoundOutput.current

    var body: some View {
        VStack(spacing: 10) {
            row("sun.max", "Brightness", $brightness) { LevelButton.set(.brightness, Float($0)) } tap: {}
            row(isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill", "Volume", $volume) {
                LevelButton.set(.volume, Float($0))
                isMuted = Volume.isMuted
            } tap: { Volume.isMuted.toggle(); isMuted = Volume.isMuted }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(outputs) { output in
                        let isOn = output == current
                        Button { live.useOutput(output); refresh() } label: {
                            Label(output.name, systemImage: output.symbol).font(.system(size: 11, weight: .medium)).lineLimit(1)
                                .foregroundStyle(isOn ? .white : ink).padding(.horizontal, 10).frame(height: 24)
                                .background(Capsule().fill(isOn ? Color.themeAccent : ink.opacity(0.1)))
                        }
                        .buttonStyle(PressStyle()).accessibilityAddTraits(isOn ? .isSelected : [])
                    }
                }
            }
        }
        .onChange(of: live.outputSymbol) { _ in refresh() }
    }

    private func refresh() {
        outputs = SoundOutput.all
        current = SoundOutput.current
        volume = Double(Volume.level)
        isMuted = Volume.isMuted
    }

    private func row(_ symbol: String, _ name: String, _ value: Binding<Double>, set: @escaping (Double) -> Void,
                     tap: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            IslandButton(symbol: symbol, label: name, color: ink, action: tap)
            Slider(value: Binding(get: { value.wrappedValue }, set: { value.wrappedValue = $0; set($0) }), in: 0...1)
                .tint(.themeAccent).controlSize(.small).labelsHidden().accessibilityLabel(name)
            Text("\(Int((value.wrappedValue * 100).rounded()))%").font(.system(size: 11)).monospacedDigit()
                .foregroundStyle(ink.opacity(0.7)).frame(width: 36, alignment: .trailing)
        }
    }
}

struct StatsPage: View {
    @ObservedObject private var stats = SystemStats.shared
    let ink: Color

    var body: some View {
        let percent = { (value: Double) in "\(Int((value * 100).rounded()))%" }
        let memory = stats.memory
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) {
            tile("CPU", percent(stats.cpu), Color(nsColor: SystemPage.color(for: stats.cpu)))
            tile("Memory", String(format: "%.1f / %.0f GB", memory.usedGB, SystemStats.totalGB))
            tile("Swap", String(format: "%.1f GB", memory.swapGB))
            tile("Pressure", memory.pressure == 4 ? "Critical" : memory.pressure == 2 ? "High" : "Normal", Color(nsColor: memory.color))
            tile("Apps", percent(stats.user))
            tile("macOS", percent(stats.system))
            tile("Temperature", stats.temperature.map { "\(Int($0.rounded()))°C" } ?? "–")
            tile("Fan", stats.fan.map { "\($0) rpm" } ?? "–")
        }
    }

    private func tile(_ name: String, _ value: String, _ color: Color? = nil) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(name).font(.system(size: 10, weight: .medium)).foregroundStyle(ink.opacity(0.55))
            Text(value).font(.system(size: 14, weight: .semibold)).monospacedDigit().foregroundStyle(color ?? ink).lineLimit(1).minimumScaleFactor(0.7)
        }
        .padding(.horizontal, 9).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(ink.opacity(0.07)))
        .accessibilityElement(children: .combine)
    }
}

/// Whatever has no place on the row, with its name.
struct MorePage: View {
    @ObservedObject var model: IslandModel
    @ObservedObject private var prefs = Prefs.shared
    let ink: Color

    var body: some View {
        let rest = Widget.forIsland.filter { !prefs.islandTools.contains($0) && !$0.isReading && ($0 != .shelf || prefs.shelf) && ($0 != .agents || prefs.agents) }
        ScrollView(.vertical, showsIndicators: false) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) {
                ForEach(rest) { widget in
                    tile(widget.symbol, widget.shortName, prefs.islandColors ? Color(nsColor: widget.color) : ink) {
                        if let page = widget.islandPage { model.show(page) } else { Live.shared.perform(widget) }
                    }
                    .choices(for: widget)
                }
                tile("bell", "Messages", ink) { model.show(.messages) }
            }
        }
    }

    private func tile(_ symbol: String, _ name: String, _ color: Color, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            VStack(spacing: 4) {
                Image(systemName: symbol).font(.system(size: 16, weight: .medium)).foregroundStyle(color).frame(height: 20)
                Text(name).font(.system(size: 10, weight: .medium)).foregroundStyle(ink.opacity(0.75)).lineLimit(1)
            }
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(ink.opacity(0.07))).contentShape(Rectangle())
        }
        .buttonStyle(PressStyle()).accessibilityLabel(name)
    }
}

struct VisualizerBox: View {
    var body: some View {
        LinesPicture(isExpanded: true).padding(.vertical, 4)
            .background(.black).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .choices(for: .visualizer)
            .accessibilityLabel("Visualizer")
    }
}

/// Picks a visualization, in two groups.
struct StyleMenu: View {
    @ObservedObject private var prefs = Prefs.shared
    var body: some View {
        Picker("Style", selection: $prefs.linesStyle) {
            Section("Live lines") { ForEach(LineStyle.modern) { Text($0.name).tag($0) } }
            Section("Player classics") { ForEach(LineStyle.classics) { Text($0.name).tag($0) } }
        }
        .labelsHidden().controlSize(.small).fixedSize()
    }
}

// MARK: - Arranging the row, in the settings

struct IslandToolsEditor: View {
    @ObservedObject private var prefs = Prefs.shared
    private static let spring = Animation.spring(response: 0.3, dampingFraction: 0.82)
    private var hidden: [Widget] { Widget.forIsland.filter { !prefs.islandTools.contains($0) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Named("On the island", "Drag to change the order, click to take one off. Readings such as the battery always go on the left, buttons on the right. If there are many, the row scrolls sideways. Whatever you take off is still behind the … button.\n\nRight-click a button on the island for the choices you get by holding it on the Touch Bar.")
                Spacer()
                Button("Reset") { set(Widget.islandDefault) }.controlSize(.small).disabled(prefs.islandTools == Widget.islandDefault)
            }
            grid(prefs.islandTools, isOn: true)
            if !hidden.isEmpty {
                Text("Click to add").font(.caption).foregroundStyle(.secondary).padding(.top, 4)
                grid(hidden, isOn: false)
            }
        }
        .padding(.vertical, 4)
    }

    private func grid(_ widgets: [Widget], isOn: Bool) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), spacing: 6)], alignment: .leading, spacing: 6) {
            ForEach(widgets) { widget in
                let chip = chip(widget, isOn: isOn)
                if isOn {
                    chip.draggable(widget.rawValue)
                        .dropDestination(for: String.self) { items, _ in place(items.first, before: widget) }
                        .contextMenu {
                            Button("Move left") { nudge(widget, -1) }
                            Button("Move right") { nudge(widget, 1) }
                            Button("Take off") { toggle(widget) }
                        }
                } else { chip }
            }
        }
        .animation(Self.spring, value: prefs.islandTools)
    }

    private func chip(_ widget: Widget, isOn: Bool) -> some View {
        Button { toggle(widget) } label: {
            HStack(spacing: 6) {
                Image(systemName: widget.symbol).frame(width: 18)
                Text(widget.shortName).lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: isOn ? "minus" : "plus").font(.system(size: 9, weight: .bold)).opacity(0.6)
            }
            .font(.system(size: 12)).padding(.horizontal, 9).frame(height: 28)
            .foregroundStyle(isOn ? Color.white : .primary)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(isOn ? Color.accentColor : .primary.opacity(0.07)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(widget.help)
        .accessibilityLabel(widget.name)
        .accessibilityValue(isOn ? "On the island" : "Not on the island")
        .accessibilityAction(named: "Move left") { nudge(widget, -1) }
        .accessibilityAction(named: "Move right") { nudge(widget, 1) }
    }

    private func set(_ tools: [Widget]) { withAnimation(Self.spring) { prefs.islandTools = tools } }
    private func toggle(_ widget: Widget) {
        set(prefs.islandTools.contains(widget) ? prefs.islandTools.filter { $0 != widget } : prefs.islandTools + [widget])
    }
    private func place(_ id: String?, before target: Widget) -> Bool {
        guard let id, let widget = Widget(rawValue: id), widget != target, let from = prefs.islandTools.firstIndex(of: widget),
              let to = prefs.islandTools.firstIndex(of: target) else { return false }
        var tools = prefs.islandTools
        tools.remove(at: from)
        tools.insert(widget, at: min(tools.count, to))
        set(tools)
        return true
    }
    private func nudge(_ widget: Widget, _ step: Int) {
        guard let at = prefs.islandTools.firstIndex(of: widget), prefs.islandTools.indices.contains(at + step) else { return }
        var tools = prefs.islandTools
        tools.swapAt(at, at + step)
        set(tools)
    }
}
