<div align="center">

<img src="docs/icon.png" width="120" alt="Archipelago app icon: three white islands in blue water">

# Archipelago

**The open-source dynamic island for Mac, on your screen and on your Touch Bar.**

Music and lyrics, clipboard history, a file shelf with AirDrop, to-dos, a focus timer and music visualizers,
at the top of any Mac, with or without a notch. Native Swift. No Electron. No Xcode needed.

[![Check](https://github.com/davemannn/archipelago-dynamic-island/actions/workflows/check.yml/badge.svg)](https://github.com/davemannn/archipelago-dynamic-island/actions/workflows/check.yml)
![macOS 13 or later](https://img.shields.io/badge/macOS-13%2B-blue)
![Swift](https://img.shields.io/badge/Swift-native-orange)
[![MIT License](https://img.shields.io/badge/license-MIT-green)](LICENSE)
[![Contributions welcome](https://img.shields.io/badge/contributions-welcome-ff69b4)](CONTRIBUTING.md)
[![Sponsor](https://img.shields.io/badge/sponsor-%E2%99%A5-db61a2)](https://github.com/sponsors/davemannn)

[Install](#install) · [Features](#features) · [The story](#the-story) · [How it works](#how-it-works) · [Contribute](#contribute) · [FAQ](#faq)

</div>

![The dynamic island on a Mac: resting with a song and timer, open with the music player, clipboard history, and a visualizer](docs/island-states.png)

## Why Archipelago?

The iPhone has a Dynamic Island. The Mac has a menu bar, sometimes a notch, and on many MacBook Pros a Touch Bar that
mostly shows a volume slider. Archipelago turns those edges into live islands: small while you work, and full of useful
things when you reach for them.

- **Works on Macs with and without a notch**, and with or without a Touch Bar.
- **Light.** Animations run in Core Animation, and idle views stop drawing.
- **Private.** No account and no tracking. Only the weather, lyrics and exchange rates go online, each only after you
  ask for it. See [what goes online](#what-goes-online).

## Features

### The screen island

Move the pointer to the top middle of the screen and it opens.

| | |
|---|---|
| **Now playing** | The song scrolls by while the island is closed. Open it for artwork, progress and controls, with Music, Spotify and browsers, YouTube included |
| **Clipboard history** | Kept in memory only, and skips what password managers mark as secret |
| **File shelf and AirDrop** | Drop files to park them, or drop them on AirDrop to send them |
| **Focus timer** | Counts down in the island |
| **Live messages** | Charger, low battery, new tracks and a finished timer |
| **System stats** | CPU, memory and temperature |
| **Lyrics** | The line being sung, in the closed island, on the Touch Bar, and in full screen word by word. Off until you turn it on |
| **Claude Code** | Which sessions are working, waiting for you or done. Click one to go there |
| **Join meetings** | A Join button for Zoom, Meet, Teams, Webex and FaceTime links in your calendar |
| **Copy text from the screen** | Control-Option-T, drag over a picture or a video, and its text is copied. Works offline |
| **Quick maths** | `18% of 2400`, `5 miles to km`, `3 lakh + 20k`, `500 usd to inr` |
| **To-dos and water** | `Call mum tomorrow 6pm` reminds you then. A drop counts your glasses |
| **Quiet mode** | Messages wait during a full-screen video and come back as one |
| **More** | Dock apps, brightness and volume, sound output, calendar, weather, keep awake |

![New on the island: lyrics with a glow, a Join button for meetings, eyes, a to-do list, quick maths and Claude Code sessions](docs/extras.png)

**A little life.** While nothing plays, the closed island can show the time, weather, battery and more, or a pair of eyes
that follow your pointer and blink. While music plays, its edge can glow with the beat in the colours of the album cover.

Choose and arrange the buttons in Settings, and pick a theme: Midnight, Night City, Synthwave, Terminal and more. A
**look code** turns your theme, banner and visualizer into one line of text to share.

**Your own scripts** can show messages too, once you turn that on under Extras:

```bash
make && open -g "archipelago://show?text=Build%20done&symbol=hammer.fill&color=green"
```

### The Touch Bar

![Archipelago on the MacBook Pro Touch Bar with music, clipboard, timer, Dock, brightness, volume and a visualizer](docs/touch-bar.png)

- **Drag and drop editor** for the main page and the More page, with live previews
- **Hold, slide, let go** on any button for more choices, like Apple's own sliders
- **Your own buttons** that open an app or website, or run a Shortcut or a script
- **The Dock on the Touch Bar**, with unread badges
- **The esc key stays**, always first

### Music visualizers

They follow the real beat of whatever plays. There are 11 styles, from Siri-like lights to classics in the spirit of
old music players. Tap to fill the whole Touch Bar, hold with one finger for styles, and with two for colours.

On the dynamic island they also go **full screen**, drawn by the graphics chip at your display's own resolution, 60 times a second. Move the pointer for the music controls, which fade away again by
themselves. Space plays and pauses, ← → change the song, ↑ ↓ change the style, L shows the lyrics, and esc leaves.

![Lyrics over a full-screen visualizer, with the word being sung lit up](docs/lyrics.png)

![Six animated music visualizers: Bars, Scope, Ocean Mist, Fire Storm, Alchemy and Battery](docs/visualizers.gif)

### Name banners

Your name or any text, in 11 moving styles: liquid chrome, aurora, split-flap, hologram, synthwave, brutalist, blood bath and a few cyberpunk classics. Hold for styles, or with two fingers for colours. It doubles as a Touch Bar screen saver.

![11 animated banner styles: Liquid chrome, Aurora, Split-flap, Hologram, Synthwave, Brutalist, Blood bath, Night City, Code rain, Glitch and 8-bit](docs/banners.gif)

## Install

You build it yourself with one command. You need macOS 13 or later and Apple's free Command Line Tools, not Xcode.

**1. Get the Command Line Tools** (skip this if you have them)

```bash
xcode-select --install
```

**2. Download and build**

```bash
git clone https://github.com/davemannn/archipelago-dynamic-island.git
cd archipelago-dynamic-island
bash build.sh
```

The app lands in `~/Applications/Archipelago.app` and opens by itself.

**3. Say hello to the island.** Move the pointer to the top middle of your screen. On a Touch Bar Mac, tap the islands
button in the Control Strip.

**4. Make it yours.** Click the islands icon in the menu bar, then **Settings…**. The built-in guide explains every button.

<details>
<summary><b>Permissions: what macOS may ask, and why</b></summary>

All of them are optional.

| Permission | Used for |
|---|---|
| Accessibility | The esc button, unread badges on the Dock, and lines that move when you type |
| System Audio Recording | Lets visualizers follow the beat (macOS 14.2 or later). Sound is never saved or sent |
| Calendars | Your next event and the Join button |
| Screen Recording | Copying text from the screen. The picture is read on your Mac and deleted at once |
| Automation | Controlling Music or Spotify |

The app is signed on your own Mac, so macOS can forget these after you rebuild. If a switch looks on but nothing
happens, remove Archipelago from that list and allow it again.

</details>

<details>
<summary><b>Update or uninstall</b></summary>

Update: `git pull && bash build.sh`

Uninstall: quit the app and move `~/Applications/Archipelago.app` to the Trash. To remove its settings too:
`defaults delete io.github.davemannn.archipelago`

</details>

## What goes online

| What | Where | When |
|---|---|---|
| Your city's position | open-meteo.com | After you choose a city for the weather |
| Title and artist of the song | lrclib.net | After you turn on lyrics |
| Nothing about you, just a request for today's rates | open.er-api.com | When you convert a currency |

Clipboard history, messages and lyrics stay in memory and are gone when the app quits. Your to-dos are saved on your
Mac only.

## The story

**One island.** It began as a small experiment called TouchIsland: a single page on a 2019 MacBook Pro's Touch Bar, with
the song that was playing, a timer and the clipboard. Its first version had never even been compiled.

**A second island.** The Touch Bar is easy to forget when your eyes are on the screen. So the same live things moved up
to the top of the display too, and a file shelf with AirDrop came along.

**Then they kept coming.** A name in neon. A Dock. Buttons people make themselves. Lines that feel the beat, and the
visualizers we used to stare at instead of doing homework. One island had become many, and a group of islands has a
name: an **archipelago**.

**The next island is yours.** The app is open source so that it can grow in directions one person wouldn't think of.

## How it works

Everything is Swift, AppKit and SwiftUI, plus one small Objective-C helper. There are no dependencies.

| Step | What happens | Where |
|---|---|---|
| 1. Float an island | A borderless panel sits at the top of the screen, and springs open under the pointer | [`ScreenIsland.swift`](Sources/ScreenIsland.swift) |
| 2. Hear about the music | A helper reports every change from any player, so nothing has to poll | [`NowPlaying.swift`](Sources/NowPlaying.swift), [`NowPlayingHelper.m`](Sources/NowPlayingHelper.m) |
| 3. Stay on the Touch Bar | One bar stays open and only its buttons are swapped, so other bars never flash between pages | [`main.swift`](Sources/main.swift) |
| 4. Feel the beat | A Core Audio tap feeds an FFT, and a beat finder turns that into a few numbers | [`Beat.swift`](Sources/Beat.swift) |
| 5. Paint it | Visualizers write pixels straight into a small picture, 30 times a second | [`Visualizer.swift`](Sources/Visualizer.swift), [`Lines.swift`](Sources/Lines.swift) |
| 6. Hold and slide | One gesture handles taps, holds and swipes, so they never compete | [`Hold.swift`](Sources/Hold.swift) |
| 7. Sing along | Timed lyrics are matched to the song, and one timer waits for the next line or word | [`Lyrics.swift`](Sources/Lyrics.swift), [`LyricsView.swift`](Sources/LyricsView.swift) |
| 8. Remember your choices | Settings, layout editor and live previews share one store | [`Prefs.swift`](Sources/Prefs.swift), [`SettingsWindow.swift`](Sources/SettingsWindow.swift) |

Showing a Touch Bar outside the active app and reading what other apps play needs **private Apple APIs**. That's why
Archipelago can't be in the App Store, and why a macOS update may break something. Please report it when that happens.

## Contribute

Contributions of every size are welcome, and [CONTRIBUTING.md](CONTRIBUTING.md) shows how to add a visualizer, colour
set, theme or widget. Great places to start:

- [ ] Try it on a **MacBook with a notch** and tell us what looks off
- [ ] Try it on **Apple silicon** and on **macOS 13, 14 and 26**
- [ ] Add a visualizer, a theme or a banner style
- [ ] Translate the interface
- [ ] Make a signed, ready-to-download release

Found a bug or have an idea? [Open an issue](https://github.com/davemannn/archipelago-dynamic-island/issues/new/choose).
If you like it, a ⭐ helps other people find it.

## Sponsor

Archipelago is free and stays free. If it makes your day a little nicer, you can
[sponsor its development on GitHub](https://github.com/sponsors/davemannn). It pays for time to fix, test and add islands.

## FAQ

**Does it work without a notch?** Yes. The island hangs from the top edge of the screen. On a notch it grows around the camera.

**Does it get in the way of full-screen videos?** No. It hides while an app fills the screen, unless you turn that off.

**Do I need a Touch Bar?** No. Without one, Archipelago is a dynamic island for your screen, and the Touch Bar settings stay hidden.

**Which Macs is it tested on?** So far a 2019 Intel MacBook Pro with Touch Bar on macOS 15. The code also compiles for
Apple silicon, and the notch layout has only been tried in the preview. Reports from other Macs are very welcome.

**Can it show lyrics?** Yes. Turn them on in Settings › Extras. Not every song has timed lyrics, and videos with a longer
intro may need a nudge with [ and ].

**Can it answer Claude Code for me?** No. It shows which session is waiting and takes you there with one click.

**Does it work with YouTube?** Yes. It shows what a browser is playing, just like Music and Spotify.

**Why does my Touch Bar go dark?** macOS turns it off after about 75 seconds without input, and apps can't change that.
Touch it or press a key.

**Is it an alternative to Pock, MTMR, BetterTouchTool or a notch app?** It overlaps with them. Archipelago puts a screen
island and a Touch Bar island into one small, free app.

## Thanks

To [Pock](https://github.com/pock/pock) and [boring.notch](https://github.com/TheBoredTeam/boring.notch) for showing
what these corners of the Mac can be, to [mediaremote-adapter](https://github.com/ungive/mediaremote-adapter) for the
idea of asking macOS what is playing through Perl, and to [Open-Meteo](https://open-meteo.com) for the weather, [LRCLIB](https://lrclib.net) for the lyrics and
[ExchangeRate-API](https://www.exchangerate-api.com) for the rates. Some of the extras were inspired by
[DeskHalo](https://github.com/consoleisrealistic/dynamic-island-for-windows) for Windows, and written from scratch.

## License

[MIT](LICENSE). Archipelago is an independent project and isn't connected to Apple. Dynamic Island, Touch Bar, MacBook
Pro, Siri and AirDrop are trademarks of Apple Inc.
