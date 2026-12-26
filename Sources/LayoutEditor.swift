// Arrange the Touch Bar by dragging: every button is drawn as it really looks, on the page it's on.
import SwiftUI

struct LayoutEditor: View {
    @ObservedObject private var prefs = Prefs.shared
    @ObservedObject private var themes = Themes.shared
    @State private var draft: [WidgetSlot]?          // the order while something is being dragged
    @State private var dragged: Widget?
    @State private var finger = CGPoint.zero
    @State private var grab = CGSize.zero            // from the pointer to the middle of the button
    @State private var hovered: Widget?
    @State private var selected: Widget?
    @State private var history: [Saved] = []
    @State private var editing: CustomButton?        // the sheet for making or changing one

    /// What undo brings back.
    private struct Saved { let slots: [WidgetSlot]; let buttons: [CustomButton] }
    let openTab: (SettingsTab) -> Void

    private static let width: CGFloat = 720
    private static let spring = Animation.spring(response: 0.3, dampingFraction: 0.82)
    private static let space = "layout editor"

    private var slots: [WidgetSlot] { draft ?? prefs.slots }

    var body: some View {
        let plan = Plan(slots, available: prefs.available)
        VStack(alignment: .leading, spacing: 10) {
            toolbar
            ZStack(alignment: .topLeading) {
                ForEach(Place.allCases, id: \.self) { zone($0, plan) }
                fixedKeys(plan)
                ForEach(slots.sorted { $0.id < $1.id }) { tile($0.widget, plan) }
            }
            .frame(width: Self.width, height: plan.height, alignment: .topLeading)
            .coordinateSpace(name: Self.space)
            .animation(Self.spring, value: plan.height)
        }
        .sheet(item: $editing) { button in
            ButtonForm(button: button, isNew: !prefs.buttons.contains { $0.id == button.id }, save: save)
        }
    }

    // MARK: Toolbar

    private var toolbar: some View {
        HStack(spacing: 8) {
            Text("Layouts").foregroundStyle(.secondary)
            ForEach(Prefs.layouts, id: \.name) { layout in
                let isOn = prefs.widgets(in: .main) == layout.main
                Button { change { $0 = prefs.slots(main: layout.main) } } label: {
                    Label(layout.name, systemImage: layout.symbol).font(.system(size: 12, weight: .medium))
                        .foregroundStyle(isOn ? Color.white : .primary)
                        .padding(.horizontal, 11).frame(height: 28)
                        .background(Capsule().fill(isOn ? Color.accentColor : .primary.opacity(0.08)))
                        .contentShape(Capsule())
                }
                .buttonStyle(PressStyle())
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
            Spacer()
            HelpButton(title: "Arranging the Touch Bar", text: "Drag buttons to where you want them, also between pages. Click one for its options. The buttons at the top are ready-made layouts to start from. Undo takes back the last change.")
            Button { editing = CustomButton() } label: { Label("New button…", systemImage: "plus") }
            Button(action: undo) {
                Label("Undo", systemImage: "arrow.uturn.backward")
            }
            .disabled(history.isEmpty)
            .keyboardShortcut("z")
        }
    }

    // MARK: Pages

    private func zone(_ place: Place, _ plan: Plan) -> some View {
        let box = plan.zones[place] ?? .zero
        let isTarget = dragged != nil && slots.first { $0.widget == dragged }?.place == place
        let hidden = place == .main ? plan.noRoom : []
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(place == .main ? "Main page" : place == .more ? "More page" : "Hidden")
                    .font(.system(size: 12, weight: .semibold))
                Text(place == .main ? "What you see first" : place == .more ? "Behind the … button. Swipe to scroll" : "Not on the Touch Bar. Drag up to add")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                Spacer()
                if !hidden.isEmpty {
                    Label("No room for " + hidden.map(\.shortName).joined(separator: ", "), systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 11)).foregroundStyle(.orange).lineLimit(1)
                } else if let hovered, dragged == nil, slots.first(where: { $0.widget == hovered })?.place == place {
                    Text(hovered.name + ". Click for options").font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .frame(height: Plan.title - 6)
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(place == .off ? Color.primary.opacity(0.06) : .black)
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(isTarget ? Color.accentColor : .primary.opacity(place == .off ? 0 : 0.12),
                                  lineWidth: isTarget ? 2 : 1))
                .overlay {
                    if !slots.contains(where: { $0.place == place }) {
                        Text(place == .off ? "Everything is on the Touch Bar. Drag a button here to take it off."
                             : "Drag buttons here").font(.system(size: 12))
                            .foregroundStyle(place == .off ? Color.secondary : .white.opacity(0.6))
                    }
                }
                .frame(height: box.height)
        }
        .frame(width: Self.width, height: box.height + Plan.title, alignment: .top)
        .offset(y: box.minY - Plan.title)
        .animation(Self.spring, value: box)
        .animation(.easeOut(duration: 0.15), value: isTarget)
    }

    /// Buttons that can't be moved.
    @ViewBuilder private func fixedKeys(_ plan: Plan) -> some View {
        fixed(48, plan.esc, plan.scale) { Text("esc") }.help("esc always stays first")
        if let more = plan.moreKey {
            fixed(44, more, plan.scale) { Image(systemName: "ellipsis") }.help("Opens the More page")
            fixed(44, plan.back, 1) { Image(systemName: "chevron.left") }.help("Goes back to the main page")
        }
    }

    private func fixed<V: View>(_ width: CGFloat, _ frame: CGRect, _ scale: CGFloat,
                                @ViewBuilder _ content: @escaping () -> V) -> some View {
        BarKey(width: width, content: content).opacity(0.55)
            .scaleEffect(scale).frame(width: frame.width, height: frame.height)
            .position(x: frame.midX, y: frame.midY)
            .animation(Self.spring, value: frame)
            .environment(\.colorScheme, .dark)
    }

    // MARK: Buttons

    private func tile(_ widget: Widget, _ plan: Plan) -> some View {
        let frame = plan.frames[widget] ?? .zero
        let place = slots.first { $0.widget == widget }?.place ?? .off
        let isDragged = dragged == widget
        let center = isDragged ? CGPoint(x: finger.x + grab.width, y: finger.y + grab.height)
            : CGPoint(x: frame.midX, y: frame.midY)
        let scale = place == .main ? plan.scale : place == .more ? 1 : min(1, (Plan.cell.width - 16) / widget.width)
        return VStack(spacing: 5) {
            WidgetPicture(widget: widget)
                .frame(width: widget.width, height: 30)
                .background(RoundedRectangle(cornerRadius: 6).fill(place == .off ? .black : .clear))
                .overlay {
                    if plan.noRoom.contains(widget) {
                        RoundedRectangle(cornerRadius: 6).strokeBorder(.orange, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                    }
                }
                .opacity(plan.noRoom.contains(widget) ? 0.6 : 1)
                .scaleEffect(scale)
                .frame(width: widget.width * scale, height: 30 * scale)
                .environment(\.colorScheme, .dark)
            if place == .off && !isDragged {
                Text(widget.shortName).font(.system(size: 11)).lineLimit(1).foregroundStyle(.secondary)
            }
        }
        .frame(width: frame.width, height: frame.height)
        .contentShape(Rectangle())
        .overlay(alignment: .topTrailing) { if hovered == widget && dragged == nil { quickButton(widget, place, inset: (frame.width - widget.width * scale) / 2) } }
        .scaleEffect(isDragged ? 1.08 : 1)
        .shadow(color: .black.opacity(isDragged ? 0.45 : 0), radius: 10, y: 5)
        .onHover { inside in
            if inside { hovered = widget } else if hovered == widget { hovered = nil }
            if dragged == nil { (inside ? NSCursor.openHand : .arrow).set() }
        }
        .onTapGesture { selected = widget }
        .gesture(drag(widget, frame))
        .popover(isPresented: Binding(get: { selected == widget }, set: { if !$0 && selected == widget { selected = nil } })) {
            WidgetOptions(widget: widget, place: place, move: { move(widget, to: $0) }, openTab: openTab,
                          edit: { button in
                              selected = nil
                              // The popover has to be gone before a sheet can open.
                              DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { editing = button }
                          }, delete: delete)
        }
        .position(center)
        .zIndex(isDragged ? 2 : hovered == widget ? 1 : 0)
        .animation(isDragged ? nil : Self.spring, value: center)
        .animation(Self.spring, value: isDragged)
        .animation(Self.spring, value: scale)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(widget.name)
        .accessibilityValue(place == .main ? "Main page" : place == .more ? "More page" : "Not on the Touch Bar")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { selected = widget }
        .accessibilityAction(named: "Move left") { nudge(widget, -1) }
        .accessibilityAction(named: "Move right") { nudge(widget, 1) }
        .accessibilityAction(named: "Put on the main page") { move(widget, to: .main) }
        .accessibilityAction(named: "Put on the More page") { move(widget, to: .more) }
        .accessibilityAction(named: "Take off the Touch Bar") { move(widget, to: .off) }
    }

    /// Adds or removes without dragging.
    private func quickButton(_ widget: Widget, _ place: Place, inset: CGFloat) -> some View {
        Button {
            hovered = nil
            move(widget, to: place == .off ? .main : .off)
        } label: {
            Image(systemName: place == .off ? "plus.circle.fill" : "minus.circle.fill").font(.system(size: 15))
                .symbolRenderingMode(.palette).foregroundStyle(.white, place == .off ? Color.green : .gray)
        }
        .buttonStyle(.plain)
        .offset(x: 6 - inset, y: place == .off ? 2 : -6)
        .help(place == .off ? "Add to the main page" : "Take off the Touch Bar")
    }

    private func drag(_ widget: Widget, _ frame: CGRect) -> some Gesture {
        DragGesture(minimumDistance: 3, coordinateSpace: .named(Self.space))
            .onChanged { value in
                if dragged == nil {
                    dragged = widget
                    selected = nil
                    grab = CGSize(width: frame.midX - value.startLocation.x, height: frame.midY - value.startLocation.y)
                    draft = prefs.slots
                    NSCursor.closedHand.set()
                }
                guard dragged == widget else { return }
                finger = value.location
                let next = Plan.dropping(widget, at: finger, in: prefs.slots, available: prefs.available)
                if next != draft {
                    draft = next
                    NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                }
            }
            .onEnded { _ in
                // Nothing is saved, and the real Touch Bar doesn't change, until here.
                if let draft { change { $0 = draft } }
                draft = nil
                dragged = nil
                NSCursor.openHand.set()
            }
    }

    // MARK: Changes

    private func change(_ edit: (inout [WidgetSlot]) -> Void) {
        var new = prefs.slots
        edit(&new)
        guard new != prefs.slots else { return }
        remember()
        prefs.slots = new
    }

    private func remember() {
        history = Array((history + [Saved(slots: prefs.slots, buttons: prefs.buttons)]).suffix(30))
    }

    private func undo() {
        guard let last = history.popLast() else { return }
        if last.buttons != prefs.buttons { prefs.buttons = last.buttons }
        prefs.slots = last.slots
    }

    /// Adds a new button to the main page, or to the More page if it doesn't fit. Or saves changes to one.
    private func save(_ button: CustomButton) {
        remember()
        if let index = prefs.buttons.firstIndex(where: { $0.id == button.id }) {
            prefs.buttons[index] = button
            return
        }
        prefs.buttons.append(button)
        let widget = Widget.custom(button.id)
        let onMain = prefs.slots + [WidgetSlot(widget: widget, place: .main)]
        let fits = !TouchBarPreview.split(onMain, available: prefs.available).hidden.contains(widget)
        prefs.slots = fits ? onMain : prefs.slots + [WidgetSlot(widget: widget, place: .more)]
    }

    private func delete(_ button: CustomButton) {
        remember()
        selected = nil
        prefs.slots.removeAll { $0.widget == .custom(button.id) }
        prefs.buttons.removeAll { $0.id == button.id }
    }

    /// To the end of a page.
    private func move(_ widget: Widget, to place: Place) {
        change { slots in
            guard let old = slots.firstIndex(where: { $0.widget == widget }), slots[old].place != place else { return }
            slots.remove(at: old)
            slots.append(WidgetSlot(widget: widget, place: place))
        }
    }

    private func nudge(_ widget: Widget, _ step: Int) {
        change { slots in
            guard let place = slots.first(where: { $0.widget == widget })?.place else { return }
            let page = slots.indices.filter { slots[$0].place == place }
            guard let at = page.firstIndex(where: { slots[$0].widget == widget }), page.indices.contains(at + step) else { return }
            slots.swapAt(page[at], page[at + step])
        }
    }
}

// MARK: - Where everything goes

@MainActor
struct Plan {
    static let title: CGFloat = 24
    static let cell = CGSize(width: 140, height: 62)
    private static let gap: CGFloat = 8, pad: CGFloat = 10, room: CGFloat = 700

    private(set) var frames: [Widget: CGRect] = [:]
    private(set) var zones: [Place: CGRect] = [:]
    private(set) var noRoom: [Widget] = []
    private(set) var height: CGFloat = 0
    private(set) var esc = CGRect.zero, back = CGRect.zero
    private(set) var moreKey: CGRect?
    /// The main page is drawn at its real size, or a bit smaller when it uses the full width.
    let scale: CGFloat

    init(_ slots: [WidgetSlot], available: CGFloat) {
        scale = Self.room / available
        func on(_ place: Place) -> [Widget] { slots.filter { $0.place == place }.map(\.widget) }
        let pad = Self.pad, gap = Self.gap
        var y = Self.title

        // Main page. What doesn't fit goes on a second line, marked.
        let fits = TouchBarPreview.split(slots, available: available)
        noRoom = fits.hidden
        let row = 30 * scale
        var x = pad
        esc = CGRect(x: x, y: y + pad, width: 48 * scale, height: row)
        x += (48 + gap) * scale
        for widget in fits.shown {
            frames[widget] = CGRect(x: x, y: y + pad, width: widget.width * scale, height: row)
            x += (widget.width + gap) * scale
        }
        if !on(.more).isEmpty { moreKey = CGRect(x: x, y: y + pad, width: 44 * scale, height: row) }
        var bottom = flow(fits.hidden, from: pad, y: y + pad + (fits.hidden.isEmpty ? 0 : row + gap), scale: scale)
        zones[.main] = CGRect(x: 0, y: y, width: 720, height: bottom + pad - y)
        y = bottom + pad + 14 + Self.title

        // More page
        back = CGRect(x: pad, y: y + pad, width: 44, height: 30)
        bottom = flow(on(.more), from: pad + (on(.more).isEmpty ? 0 : 52), y: y + pad, scale: 1)
        zones[.more] = CGRect(x: 0, y: y, width: 720, height: bottom + pad - y)
        y = bottom + pad + 14 + Self.title

        // The rest, in a grid with names
        let rest = on(.off)
        for (index, widget) in rest.enumerated() {
            frames[widget] = CGRect(x: pad + CGFloat(index % 5) * Self.cell.width, y: y + 6 + CGFloat(index / 5) * Self.cell.height,
                                    width: Self.cell.width, height: Self.cell.height)
        }
        let rows = CGFloat(max(1, (rest.count + 4) / 5))
        zones[.off] = CGRect(x: 0, y: y, width: 720, height: rows * Self.cell.height + 12)
        height = y + rows * Self.cell.height + 12
    }

    /// Lays buttons out in lines and returns where the last line ends.
    private mutating func flow(_ widgets: [Widget], from start: CGFloat, y: CGFloat, scale: CGFloat) -> CGFloat {
        var x = start, y = y
        for widget in widgets {
            let width = widget.width * scale
            if x + width > Self.pad + Self.room + 0.5 && x > start {
                x = Self.pad
                y += 30 * scale + Self.gap
            }
            frames[widget] = CGRect(x: x, y: y, width: width, height: 30 * scale)
            x += width + Self.gap * scale
        }
        return y + 30 * scale
    }

    /// The order if the button were let go here. Measured without it, so the others don't flicker.
    static func dropping(_ widget: Widget, at point: CGPoint, in slots: [WidgetSlot], available: CGFloat) -> [WidgetSlot] {
        var result = slots.filter { $0.widget != widget }
        let plan = Plan(result, available: available)
        let more = plan.zones[.more]!, off = plan.zones[.off]!
        let place: Place = point.y < more.minY - title ? .main : point.y < off.minY - title ? .more : .off
        let page = result.indices.filter { result[$0].place == place }
        let before = page.filter { index in
            guard let frame = plan.frames[result[index].widget] else { return false }
            return frame.maxY + gap / 2 < point.y || (frame.minY - gap / 2 <= point.y && frame.midX < point.x)
        }.count
        let index = before < page.count ? page[before] : (page.last.map { $0 + 1 } ?? result.count)
        result.insert(WidgetSlot(widget: widget, place: place), at: index)
        return result
    }
}

// MARK: - Options for one button

private struct WidgetOptions: View {
    @ObservedObject private var prefs = Prefs.shared
    let widget: Widget
    let place: Place
    let move: (Place) -> Void
    let openTab: (SettingsTab) -> Void
    let edit: (CustomButton) -> Void
    let delete: (CustomButton) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(widget.name, systemImage: widget.symbol).font(.headline)
            if widget.custom == nil {
                Text(widget.help).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 380, alignment: .leading)
            }
            Picker("Place", selection: Binding(get: { place }, set: move)) {
                ForEach(Place.allCases, id: \.self) { Text($0.name).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden()
            options
        }
        .padding(16)
        .frame(minWidth: 280)
    }

    @ViewBuilder private var options: some View {
        switch widget {
        case .media:
            Slider(value: $prefs.mediaWidth, in: 100...320, step: 10) { Text("Width") }
            Toggle("Album cover", isOn: $prefs.showArt)
            Toggle("Moving bars", isOn: $prefs.showBars)
            Toggle("Colour from the cover", isOn: $prefs.tintFromArt)
        case .timer:
            TimeButtons(minutes: Binding(get: { Double(prefs.focusMinutes) }, set: { prefs.focusMinutes = Int($0) }),
                        presets: [15, 25, 45, 60], range: 5...180).frame(width: 420)
        case .memory:
            Picker("Button shows", selection: $prefs.systemShows) {
                ForEach(SystemStats.Shows.offered) { Text($0.name).tag($0) }
            }
            Toggle("Include swap", isOn: $prefs.showSwap)
        case .clips: Stepper("Remember \(prefs.maxClips) items", value: $prefs.maxClips, in: 1...20)
        case .dock, .apps:
            Toggle("Finder", isOn: $prefs.dockFinder)
            Toggle("Trash", isOn: $prefs.dockTrash)
            Toggle("Only running apps", isOn: $prefs.dockOnlyRunning)
            Toggle("Unread badges", isOn: $prefs.dockBadges)
        case .status:
            Toggle("Date", isOn: $prefs.statusDate)
            Toggle("Clock", isOn: $prefs.statusClock)
            Toggle("Wi-Fi signal", isOn: $prefs.statusWifi)
            Toggle("Battery", isOn: $prefs.statusBattery)
        case .weather: Button(prefs.city.isEmpty ? "Choose a city…" : "City: \(prefs.city)…") { openTab(.status) }
        case .banner: Button("Text, style and speed…") { openTab(.banner) }
        case .custom:
            if let button = widget.custom {
                HStack {
                    Button("Try it") { button.run() }
                    Button("Edit…") { edit(button) }
                    Spacer()
                    Button("Delete", role: .destructive) { delete(button) }
                }
            }
        default: EmptyView()
        }
    }
}
