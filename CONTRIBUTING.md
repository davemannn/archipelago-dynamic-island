# Contributing to Archipelago

Thanks for helping. Bug reports, ideas, visualizers and code are all welcome, and you don't need Xcode.

## Set up

1. Install Apple's Command Line Tools: `xcode-select --install`
2. Fork the repository, then clone your fork.
3. Run `bash build.sh`. It builds the app into `~/Applications` and opens it.

No Touch Bar? The screen island, the settings and the previews work on every Mac with macOS 13 or later.

`bash build.sh check` only looks for mistakes, for Intel and Apple silicon. Every pull request runs the same check.

## Good first contributions

**A new visualizer**
1. Add a case to `LineStyle` in `Sources/Lines.swift`, with a name and a help text, and put it in `classics`.
2. Draw it in `Painter` in `Sources/Visualizer.swift`. You get the spectrum, the wave and the bass 30 times a second.
3. It shows up in Settings and in the hold menu by itself.

**A new colour set:** add a case to `LinePaint` in `Sources/Lines.swift`.

**A new theme:** add a line to the list in `Sources/Theme.swift`.

**New eyes:** add a case to `EyeKind` and draw it in `Sources/Eyes.swift`.

**Something new for the closed island:** add a case to `ClosedSlot` in `Sources/ClosedSlot.swift`, with a fixed width.

**A unit or a meeting service:** the lists are in `Sources/Maths.swift` and `Sources/Meetings.swift`.

**A new widget:** add a case to `Widget` in `Sources/Prefs.swift`. The compiler then points out every place that needs it.

## House rules

- **Native only.** Swift and Apple's frameworks: no Electron and no third-party packages.
- **Quiet.** Prefer notifications to timers. Nothing polls more often than every 2 seconds, except what is moving on screen.
- **Private.** Clipboard history stays in memory, and skips what is marked as secret. Nothing goes online unless the user chose it, and
  whatever does is listed under "What goes online" in the README.
- **Always a way out.** The esc button stays first on the main page.
- **Never a blank button.** Every icon has a fallback text, and icon-only buttons have an accessibility label.
- **Plain words.** Write interface texts the way you'd explain them to a friend.
- **Private Apple APIs** are looked up while the app runs, and the app must keep working when one is missing.

## Pull requests

Keep each one to a single change, say which Mac and macOS version you tried it on, and add a screenshot if it's visible.
Not sure about an idea? Open an issue first.

By contributing you agree that your work is shared under the [MIT License](LICENSE).
