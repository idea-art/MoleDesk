<div align="center">

# MoleDesk

**A native macOS desktop companion for [Mole](https://github.com/tw93/Mole) (`mo`).**

Read-only visualizations, native AppKit UI, zero WebView.

[![macOS](https://img.shields.io/badge/macOS-14%2B-000000?style=flat-square&logo=apple&logoColor=white)](https://www.apple.com/macos/)
[![Swift](https://img.shields.io/badge/Swift-5.9-F05138?style=flat-square&logo=swift&logoColor=white)](https://swift.org/)
[![License](https://img.shields.io/badge/license-MIT-2ea44f?style=flat-square)](LICENSE)
[![Localization](https://img.shields.io/badge/i18n-en%20%7C%20zh--Hans%20%7C%20zh--Hant-0071bc?style=flat-square)](Resources/Locales)

[English](README.md) · [简体中文](README.zh-CN.md) · [繁體中文](README.zh-TW.md)

</div>

---

MoleDesk is a **GUI shell around the Mole CLI**. It never reimplements file deletion — it reads
Mole's own read-only output and presents it as a native macOS app.

- **Pure Swift + AppKit.** No WebView, no Electron, no third-party dependencies. The main binary
  is under 1 MB and links only 22 system libraries.
- **Read-only by construction.** MoleDesk cannot execute a destructive command — this is enforced
  in the process layer, not by a UI hint. Destructive actions are handed back to Mole inside a
  built-in terminal panel, which then applies its own per-item confirmation, whitelist,
  running-app protection and Trash mechanism.
- **Built-in terminal, no extra windows.** "Run in Terminal" slides a panel over the right edge of
  the main window instead of launching Terminal.app. It hosts a real PTY, so colour output, arrow-key
  menus, single-key prompts and `sudo` passwords all work; a close button sits in the panel's
  top-right corner and interrupts the process group when a task is still running. The exact command
  line stays visible under the header, the header shows elapsed time, and the run is marked finished
  when the shell exits — not when the pty finally closes.
- **Localized.** English, Simplified Chinese and Traditional Chinese ship in the box. Adding a
  language means dropping one JSON file — no Swift changes.
- **Quiet.** No background polling, no timers, no resident threads. Idle CPU measures 0.0%.

![Built-in terminal panel](TestResults/screenshots/terminal_panel_en.png)

![Overview page](TestResults/screenshots/en__overview.png)

---

## Requirements

| | |
|---|---|
| macOS | 14.0 or later |
| Toolchain | Xcode Command Line Tools (Swift 5.9+) |
| Dependency | [Mole](https://github.com/tw93/Mole) CLI (`mo`), v1.75 or later |

```bash
brew install mole     # skip if already installed
```

## Quick Start

```bash
git clone https://github.com/xileng/MoleDesk.git
cd MoleDesk
./Scripts/build.sh         # build → dist/MoleDesk.app
open dist/MoleDesk.app     # launch
```

MoleDesk auto-detects `mo` in `/opt/homebrew/bin` and on `PATH`. If you keep the binary
somewhere else, point it at the file in **Settings → Mole Binary**.

> The app is ad-hoc signed, not notarized. On first launch, right-click the app and choose
> **Open**, or allow it under **System Settings → Privacy & Security**.

## Features

| Page | What it does | Data source |
|---|---|---|
| **Overview** | Disk / health / memory / CPU cards, startup disk usage, machine info, top processes | `mo status --json` |
| **Cleanup** | Itemized list of reclaimable files by category, selection, reclaimable total, command copy | `mo clean --dry-run` + `~/.config/mole/clean-list.txt` |
| **Disk Usage** | Native treemap + table, drill-down, reveal in Finder, move to Trash | `mo analyze --json` |
| **Applications** | Search and filter installed apps, preview uninstall impact | `mo uninstall --list`, `mo uninstall --dry-run` |
| **Maintenance** | Read-only previews for optimize / build artifacts / installers / app slimming | `mo optimize\|purge\|installer\|slim --dry-run` |
| **History** | Mole's own session log and deletion manifest | `mo history --json` |
| **Settings** | `mo` path, default analysis folder, language, contract self-test | Local preferences + built-in self-test |

## Safety Model

MoleDesk **never executes a destructive command**. This is an architectural constraint, not a
warning label:

- **Whitelisted arguments only.** Child processes may run a fixed set of read-only argument
  combinations (`status`/`analyze`/`history --json`, the various `--dry-run` probes, `--help`).
  Argument count, order and paths are all validated; malformed input cannot walk the validator
  out of bounds.
- **Path analysis is guarded.** `analyze` resolves symlinks *before* deciding: `/`, `/System`,
  `/Library`, `/usr` and `/private/etc` are rejected, while `/var/folders` and external
  `/Volumes/*` remain allowed.
- **"Run in Terminal" is a handoff, not an execution.** The command line is started in the
  built-in terminal panel (a real PTY inside the main window) and Mole completes the work with its
  own confirmations and safeguards. The panel never edits the transcript, and closing it while a
  task runs asks first, then sends Ctrl-C → SIGHUP → SIGKILL to the whole process group.
- **Deletion goes to the Trash.** Only via the macOS Trash, only after a second confirmation that
  lists the affected paths.
- **Bounded child processes.** stdin is closed immediately (no hanging TUI menu), output is capped
  at 8 MB, and timeouts escalate from SIGTERM to SIGKILL across the whole process tree.

## Localization

Three locales ship in the box: **English**, **简体中文**, **繁體中文**. Pick one in
**Settings → Language**, or force it per-launch:

```bash
MoleDesk.app/Contents/MacOS/MoleDesk --lang en
```

Adding a language takes one file:

```bash
cp Resources/Locales/en.json Resources/Locales/fr.json
# edit "code", "name", "nativeName" and the strings
```

`Scripts/check_locales.py` enforces that every locale has the identical key set, identical format
placeholders, and that the English pack contains no CJK characters (a missed translation would
otherwise show up as tofu boxes in the UI). The script runs as a release gate.

### Internationalization notes

English strings are routinely longer than their Chinese counterparts. Two layout mechanisms exist
specifically because of this:

- **Header overflow menu.** When the page actions do not fit, the trailing actions collapse into a
  `⋯` overflow menu instead of spilling past the content edge. The cutoff is measured from real
  rendered button widths, never from character counts.
- **Scrollable page bodies.** Pages whose content exceeds the window height scroll internally, so
  the page header never collides with the window controls.

## Window & Layout

| Property | Value |
|---|---|
| Window | Fixed **1120 × 740**, not resizable (`minSize == maxSize`, no `.resizable`, no frame autosave) |
| Content area | 907 × 740 (1120 − 212 sidebar − 1 divider) |
| Margins | 28 left/right, 22 top, 20 bottom |
| Alignment | Every top-level page view is explicitly constrained to "full width + leading" |
| Card spacing | 12–14 vertical, 12 horizontal grid |

> **On the `.width` alignment trap:** AppKit's `NSStackView.alignment = .width` only makes
> subviews *equally wide*; it does **not** anchor them to the content edges. With it, `bodyView`
> shrinks to its intrinsic width and drifts to the right (measured: x drifts from 28 to 643, and
> the further the window is stretched, the worse it gets). MoleDesk uses `.leading` plus an
> explicit `widthAnchor == stack.widthAnchor` instead.

## Testing & Release Gates

```bash
swift test --disable-sandbox                                  # 6 XCTest suites
python3 Scripts/check_locales.py                             # locale consistency
dist/MoleDesk.app/Contents/MacOS/MoleDesk --selftest         # contract self-test (incl. live read-only mo calls)
dist/MoleDesk.app/Contents/MacOS/MoleDesk --uitest           # view assembly
dist/MoleDesk.app/Contents/MacOS/MoleDesk --layouttest       # per-page geometry assertions
dist/MoleDesk.app/Contents/MacOS/MoleDesk --sweep            # page round-trip memory probe
python3 Scripts/loop_test.py                                 # full 8-step gate (--slow adds the slow contract check)
```

The gate covers: build, unit tests, locale consistency, contract self-test, UI assembly, layout
alignment **in both locales**, fixed window size, memory leaks, per-page rendering, launch/exit
stability, crash reports, idle CPU, RSS ceilings, orphan processes and zero deletion side effects.

```bash
python3 Scripts/loop_test.py --cycles 10   # longer soak
```

## Measured Performance

Apple M5 / 16 GB / macOS 27.2.1:

| Metric | Measured |
|---|---|
| Main binary | ~940 KB, 22 system libraries (no WebView) |
| Idle CPU | **0.0%** — no resident threads, no timers, no polling |
| Idle RSS | ~110 MB (a bare AppKit window is 76.5 MB; the rest is tables, search fields, TextKit) |
| Single-page peak RSS | ~140 MB |
| 3-round page round trip | growth **within noise** (≤1 MB, no leak) |
| Orphan processes on exit | 0 — SIGTERM/SIGINT recursively terminate the Mole process tree |
| Launch/exit cycles | 5/5 successful, 0 failures |

## Known Limits

- `mo clean --dry-run` duration depends on cache size (this machine has occasionally exceeded five
  minutes while counting "App caches"). The page shows progress and offers **Cancel Scan**;
  cancelling terminates the entire child process tree.
- System caches that require `sudo` are out of preview scope (upstream Mole behaviour).
- Not notarized. First launch requires right-click → **Open**.

## Project Layout

```
MoleDesk/
├── Package.swift
├── Sources/
│   ├── MoleCore/          # CLI contract, parsers, safety rules, localization
│   └── MoleDesk/          # AppKit UI
├── Resources/
│   ├── Locales/           # en.json / zh-Hans.json / zh-Hant.json
│   └── Info.plist
├── Scripts/
│   ├── build.sh           # release build → .app bundle → ad-hoc sign
│   ├── check_locales.py   # locale consistency gate
│   ├── loop_test.py       # full delivery gate
│   └── make_icon.swift
├── Tests/MoleCoreTests/
└── docs/CLI_CONTRACT.md
```

`MoleCore` holds everything testable without a UI: the read-only whitelist, path guards, JSON
parsers and the localization runtime. `MoleDesk` is the AppKit layer.

## Documentation

- [`docs/CLI_CONTRACT.md`](docs/CLI_CONTRACT.md) — the exact Mole CLI surface MoleDesk depends on (中文版：[CLI_CONTRACT.zh-CN.md](docs/CLI_CONTRACT.zh-CN.md))
- [`CONTRIBUTING.md`](CONTRIBUTING.md) — development workflow and gate requirements
- [`SECURITY.md`](SECURITY.md) — security model and reporting
- [`CHANGELOG.md`](CHANGELOG.md) — release history

## License

MIT — see [LICENSE](LICENSE).

Mole itself is a separate project by [tw93](https://github.com/tw93), licensed GPL-3.0.
MoleDesk is an independent GUI companion and does not embed or link Mole's code; it invokes the
installed `mo` binary as an external process.

## Credits

- [Mole](https://github.com/tw93/Mole) by tw93 — the CLI this app is built around
- [MangoDisk](https://github.com/stanghong/mangodisk) — the visual reference for the file-usage views
