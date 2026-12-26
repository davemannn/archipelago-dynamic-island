// Live previews in the Settings window.
import AppKit
import SwiftUI

// MARK: - Touch Bar

/// Draws the Touch Bar to scale from the same widths and order the real one uses.
struct TouchBarPreview: View {
    enum Page: Equatable { case main, more, dock, only([Widget]) }
    @ObservedObject private var prefs = Prefs.shared
    let page: Page

    /// Just a few buttons get a shorter, larger bar.
    private var barWidth: CGFloat { if case .only = page { return 620 } else { return 1085 } }
    private var hasStrip: Bool { if case .only = page { return false } else { return !prefs.fullWidth } }

    /// What fits, and what macOS would leave off.
    static func split(_ slots: [WidgetSlot], available: CGFloat) -> (shown: [Widget], hidden: [Widget]) {
        var used: CGFloat = 48 + (slots.contains { $0.place == .more } ? 52 : 0)
        var shown: [Widget] = [], hidden: [Widget] = []
        for widget in slots.filter({ $0.place == .main }).map(\.widget) {
            used += widget.width + 8
            if used <= available && hidden.isEmpty { shown.append(widget) } else { hidden.append(widget) }
        }
        return (shown, hidden)
    }

    var body: some View {
        GeometryReader { area in
            let scale = area.size.width / (barWidth + 20)
            HStack(spacing: 8) {
                switch page {
                case .main:
                    BarKey(width: 48) { Text("esc") }
                    row(Self.split(prefs.slots, available: prefs.available).shown)
                    if !prefs.widgets(in: .more).isEmpty { BarKey(width: 44) { Image(systemName: "ellipsis") } }
                    if prefs.lines { LinesPicture().frame(minWidth: 0, maxWidth: .infinity).clipped() } else { Spacer(minLength: 0) }
                case .more:
                    BarKey(width: 44) { Image(systemName: "chevron.left") }
                    Color.clear.overlay(alignment: .leading) { HStack(spacing: 8) { row(prefs.widgets(in: .more)) }.fixedSize() }
                        .clipped()
                case .dock:
                    BarKey(width: 44) { Image(systemName: "chevron.left") }
                    Color.clear.overlay(alignment: .leading) { DockPicture(limit: 30).fixedSize() }.clipped()
                case .only(let widgets):
                    Spacer(minLength: 0)
                    ForEach(widgets) { WidgetPicture(widget: $0, isSample: true) }
                    Spacer(minLength: 0)
                }
                if hasStrip { controlStrip.transition(.move(edge: .trailing).combined(with: .opacity)) }
            }
            .frame(width: barWidth, height: 30)
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.black))
            .scaleEffect(scale, anchor: .topLeading)
            .animation(.spring(response: 0.38, dampingFraction: 0.78), value: prefs.slots)
            .animation(.spring(response: 0.38, dampingFraction: 0.85), value: prefs.fullWidth)
            .animation(.spring(response: 0.3, dampingFraction: 0.85), value: prefs.mediaWidth)
        }
        .aspectRatio((barWidth + 20) / 44, contentMode: .fit)
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Preview of the Touch Bar")
    }

    private func row(_ widgets: [Widget]) -> some View {
        ForEach(widgets) { WidgetPicture(widget: $0).transition(.scale(scale: 0.6).combined(with: .opacity)) }
    }

    private var controlStrip: some View {
        HStack(spacing: 0) {
            Image(systemName: "chevron.compact.left").frame(width: 18)
            ForEach(["sun.max.fill", "speaker.wave.2.fill", "speaker.slash.fill", "circle.hexagongrid.fill"], id: \.self) {
                Image(systemName: $0).frame(maxWidth: .infinity)
            }
        }
        .font(.system(size: 14)).foregroundStyle(.white.opacity(0.75))
        .frame(width: 296, height: 30)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color(white: 0.17)))
    }
}

/// One Touch Bar button, drawn at its real size.
struct BarKey<Content: View>: View {
    @ObservedObject private var themes = Themes.shared
    let width: CGFloat
    var color: Color?
    @ViewBuilder let content: () -> Content

    var body: some View {
        content().font(.system(size: 15)).foregroundStyle(.white).lineLimit(1)
            .padding(.horizontal, 6)
            .frame(width: width, height: 30)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(color ?? .barGrey))
    }
}

extension Color {
    @MainActor static var barGrey: Color {
        Color(nsColor: Themes.shared.current.button ?? NSColor(white: 0.21, alpha: 1))
    }
}

/// The Dock as it looks on the Touch Bar.
struct DockPicture: View {
    @ObservedObject private var prefs = Prefs.shared
    let limit: Int
    @State private var badges: [String: String] = [:]

    var body: some View {
        HStack(spacing: 2) {
            ForEach(DockReader.apps(finder: prefs.dockFinder, onlyRunning: prefs.dockOnlyRunning).prefix(limit), id: \.url) { app in
                Image(nsImage: DockReader.icon(for: app.url)).resizable().frame(width: 26, height: 26)
                    .frame(width: 36, height: 30)
                    .overlay(alignment: .bottom) {
                        if app.isRunning {
                            Capsule().fill(app.isFront ? Color.accentColor : .white).frame(width: app.isFront ? 10 : 2.5, height: 2.5)
                        }
                    }
                    .overlay(alignment: .topTrailing) {
                        if prefs.dockBadges, let badge = badges[app.name] {
                            Text(badge).font(.system(size: 9, weight: .semibold)).foregroundStyle(.white)
                                .padding(.horizontal, 3).frame(minWidth: 12, minHeight: 12)
                                .background(Capsule().fill(.red))
                                .transition(.scale)
                        }
                    }
                    .transition(.scale(scale: 0.5).combined(with: .opacity))
            }
            if prefs.dockTrash {
                Image(nsImage: NSImage(named: NSImage.trashFullName) ?? NSImage()).resizable()
                    .frame(width: 24, height: 24).frame(width: 36, height: 30)
                    .transition(.scale(scale: 0.5).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.8),
                   value: [prefs.dockFinder, prefs.dockTrash, prefs.dockOnlyRunning, prefs.dockBadges])
        .onAppear { badges = DockReader.badges() }
    }
}

/// A widget as it looks on the Touch Bar, with the current values in it.
struct WidgetPicture: View {
    @ObservedObject private var prefs = Prefs.shared
    @ObservedObject private var themes = Themes.shared
    @ObservedObject private var music = NowPlaying.shared
    @ObservedObject private var stats = SystemStats.shared
    let widget: Widget
    /// Shows a made-up song when nothing is playing, so the settings have something to change.
    var isSample = false

    private var usesSample: Bool { isSample && music.player == nil }
    private var artColor: NSColor? { usesSample ? .systemPurple : music.tint }
    private var showsBars: Bool { prefs.showBars && (music.isPlaying || usesSample) }

    var body: some View { item(widget) }

    private func key<V: View>(_ width: CGFloat, _ color: Color? = nil, @ViewBuilder _ content: @escaping () -> V) -> some View {
        BarKey(width: width, color: color ?? face, content: content)
    }

    private var face: Color { Color(nsColor: BarButton.face(widget) ?? NSColor(white: 0.21, alpha: 1)) }

    private func icon(_ symbol: String) -> some View {
        Image(systemName: symbol).foregroundStyle(prefs.colors == .icons ? Color(nsColor: widget.color) : .white)
    }

    private func labelled(_ symbol: String, _ text: String) -> some View {
        HStack(spacing: 7) { icon(symbol); Text(text).monospacedDigit() }
    }

    @ViewBuilder private func item(_ widget: Widget) -> some View {
        switch widget {
        case .media:
            HStack(spacing: 5) {
                HStack(spacing: 7) {
                    if prefs.showArt, let art = music.art {
                        Image(nsImage: art).resizable().frame(width: 24, height: 24)
                            .clipShape(RoundedRectangle(cornerRadius: 5))
                    } else if prefs.showArt && usesSample {
                        RoundedRectangle(cornerRadius: 5).frame(width: 24, height: 24)
                            .foregroundStyle(LinearGradient(colors: [.orange, .pink, .purple], startPoint: .topLeading, endPoint: .bottomTrailing))
                    } else {
                        icon("music.note")
                    }
                    Text(usesSample ? "Sample song · Artist" : music.player == nil ? "Nothing playing" : music.line).truncationMode(.tail)
                    Spacer(minLength: 0)
                }
                .font(.system(size: 15)).foregroundStyle(.white).lineLimit(1)
                .padding(.horizontal, 7).frame(height: 30)
                .background(RoundedRectangle(cornerRadius: 6).fill(tint))
                if showsBars {
                    Bars(isMoving: true, color: prefs.tintFromArt ? artColor ?? .white : .white)
                        .frame(width: 16, height: 16)
                }
            }
            .frame(width: widget.width)
        case .timer: key(widget.width) { labelled("timer", "\(prefs.focusMinutes)m") }
        case .memory: key(widget.width, Color(nsColor: stats.color.blended(withFraction: 0.45, of: .black) ?? .systemGreen)) { labelled("cpu", stats.buttonText) }
        case .shelf: key(widget.width) { labelled("tray", "\(Shelf.shared.items.count)") }
        case .battery: key(widget.width) { labelled("battery.75", "\(Live.shared.battery?.percent ?? 100)%") }
        case .awake: key(widget.width) { labelled("cup.and.saucer", "Keep awake") }
        case .calendar: key(widget.width) { labelled("calendar", Live.shared.nextEvent ?? "Next event") }
        case .weather: key(widget.width) { labelled("cloud.sun.fill", Weather.shared.temperature.map { "\($0)°" } ?? "–°") }
        case .controls:
            HStack(spacing: 8) {
                key(44) { icon("sun.max") }
                key(44) { icon("speaker.wave.2.fill") }
            }
        case .status:
            HStack(spacing: 8) {
                if prefs.statusDate || prefs.statusClock {
                    Text(Date(), format: prefs.statusClock
                         ? (prefs.statusDate ? .dateTime.weekday().day().month().hour().minute() : .dateTime.hour().minute())
                         : .dateTime.weekday().day().month())
                }
                if prefs.statusWifi { Image(systemName: "wifi") }
                if prefs.statusBattery { Image(systemName: "battery.75") }
            }
            .font(.system(size: 14)).foregroundStyle(.white).fixedSize()
        case .dock:
            DockPicture(limit: 8)
            .frame(width: widget.width, alignment: .leading).clipped()
        case .custom: if let button = widget.custom { CustomPicture(button: button) }
        case .output: key(widget.width) { icon(SoundOutput.current?.symbol ?? widget.symbol) }
        case .todo: key(widget.width) { labelled("checklist", "\(Todos.shared.open.count)") }
        case .agents: key(widget.width) { labelled("terminal", Agents.shared.summary) }
        default: key(widget.width) { icon(widget.symbol) }
        }
    }

    private var tint: Color {
        guard prefs.tintFromArt, let color = artColor?.blended(withFraction: 0.55, of: .black) else { return face }
        return Color(nsColor: color)
    }
}

// MARK: - Screen island

/// The real island view, on a small stand-in for the top of the screen.
struct ScreenIslandPreview: View {
    @StateObject private var model = IslandModel(isPreview: true)
    @ObservedObject private var prefs = Prefs.shared
    @ObservedObject private var music = NowPlaying.shared
    @ObservedObject private var live = Live.shared
    @Environment(\.colorScheme) private var scheme
    @State private var hasNotch = ScreenIsland.notch(of: NSScreen.screens.first) != nil

    private var menuBar: CGFloat { hasNotch ? 32 : 24 }

    var body: some View {
        VStack(spacing: 8) {
            ZStack(alignment: .top) {
                LinearGradient(colors: scheme == .dark
                               ? [Color(red: 0.10, green: 0.13, blue: 0.30), Color(red: 0.35, green: 0.16, blue: 0.38)]
                               : [Color(red: 0.45, green: 0.68, blue: 0.95), Color(red: 0.93, green: 0.72, blue: 0.75)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                HStack(spacing: 14) {
                    Image(systemName: "apple.logo")
                    Text("Finder").bold()
                    Text("File")
                    Text("Edit")
                    Spacer()
                    Image(systemName: "wifi")
                    Text(Date(), format: .dateTime.hour().minute())
                }
                .font(.system(size: 12)).padding(.horizontal, 14).frame(height: menuBar)
                .background(.ultraThinMaterial)
                if prefs.screenIsland {
                    IslandView(model: model, tap: { setOpen(true) })
                        .frame(width: 520, height: 200, alignment: .top)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
                if hasNotch {
                    UnevenNotch().fill(.black).frame(width: 185, height: 32).allowsHitTesting(false)
                }
            }
            .frame(height: 206)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .onHover { if prefs.screenHover { setOpen($0) } }
            .animation(.spring(response: 0.4, dampingFraction: 0.8), value: prefs.screenIsland)
            HStack {
                Text(prefs.screenHover ? "Move the pointer over the preview to open the island." : "Click the island to open it.")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Picker("Preview", selection: $hasNotch) {
                    Text("Without notch").tag(false)
                    Text("With notch").tag(true)
                }
                .pickerStyle(.segmented).labelsHidden().controlSize(.small).fixedSize()
            }
        }
        .onAppear { show(notch: hasNotch) }
        .onChange(of: hasNotch) { show(notch: $0) }
        .onChange(of: music.player) { _ in resize() }
        .onChange(of: live.focusEnd) { _ in resize() }
        .onChange(of: live.notice) { _ in resize() }
        .onChange(of: prefs.screenIdle) { _ in resize() }
        .onChange(of: prefs.closedLeft) { _ in resize() }
        .onChange(of: prefs.closedRight) { _ in resize() }
    }

    private func show(notch: Bool) {
        model.notch = notch ? CGSize(width: 185, height: 32) : nil
        if !model.isOpen { model.size = model.restingSize } else { setOpen(true) }
    }

    private func setOpen(_ open: Bool) {
        model.animate(open: open, size: open ? model.openSize : model.restingSize)
    }

    private func resize() { if !model.isOpen { setOpen(false) } }
}

/// The camera housing: square at the top, round at the bottom.
private struct UnevenNotch: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path(roundedRect: rect, cornerRadius: 9)
        path.addRect(CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height / 2))
        return path
    }
}

// MARK: - Time buttons

/// Common times one tap away, with minus and plus for anything else.
struct TimeButtons: View {
    @Binding var minutes: Double
    let presets: [Double]
    var range: ClosedRange<Double> = 1...180
    var step: Double = 5
    var never = false
    @Namespace private var space

    static func name(_ minutes: Double) -> String {
        if minutes == 0 { return "Never" }
        if minutes < 1 { return "\(Int(minutes * 60)) sec" }
        if minutes >= 60, minutes.truncatingRemainder(dividingBy: 60) == 0 { return "\(Int(minutes / 60)) hr" }
        return "\(Int(minutes)) min"
    }

    var body: some View {
        HStack(spacing: 6) {
            ForEach((never ? [0] : []) + presets, id: \.self) { value in
                let isOn = value == minutes
                Button { set(value) } label: {
                    Text(Self.name(value)).font(.system(size: 12, weight: .medium)).monospacedDigit()
                        .foregroundStyle(isOn ? Color.white : .primary)
                        .padding(.horizontal, 11).frame(height: 28)
                        .background {
                            Capsule().fill(.primary.opacity(0.08))
                            if isOn { Capsule().fill(Color.accentColor).matchedGeometryEffect(id: "on", in: space) }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(PressStyle())
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
            Spacer(minLength: 4)
            HStack(spacing: 0) {
                nudge("minus", "Less", -step)
                Text(minutes == 0 ? "–" : Self.name(minutes)).font(.system(size: 12, weight: .semibold)).monospacedDigit()
                    .contentTransition(.numericText()).frame(width: 58)
                nudge("plus", "More", step)
            }
            .background(Capsule().fill(.primary.opacity(0.08)))
        }
    }

    private func nudge(_ symbol: String, _ label: String, _ amount: Double) -> some View {
        Button { set(min(range.upperBound, max(range.lowerBound, ((minutes + amount) / step).rounded() * step))) } label: {
            Image(systemName: symbol).font(.system(size: 11, weight: .bold)).frame(width: 30, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(label)
    }

    private func set(_ value: Double) {
        withAnimation(.spring(response: 0.32, dampingFraction: 0.75)) { minutes = value }
    }
}

// MARK: - Theme cards

struct ThemeCard: View {
    let theme: Theme
    let isOn: Bool
    let pick: () -> Void

    var body: some View {
        Button(action: pick) {
            VStack(spacing: 8) {
                ZStack(alignment: .top) {
                    RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.primary.opacity(0.07))
                    VStack(spacing: 9) {
                        HStack(spacing: 6) {
                            RoundedRectangle(cornerRadius: 4).fill(Color(nsColor: theme.accent)).frame(width: 18, height: 18)
                            VStack(alignment: .leading, spacing: 3) {
                                Capsule().fill(Color(nsColor: theme.ink)).frame(width: 44, height: 4)
                                Capsule().fill(Color(nsColor: theme.ink).opacity(0.5)).frame(width: 28, height: 3)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "play.fill").font(.system(size: 9)).foregroundStyle(Color(nsColor: theme.ink))
                        }
                        .padding(.horizontal, 18).frame(width: 136, height: 40)
                        .background(LinearGradient(colors: [Color(nsColor: theme.top), Color(nsColor: theme.bottom)],
                                                   startPoint: .top, endPoint: .bottom))
                        .clipShape(IslandShape(top: 6, bottom: 13))
                        HStack(spacing: 3) {
                            ForEach(0..<4) { index in
                                RoundedRectangle(cornerRadius: 2.5)
                                    .fill(Color(nsColor: index == 1 ? theme.activeButton : theme.button ?? NSColor(white: 0.24, alpha: 1)))
                                    .frame(width: index == 0 ? 46 : 24, height: 11)
                            }
                        }
                        .padding(4).background(RoundedRectangle(cornerRadius: 5).fill(.black))
                    }
                }
                .frame(height: 78)
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(isOn ? Color.accentColor : .clear, lineWidth: 2.5))
                Text(theme.name).font(.system(size: 12, weight: isOn ? .semibold : .regular))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel("\(theme.name) theme")
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
