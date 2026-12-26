// The island's newer pages: maths, to-dos and water, agents, and messages.
import AppKit
import SwiftUI

/// A text field in the island's own style, ready to type in when its page opens.
private struct IslandField: View {
    let prompt: String, symbol: String
    @Binding var text: String
    let ink: Color
    let done: () -> Void
    @FocusState private var isTyping: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).foregroundStyle(ink.opacity(0.6))
            TextField("", text: $text, prompt: Text(prompt).foregroundColor(ink.opacity(0.4)))
                .textFieldStyle(.plain).font(.system(size: 14)).foregroundStyle(ink).focused($isTyping).onSubmit { done(); isTyping = true }
                .accessibilityLabel(prompt)
        }
        .padding(.horizontal, 11).frame(height: 32)
        // The hint and the selection follow the theme, not the Mac's own light or dark mode.
        .environment(\.colorScheme, (NSColor(ink).usingColorSpace(.sRGB)?.brightnessComponent ?? 1) > 0.5 ? .dark : .light)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(ink.opacity(0.09)))
        .onAppear { DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { isTyping = true } }
    }
}

struct MathsPage: View {
    @ObservedObject private var maths = Calculator.shared
    let ink: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            IslandField(prompt: "18% of 2400, 5 miles to km, 500 usd to inr", symbol: "function", text: $maths.text, ink: ink) { maths.finish() }
            if let answer = maths.answer {
                HStack(alignment: .firstTextBaseline) {
                    Text(answer.shown).font(.system(size: 30, weight: .bold, design: .rounded)).foregroundStyle(ink).lineLimit(1).minimumScaleFactor(0.5).textSelection(.enabled)
                    Spacer()
                    Text("Return copies it").font(.system(size: 11)).foregroundStyle(ink.opacity(0.45))
                }
                .padding(.horizontal, 4)
            } else if let note = maths.note, !note.hasPrefix("Copied") || maths.earlier.isEmpty {
                Text(note).font(.system(size: 13)).foregroundStyle(ink.opacity(0.6)).padding(.horizontal, 4)
            } else if maths.earlier.isEmpty {
                Text("Percentages, k, lakh and crore, units and currencies.").font(.system(size: 12)).foregroundStyle(ink.opacity(0.45)).padding(.horizontal, 4)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 2) {
                        ForEach(maths.earlier) { item in
                            Button { maths.copy(item) } label: {
                                HStack {
                                    Text(item.question).foregroundStyle(ink.opacity(0.55)).lineLimit(1)
                                    Spacer()
                                    Text(item.shown).fontWeight(.semibold).foregroundStyle(ink)
                                }
                                .font(.system(size: 12)).padding(.horizontal, 6).frame(height: 21).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain).help("Copy \(item.plain)")
                        }
                    }
                }
            }
            Spacer(minLength: 0)
        }
    }
}

struct TodoPage: View {
    @ObservedObject private var todos = Todos.shared
    @State private var text = ""
    let ink: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            IslandField(prompt: "Call mum tomorrow 6pm", symbol: "plus", text: $text, ink: ink) { withAnimation(.easeOut(duration: 0.2)) { todos.add(text) }; text = "" }
            if todos.items.isEmpty {
                Text("Nothing to do. Add a day or time and you get a reminder.").font(.system(size: 12)).foregroundStyle(ink.opacity(0.45)).padding(.horizontal, 4)
            }
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 1) { ForEach(todos.sorted) { row($0) } }
            }
        }
    }

    private func row(_ item: Todo) -> some View {
        HStack(spacing: 8) {
            Button { withAnimation(.easeOut(duration: 0.2)) { todos.toggle(item.id) } } label: {
                HStack(spacing: 8) {
                    Image(systemName: item.isDone ? "checkmark.circle.fill" : "circle").foregroundStyle(item.isDone ? Color.themeAccent : ink.opacity(0.6))
                    Text(item.text).strikethrough(item.isDone).foregroundStyle(ink.opacity(item.isDone ? 0.4 : 1)).lineLimit(1)
                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .accessibilityValue(item.isDone ? "Done" : "To do")
            if let due = item.due, !item.isDone {
                Text(Calendar.current.isDateInToday(due) ? due.formatted(date: .omitted, time: .shortened)
                     : due.formatted(.dateTime.weekday(.abbreviated).day().hour().minute()))
                    .font(.system(size: 11)).foregroundStyle(due < Date() ? .red : ink.opacity(0.5))
            }
            Button { withAnimation(.easeOut(duration: 0.2)) { todos.remove(item.id) } } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(ink.opacity(0.4)).frame(width: 18, height: 18).contentShape(Rectangle()) }
                .accessibilityLabel("Delete \(item.text)")
        }
        .buttonStyle(.plain).font(.system(size: 13)).padding(.horizontal, 4).frame(height: 23)
    }
}

struct WaterButton: View {
    @ObservedObject private var todos = Todos.shared
    var body: some View {
        Button { todos.drink() } label: { Label("\(todos.glasses)", systemImage: "drop.fill") }
            .help("Glasses of water today. Click when you had one.").accessibilityLabel("Glasses of water today: \(todos.glasses). Add one")
            .contextMenu { Button("One less") { todos.drink(-1) } }
    }
}

struct AgentsPage: View {
    @ObservedObject private var agents = Agents.shared
    let ink: Color

    var body: some View {
        if agents.all.isEmpty {
            Label("Claude Code isn't running", systemImage: "sparkles").font(.system(size: 13)).foregroundStyle(ink.opacity(0.6)).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView(.vertical, showsIndicators: false) { VStack(spacing: 5) { ForEach(agents.all) { row($0) } } }
        }
    }

    private func row(_ agent: Agent) -> some View {
        Button { agents.open(agent) } label: {
            HStack(spacing: 10) {
                Circle().fill(agent.color).frame(width: 8, height: 8)
                VStack(alignment: .leading, spacing: 0) {
                    Text(agent.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(ink)
                    Text(agent.folder).font(.system(size: 11)).foregroundStyle(ink.opacity(0.5))
                }
                .lineLimit(1)
                Spacer(minLength: 6)
                VStack(alignment: .trailing, spacing: 0) {
                    Text(agent.stateName).font(.system(size: 11, weight: .semibold)).foregroundStyle(agent.color)
                    Text(agent.since, style: .relative).font(.system(size: 11)).monospacedDigit().foregroundStyle(ink.opacity(0.5))
                }
            }
            .padding(.horizontal, 11).frame(height: 40)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(ink.opacity(0.07))).contentShape(Rectangle())
        }
        .buttonStyle(.plain).help("Go to the window it runs in").accessibilityElement(children: .combine)
    }
}

struct MessagesPage: View {
    @ObservedObject private var live = Live.shared
    let ink: Color
    var body: some View {
        if live.messages.isEmpty {
            Label("No messages yet", systemImage: "bell").font(.system(size: 13)).foregroundStyle(ink.opacity(0.6)).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 1) {
                    ForEach(live.messages) { message in
                        HStack(spacing: 9) {
                            Image(systemName: message.notice.symbol).foregroundStyle(message.notice.color ?? ink).frame(width: 18)
                            Text(message.notice.text).foregroundStyle(ink).lineLimit(1).help(message.notice.text)
                            Spacer(minLength: 6)
                            Text(message.date, format: .dateTime.hour().minute()).font(.system(size: 11)).foregroundStyle(ink.opacity(0.5))
                        }
                        .font(.system(size: 13)).padding(.horizontal, 4).frame(height: 24).accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }
}
