// The Extras tab of the settings, and the look codes under Themes.
import AppKit
import SwiftUI

struct ExtrasSettings: View {
    @ObservedObject private var prefs = Prefs.shared
    @ObservedObject private var lyrics = Lyrics.shared
    @State private var canRead = CGPreflightScreenCaptureAccess()
    private static let example = "open -g \"archipelago://show?text=Build%20done&symbol=hammer.fill&color=green\""

    var body: some View {
        Form {
            Section("Lyrics") {
                Toggle(isOn: $prefs.lyrics) {
                    Named("Show the words in time with the song", "In the closed island, on the Touch Bar while the live lines or the visualizer show, and over the visualizer in full screen.\n\nTo find them, the title and artist of each song go to lrclib.net, a free collection of lyrics. Nothing goes there while this is off.")
                }
                Text("While this is on, the title and artist of each song go to lrclib.net.").font(.caption).foregroundStyle(.secondary)
                if prefs.lyrics {
                    Picker("In full screen", selection: $prefs.lyricStyle) { ForEach(LyricStyle.allCases) { Text($0.name).tag($0) } }
                    if lyrics.state != .off {
                        LabeledContent("This song") {
                            switch lyrics.state {
                            case .looking: Text("Looking…")
                            case .none: Text("No words found")
                            default: Stepper(lyrics.shift == 0 ? "In time" : String(format: "%+.2f s", lyrics.shift), value: $lyrics.shift, in: -30...30, step: 0.25)
                            }
                        }
                    }
                }
            }
            Section("Claude Code") {
                Toggle(isOn: $prefs.agents) {
                    Named("Show what Claude Code is doing", "Working, waiting for you, or ready. Claude Code keeps a small file about each session on this Mac. Only the state, the name and the folder are read from it, never a conversation.\n\nPut the button on the island or the Touch Bar, or choose Claude Code for the closed island. Answering a question still happens in Claude Code itself: click a session to go there.")
                }
                Toggle("Tell me when it's done or needs me", isOn: $prefs.agentNotices).disabled(!prefs.agents)
            }
            Section("Meetings") {
                Toggle(isOn: $prefs.meetings) {
                    Named("A minute before a meeting, tell me", "Finds Zoom, Google Meet, Teams, Webex and FaceTime links in your next calendar event. From ten minutes before the start, the event on the island and the Touch Bar becomes a Join button.\n\nThis needs the Calendar permission. Tap Next event once and macOS asks for it.")
                }
            }
            Section("Copy text from the screen") {
                Toggle(isOn: $prefs.grabKey) {
                    Named("Shortcut: Control-Option-T", "Drag over a picture, a video or anything else on the screen, and the text in it is copied. Your Mac reads it by itself. The picture is deleted straight away.")
                }
                HStack {
                    Text(canRead ? "Screen Recording is allowed." : "Needs the Screen Recording permission.").font(.caption).foregroundStyle(canRead ? Color.secondary : .orange)
                    Spacer()
                    Button(canRead ? "Try it" : "Allow…") { Grab.start() }
                }
            }
            Section("To-dos and water") {
                HStack {
                    Named("To-do list", "Type something like \"Call mum tomorrow 6pm\" and you get a reminder then. The list is saved on this Mac only.")
                    Spacer()
                    Button("Open") { Live.shared.openPage(.todo) }
                }
                VStack(alignment: .leading, spacing: 8) {
                    Named("Remind me to drink water every", "Only while you are at the Mac, and not during a full-screen video. Count your glasses on the to-do page.")
                    TimeButtons(minutes: $prefs.waterMinutes, presets: [30, 45, 60, 90, 120], range: 15...240, step: 15, never: true)
                }
                .padding(.vertical, 2)
            }
            Section("Your own scripts") {
                Toggle(isOn: $prefs.scriptLinks) {
                    Named("Let scripts show messages", "Any script, Shortcut or app on this Mac can then show a line of text on the island by opening a link. It can also open a page, with archipelago://open?page=todo.\n\nWeb pages can open such links too, though the browser asks you first. That is why this is off to begin with.")
                }
                if prefs.scriptLinks {
                    HStack {
                        Text(Self.example).font(.system(size: 11, design: .monospaced)).textSelection(.enabled).lineLimit(2)
                        Spacer()
                        Button("Copy") { Live.shared.copyClip(Self.example) }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in canRead = CGPreflightScreenCaptureAccess() }
    }
}

/// Everything about how it looks, as one line of text to send to someone.
struct LookCodes: View {
    @State private var before: LookCode?
    @State private var message: String?

    var body: some View {
        HStack(spacing: 8) {
            Named("Look code", "One line of text with your theme, banner style, visualizer, eyes, glow and colours. Send it to a friend, or keep it to get this look back. Your name and other settings aren't in it.")
            Spacer()
            if let message { Text(message).font(.caption).foregroundStyle(.secondary) }
            if let before {
                Button("Undo") { before.use(); self.before = nil; message = nil }
            }
            Button("Copy mine") {
                Live.shared.copyClip(LookCode.now.text)
                message = "Copied"
            }
            Button("Paste one") {
                guard let code = LookCode(NSPasteboard.general.string(forType: .string) ?? "") else { message = "Copy a code that starts with ISLAND- first"; return }
                before = .now
                code.use()
                message = "Done"
            }
        }
    }
}
