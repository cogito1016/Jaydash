# Jaydash

**An always-on-top side panel for macOS: your next meeting, system load, top processes, Docker containers, a quick memo, and a real terminal, all in one place.**

> **Why Jaydash?** I work across several monitors, each with one fixed job: code, logs, chat. The small things I need all day (my calendar, a scratchpad, a terminal for one-off commands) never had a home. They lived in extra apps and browser tabs that got buried behind other windows, so I kept reopening them. Jaydash pins them all to one panel at the edge of the screen, always in the same place.

<p align="center">
  <img src="docs/images/jaydash-en.png" alt="Jaydash panel" width="300">
  &nbsp;&nbsp;
  <img src="docs/images/jaydash-month-en.png" alt="Jaydash with the month view open" width="300">
</p>

<p align="center"><sub>Screenshots use the built-in demo data. Korean UI: <a href="docs/images/jaydash-ko.png">panel</a> · <a href="docs/images/jaydash-month-ko.png">month view</a></sub></p>

- Native Swift/SwiftUI app, no Electron, no background services
- Everything stays on your Mac: no accounts, no telemetry, no network calls
- English and Korean UI
- macOS 13 Ventura or later, Apple Silicon and Intel

## Features

| Section | What you get |
|---|---|
| **Schedule** | The current or next meeting with a live countdown and a one-click **Join** button for Google Meet, Zoom, Teams, Webex, Whereby and Jitsi. Lists today's and tomorrow's events, and opens into a month calendar. Reads macOS Calendar, so Google and Exchange accounts added there show up too. |
| **System** | CPU, GPU, memory (colored by memory pressure), free disk space and load average with sparklines. Expand **Details** for per-core usage, network and disk I/O. |
| **Top Processes** | Top 6 apps by CPU or memory, with helper processes grouped under their app. Quit with a two-click confirm. Core system processes (loginwindow, WindowServer, Dock, …) show a 🔒 and can't be quit. |
| **Docker** | Containers grouped by compose project with CPU/memory, port chips that open `localhost:<port>`, and start/stop/restart buttons. Works with Docker Desktop, OrbStack and Rancher Desktop. |
| **Memo** | A block-based scratchpad (similar to Heynote). Each block has its own language (text, markdown, python, sql, javascript) with live highlighting, checkboxes and list continuation. Saved automatically. |
| **Terminal** | A real terminal (SwiftTerm) running your login shell. vim, ssh, Tab completion and colors all work, and the shell keeps running while the section is collapsed. |

## Requirements

- macOS 13 or later (Apple Silicon or Intel)
- Swift 5.9 or later: Xcode 15+ **or** the Command Line Tools (`xcode-select --install`)
- An internet connection for the first build (downloads [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm))

## Install

Jaydash is distributed as source. You build it on your own Mac with one script:

```bash
git clone https://github.com/cogito1016/Jaydash.git
cd Jaydash
bash build.sh install
```

This builds a release version, installs it to `/Applications/Jaydash.app` and launches it. The first build takes a minute or two.

To try it without installing, run `bash build.sh`. It creates `Jaydash.app` inside the repository folder and launches it from there.

### First launch

| Permission | When it's asked | Notes |
|---|---|---|
| Calendars | When the Schedule section first appears | Needed for the Schedule section. If you clicked Don't Allow, turn Jaydash on in **System Settings → Privacy & Security → Calendars**. |
| Login item | When you enable **Launch at Login** in the ⋯ menu | Appears under **System Settings → General → Login Items**. |
| Folder access | The first time the terminal opens Documents, Desktop, etc. | Standard macOS prompt, once per folder. |

Docker needs no permission. The section fills in as soon as a `docker` CLI is found (Homebrew, Docker Desktop, OrbStack or Rancher Desktop locations).

## Usage

| Action | How |
|---|---|
| Show / hide the panel | **⌥⌘\\** from any app, or the menu bar icon |
| Move | Drag the time/date bar at the top |
| Resize | Drag any edge or corner. The handles under the memo and terminal change their height |
| Fit to screen height / restore | Double-click the top bar |
| Collapse a section | Click its title |
| Settings | **⋯** button, right-click anywhere, or the menu bar icon |
| Memo: new block | **⌘↩** (then pick a language) |
| Memo: toggle checkbox | **⌘⇧↩** or click `[ ]` |
| Memo: merge with the block above | **⌫** at the start of a block |
| Quit | ⋯ → Quit |

The **⋯ menu** has: show/hide sections, which calendars to show, text size (85–150%), opacity, system refresh interval, click-through (the panel ignores the mouse so you can click what's underneath; turn it off from the menu bar icon), keep on top (on by default; turn it off and the panel becomes a normal window that others can cover, and a click or **⌥⌘\\** brings it back to the front), language, theme, launch at login, and reset position.

## Language

The UI is available in **English** and **Korean**. By default Jaydash follows the first preferred language in macOS settings. To pick one explicitly, use **⋯ → Language / 언어**: System Default, 한국어, or English. The change applies immediately.

## Theme

**⋯ → Theme**: System Default (the default; follows Light/Dark in macOS settings and switches live), Dark, or Light. The memo and terminal follow the theme too.

If you're upgrading from a version without themes, Jaydash keeps the Dark theme you had; new installs start on System Default. Shell prompt themes made for dark backgrounds (for example Powerlevel10k) can be hard to read in Light; use Dark in that case.

<p align="center">
  <img src="docs/images/jaydash-light-en.png" alt="Jaydash in the light theme" width="300">
</p>

## Data and privacy

- Jaydash makes **no network connections** and sends nothing anywhere. The only outbound action is opening a meeting or `localhost` link in your browser when you click it.
- Calendar events are read through macOS EventKit and only shown on screen. They are never stored or logged.
- Your data lives only on your Mac:
  - Settings: `defaults read io.github.cogito1016.jaydash`
  - Memo: `~/Library/Application Support/Jaydash/memo.md` (copy this file to move your notes to another Mac)
- Jaydash is **not sandboxed**. It runs with your user account's permissions, which it needs to list and quit processes, run `docker`, and host a terminal.
- Meeting **Join** buttons only appear for `https` links whose host is a known meeting service, so a calendar invite can't turn the button into a link to an arbitrary site.

## Troubleshooting

| Problem | Fix |
|---|---|
| `swift: command not found` | Run `xcode-select --install`, then build again. |
| Build fails resolving SwiftTerm | Check your internet connection. If you edited `Package.swift`, note that SwiftTerm 1.19+ needs Swift 6.0 and 1.99+ needs Swift 6.2. |
| Build fails with `unable to spawn process 'metal'` (SwiftTerm's `Shaders.metal`) | `build.sh` retries automatically with an older SDK from Command Line Tools. If none is installed, install Xcode from the App Store, then run `sudo xcode-select -s /Applications/Xcode.app/Contents/Developer`. |
| Schedule says calendar access is required | Turn Jaydash on in System Settings → Privacy & Security → Calendars, then click **Check Again**. |
| Calendar access is asked again after rebuilding | Expected: each build gets a new ad-hoc signature, so macOS asks once more. |
| Google events don't appear | Add the Google account in the macOS Calendar app first. |
| Docker shows "Docker CLI not found" | Install Docker Desktop, OrbStack or Rancher Desktop, or make sure `docker` is in `/opt/homebrew/bin`, `/usr/local/bin`, `~/.docker/bin` or `~/.orbstack/bin`. |
| A prebuilt `Jaydash.app` from someone else "can't be opened" or "is damaged" | Builds are only ad-hoc signed, so Gatekeeper blocks copies downloaded from elsewhere. Build it yourself (recommended), or open it once and then click **Open Anyway** in System Settings → Privacy & Security, or run `xattr -dr com.apple.quarantine /Applications/Jaydash.app`. |
| Launch at Login fails | Install with `bash build.sh install` so the app runs from `/Applications`, then try again. |
| The panel ignores all clicks | Click-through is on. Turn it off from the menu bar icon. |
| The panel is off-screen | ⋯ / menu bar icon → Reset Position. |

## Updating

```bash
cd Jaydash
git pull
bash build.sh install
```

## Uninstall

1. Turn off **Launch at Login** in the ⋯ menu (or remove Jaydash under System Settings → General → Login Items).
2. Quit Jaydash and delete the app and its data:

```bash
rm -rf /Applications/Jaydash.app
rm -rf ~/Library/Application\ Support/Jaydash
defaults delete io.github.cogito1016.jaydash
```

Optionally remove Jaydash from System Settings → Privacy & Security → Calendars.

### Coming from ResourceHUD

Jaydash was previously called ResourceHUD. On first launch it copies your old settings (`local.resourcehud`) and memo (`~/Library/Application Support/ResourceHUD/memo.md`) once, without deleting them. Calendar access and Launch at Login need to be granted again because the app ID changed. You can delete `/Applications/ResourceHUD.app` afterwards.

## Development

```bash
swift build -c release          # build only
bash build.sh                   # build Jaydash.app in the repo and launch it
```

`build.sh` wraps the SwiftPM binary in an app bundle (Info.plist, localized permission strings) and signs it ad-hoc.

### Demo mode and screenshots

The binary accepts a few flags for screenshots and demos. They use built-in sample data instead of your calendar, processes, Docker, memo and shell, and never touch your real settings or memo.

```bash
.build/release/Jaydash --demo                                   # run with sample data (or JAYDASH_DEMO=1)
.build/release/Jaydash --screenshot docs/images/jaydash-en.png --lang en
.build/release/Jaydash --screenshot docs/images/jaydash-month-ko.png --lang ko --view month
.build/release/Jaydash --screenshot /tmp/jaydash-light.png --theme light
```

`--screenshot` renders the panel's own content to a 2× PNG and quits. Screenshots use the dark theme unless `--theme light` is given. It draws only the app's own views, so no Screen Recording permission is needed.

### Project layout

```
Sources/
  App/        app delegate, panel window, menu, sidebar layout
  Core/       theme and shared UI, preferences, localization (L10n.swift), demo data, shell runner
  Sections/   Schedule, System, Top Processes, Docker
  Memo/       block-based memo editor
  Terminal/   SwiftTerm integration
```

### Adding a section

1. Create a class in `Sources/Sections/` that conforms to `PanelSection` (`id`, `title`, `symbol`, `makeView()`, and optionally `makeAccessory()`).
2. Add it to `SectionRegistry.makeAll` in `Sources/Sections/Section.swift`.
3. Put any user-visible text in `Sources/Core/L10n.swift` (Korean and English).
4. Run `bash build.sh`.

Shared UI components (`card()`, `Sparkline`, `MeterBar`, `IconButton`, `ConfirmButton`, `MiniSegment`, `EmptyState`) and colors (`Palette`) are in `Sources/Core/Theme.swift`.

## License

Jaydash is released under the [MIT License](LICENSE).

It includes [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm) (MIT). See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
