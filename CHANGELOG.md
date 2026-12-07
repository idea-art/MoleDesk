# Changelog

All notable changes to MoleDesk are documented here.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [1.1.3] — 2026-12-07

### Fixed

- **"Raw Output" now opens a real window with a close button.** The old `NSAlert` had no close
  control and could not be dismissed with the keyboard. Raw output now appears in a resizable,
  scrollable window with a visible close button in the top-right corner.
- **Esc and ⌘W dismiss the raw output window**, even when the text view has focus.
- The raw output is no longer truncated to 1,800 characters; the full CLI output is available.
- Added headless checks for window assembly, close-button placement, full text, and all three
  dismissal paths (`--uitest`).

## [1.1.2] — 2026-12-02

### Fixed

- **CI and Release could not start at all.** Both workflows targeted the retired `macos-14`
  GitHub-hosted runner, so every run was cancelled within two seconds with
  `configuration 'macos-14-arm64-us-default' is not supported`. They now use `macos-15`.
- Removed the hardcoded `Xcode_16.app` selection, which no longer exists on current runners;
  workflows now use the runner's default Xcode and print the active toolchain for diagnostics.

## [1.1.1] — 2026-12-02

### Fixed

- **"Run in Terminal" could look like nothing was executed.** Three separate causes, all fixed:
  - The PTY child inherited Cocoa's signal mask, so `kill -TERM` from `mo` was blocked inside the
    shell. Mole's `uninstall` then hung forever at `Finalizing list...` while its spinner kept
    spinning, and the panel never finished. The child now resets its signal mask and dispositions
    before `execve`, exactly like a terminal does.
  - Finish detection only waited for pty EOF. `mo uninstall` disowns a metadata-refresh subprocess
    that keeps the pty open, so a command could exit while the panel still said “Running”. A
    process source on the child now ends the run as soon as the shell exits.
  - `/etc/zprofile` reorders `PATH`, putting a stale x86 Homebrew ahead of the Apple-silicon one.
    Mole's cask check calls that `brew`, which aborts with an unsupported-macOS error and removes
    nothing. The panel now prepends a working Homebrew prefix, matching what the user's own
    `.zshrc` does.

### Added

- **The command line is always visible** under the panel header, and echoed as `❯ …` in the
  transcript, so it is obvious what was handed to Mole.
- **Elapsed time** in the panel header (`Running · 12s`), plus a `no new output for Ns` hint when a
  run stops producing content.
- Three more `--terminaltest` assertions: command line placement, real exit detection with a
  lingering grandchild, and `brew` resolution.

## [1.1.0] — 2026-12-02

### Added

- **Built-in terminal panel.** "Run in Terminal" now slides a panel over the right edge of the main
  window instead of opening Terminal.app. It hosts a real PTY (colours, arrow-key menus, single-key
  prompts, `sudo`), keeps the transcript read-only, and has a close button in its top-right corner.
  Closing while a task runs asks first, then interrupts the whole process group
  (Ctrl-C → SIGHUP → SIGKILL).
- **New gate: `--terminaltest`.** Headless checks for panel geometry (inside the window, close
  button in the header, no title collision), PTY output, keyboard round-trip, exit-code
  passthrough, real `mo --help` rendering, and child reaping on interrupt.

## [1.0.0] — 2026-12-01

First public release.

### Added

- **Native macOS GUI for the Mole CLI** — seven pages: Overview, Cleanup, Disk Usage,
  Applications, Maintenance, History and Settings.
- **Read-only architecture.** Child processes are restricted to a whitelist of read-only
  argument combinations. Destructive commands are never executed in-app; they are handed to
  Mole in Terminal, which applies its own confirmations and safeguards.
- **Disk Usage treemap** with table view, drill-down, reveal-in-Finder and move-to-Trash.
- **Contract self-test** (113 assertions) available from the Settings page and via
  `--selftest`, including live read-only integration checks against the installed `mo`.
- **Localization** — English, Simplified Chinese and Traditional Chinese. New locales are
  added by dropping one JSON file into `Resources/Locales`.
- **Language picker** in Settings, plus a `--lang <code>` launch flag and a
  `MOLEDESK_LANG` environment variable for automation.
- **Delivery gate** (`Scripts/loop_test.py`) with 17 checks: build, locale consistency,
  unit tests, contract self-test, UI assembly, bilingual layout audit, fixed window size,
  per-page rendering in both locales, launch/exit stability, crash reports, idle CPU, RSS
  ceilings, memory leaks, orphan processes and zero deletion side effects.
- **Locale consistency checker** (`Scripts/check_locales.py`) — identical key sets, identical
  format placeholders, no CJK in the English pack, and `LKey` enum parity.

### Fixed

- **File-descriptor leak** — each `run()` leaked one descriptor (30 calls: 9 → 39), eventually
  making every child process spawn fail. Stdin handles and pipe write ends are now closed in
  `cleanup`, and a 30-call stability assertion guards it.
- **Crash on reading `terminationStatus` of a running process** — an Objective-C exception.
  Now returns `-1` while the process is alive.
- **Orphaned `analyze-go` processes** after exit — the whole child process tree is now
  terminated via libproc parent/child relationships, and SIGTERM/SIGINT handlers clean up.
- **TOCTOU race** in concurrent `run()` calls — the busy flag is now claimed atomically and
  released with `defer`.
- **Content drifting to the right** — `NSStackView.alignment = .width` only equalizes widths
  and does not anchor edges. Replaced with `.leading` plus explicit width constraints.
- **Window resizing itself** to fit content — `contentMinSize`/`contentMaxSize` are now pinned,
  so the window stays exactly 1120 × 740 in every locale.
- **Stale `clean-list.txt`** being read after a timeout or cancel — output validity and
  manifest mtime are now both checked.
- **JSON extraction failing on trailing log noise** — whole-document decode first, then the
  earliest opener with the largest span.
- **Path traversal via `..`** in the analyze guard — symlinks are resolved first and the
  comparison is component-aware.
- **`parseBytes` overflow crash** — non-finite and out-of-range values are now rejected.
- **Action buttons overflowing the page header** in English — trailing actions now collapse
  into a `⋯` overflow menu, measured from rendered button widths.
- **Page content overlapping the window controls** — over-tall pages scroll internally, and a
  new vertical-fit audit catches regressions.
- **`mo uninstall --list` timing out intermittently** — the command was measured taking 64s on
  this machine while the timeout was 60s, so the process was sometimes killed mid-run (rc=9 /
  rc=143). The timeout is now 180s, and the Applications page offers a **Cancel** button plus
  a hint that listing can take a minute.
- **The window resizing itself to fit content** — `contentMinSize`/`contentMaxSize` are pinned
  so the window stays exactly 1120 × 740 in every locale.

### Known Limitations

- `mo clean --dry-run` duration depends on cache size; the page shows progress and offers
  **Cancel Scan**, which terminates the whole child process tree.
- System caches requiring `sudo` are out of preview scope (upstream Mole behaviour).
- The app is ad-hoc signed and not notarized: first launch requires right-click → **Open**.

[1.0.0]: https://github.com/xileng/MoleDesk/releases/tag/v1.0.0
