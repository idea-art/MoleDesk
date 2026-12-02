# Contributing to MoleDesk

Thanks for taking the time to contribute. This document covers the workflow, the rules the
project holds itself to, and what a good pull request looks like.

## Ground Rules

MoleDesk is a **read-only** GUI around the [Mole](https://github.com/tw93/Mole) CLI. Two
properties are non-negotiable and are enforced by the delivery gate, not by review:

1. **MoleDesk never executes a destructive command.** If your change would let a `mo` command
   that deletes, purges or uninstalls anything run inside the app, it will be rejected.
   Destructive actions are handed back to Mole inside the built-in terminal panel.
2. **MoleDesk never reimplements Mole's logic.** Read Mole's output, parse it, present it.
   Do not reimplement cleanup heuristics in Swift.

If either rule is violated, the gate fails and the change does not land.

## Development Setup

```bash
brew install mole
git clone https://github.com/xileng/MoleDesk.git
cd MoleDesk
./Scripts/build.sh
open dist/MoleDesk.app
```

Requirements: macOS 14+, Xcode Command Line Tools (Swift 5.9+), and `mo` on `PATH`.

## Architecture

```
Sources/
├── MoleCore/   # Pure logic. No AppKit. Fully unit-testable.
│   ├── MoleCLI.swift        # Command enums, read-only whitelist, path guards
│   ├── ProcessRunner.swift  # Process spawning, timeouts, process-tree termination
│   ├── Parsers.swift        # JSON / clean-list / status / analyze / history parsers
│   ├── Models.swift         # Domain types
│   ├── Formatters.swift     # Byte/percent formatting, ANSI stripping
│   ├── Localization.swift   # L10n runtime, LKey enum
│   └── SelfTest.swift       # Contract assertions (shared by XCTest and --selftest)
└── MoleDesk/   # AppKit layer.
    ├── App.swift            # Entry point, menu, headless modes
    ├── MainWindow.swift     # Fixed-size window + sidebar
    ├── PageKit.swift        # Base page: header, overflow menu, task scheduling
    ├── Pages.swift          # Overview, Cleanup, Disk Usage
    ├── Pages2.swift         # Applications, Maintenance, History, Settings
    ├── LayoutAudit.swift    # Headless geometry assertions
    └── Theme.swift          # Design system
```

**Keep `MoleCore` free of AppKit.** Everything that can be tested headlessly belongs there.
The `--selftest`, `--uitest`, `--layouttest` and `--sweep` flags all run without a window server.

## Before You Open a Pull Request

Run the full gate:

```bash
python3 Scripts/loop_test.py
```

All 17 checks must pass. The gate is the project's definition of "done" — a change that
breaks any of it is not ready.

For a longer soak before submitting:

```bash
python3 Scripts/loop_test.py --cycles 10
```

### Common failures and what they mean

| Gate | Meaning |
|---|---|
| `locales_consistent` | A locale key set, placeholder, or `LKey` enum entry drifted. Run `python3 Scripts/check_locales.py` for details. |
| `layout_aligned` | A page's top-level views are no longer full-width + leading, or the content overflows vertically. The failure detail names the page and the pixel delta. |
| `contract_selftest` | The installed `mo` changed its output format, or a safety rule regressed. |
| `no_memory_leak` | Switching pages accumulated memory across the 3-round sweep. |
| `no_destructive_actions` | Something in the app actually deleted files. This must never happen. |

## Adding a Locale

```bash
cp Resources/Locales/en.json Resources/Locales/fr.json
```

Edit `code`, `name`, `nativeName` and the strings. Then:

```bash
python3 Scripts/check_locales.py
```

Requirements the checker enforces:

- The key set must exactly match `en.json`.
- Format placeholders (`%@`, `%ld`, `%.2f`, …) must match the English string, key for key.
- The English pack must contain no CJK characters.
- Every key must have a matching `case` in the `LKey` enum in `Localization.swift`.

Do not add hardcoded user-visible strings to Swift code. Everything goes through `L10n.t` /
`L10n.f` with a `LKey`.

## Adding a Page

1. Add a case to `PageID` in `PageKit.swift`, with `title`, `symbol`, `group`, `subtitle`.
2. Add the corresponding `LKey` entries and strings to all three locale packs.
3. Implement the page as a `BasePage` subclass.
4. Register it in `PageID.makeController()`.
5. Add the new keys to `LKey` in `Localization.swift`.

The layout audit automatically covers new pages, so a misaligned page fails the gate.

## Localization-Specific Pitfalls

These are real bugs that have already shipped and been fixed. Please do not reintroduce them.

- **`NSStackView.alignment = .width` does not anchor edges.** It only makes subviews equally
  wide. Use `.leading` plus an explicit `widthAnchor == stack.widthAnchor`.
- **English text is longer than Chinese.** Never size a container from character counts;
  measure rendered widths. Page actions that do not fit must collapse into the `⋯` overflow
  menu rather than spilling out of the header.
- **Tall pages must scroll.** If content exceeds the window height, the page body scrolls
  internally so the header never collides with the window controls. The vertical-fit audit
  catches regressions.

## Commit Style

Short, imperative subject lines, scoped where useful:

```
fix: collapse overflowing header actions into the overflow menu
feat: add per-page vertical fit audit
docs: document the read-only whitelist contract
```

## Reporting Bugs

Open an issue with:

- macOS version, Swift version, `mo --version` output
- Which page, and what you did
- What you expected vs. what happened
- The relevant part of `TestResults/loop_report.json` if the gate reproduced it

For anything security-sensitive, follow [SECURITY.md](SECURITY.md) instead of opening a
public issue.

## License

By contributing you agree that your contributions are licensed under the MIT License.
