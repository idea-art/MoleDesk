# Mole CLI Contract

**Measured on this machine — Mole 1.75.0 / macOS 27.2.1 / arm64**

> Collection method: every `mo <cmd> --help` and read-only command was executed individually.
> Destructive commands were only ever run with `--dry-run`. This document is the single source
> of truth for MoleDesk's adapter layer. Command output may change between Mole versions, so all
> parsers use lenient parsing with graceful degradation on missing fields.
>
> 简体中文版见 [CLI_CONTRACT.zh-CN.md](CLI_CONTRACT.zh-CN.md)。

## Installation Layout

- `mo` / `mole` → `/opt/homebrew/bin/mo` → `../Cellar/mole/1.75.0/bin/mo` → `libexec/mole` (a Bash script)
- Go binaries: `libexec/bin/status-go`, `libexec/bin/analyze-go`
- Configuration: `~/.config/mole/` (`whitelist`, `purge_paths`, `clean-list.txt`)
- Logs: `~/Library/Logs/mole/operations.log`, `deletions.log`, `mole.log`

## Command Table

| Command | Read-only | Machine-readable | Notes |
| --- | --- | --- | --- |
| `mo --version` | ✅ | text | `Mole version 1.75.0` plus system info |
| `mo --help` | ✅ | text | Command listing |
| `mo status --json` | ✅ | JSON object | One-shot system snapshot; `--watch --interval 2s` also emits NDJSON |
| `mo status --watch` | ✅ | NDJSON | **Long-running** — the GUI never uses it (saves CPU) |
| `mo analyze --json [PATH]` | ✅ | JSON object | Without PATH it is a whole-machine overview (slow); with PATH it scans one directory |
| `mo history --json --limit N` | ✅ | JSON object | `1...200`, sessions and deletion manifest |
| `mo uninstall --list` | ✅ | JSON array | Installed apps, fields below |
| `mo clean --dry-run` | ✅ | text + manifest file | Writes `~/.config/mole/clean-list.txt` |
| `mo uninstall --dry-run [APP]` | ✅ | text | Uninstall preview |
| `mo optimize --dry-run` | ✅ | text | **May exit with code 1 while output is complete** |
| `mo purge --dry-run` | ✅ | text | Project build artifacts |
| `mo installer --dry-run` | ✅ | text (TUI-styled) | Installer packages |
| `mo slim --dry-run` | ✅ | text | **Can be very slow** — must be cancellable and time-bounded |
| `mo clean` / `uninstall` / `optimize` / `purge` / `installer` / `slim` / `remove` | ❌ destructive | — | **MoleDesk never executes these directly** |

`--whitelist`, `--paths`, `--external`, `--permanent`, `touchid`, `completion` and `update` are
interactive or configuration commands; the GUI exposes them only through "Run in Terminal", which
runs them in the built-in terminal panel (a PTY hosted in the main window, not Terminal.app).

## JSON Schemas (measured fields)

### `status --json`

Top level: `collected_at, host, platform, uptime, uptime_seconds, procs, hardware, health_score,
health_score_msg, cpu, gpu, memory, disks, trash_size, trash_approx, disk_io, network,
network_history, proxy, batteries, thermal, sensors, bluetooth, top_processes,
zombie_parents, process_watch, process_alerts`

- `hardware`: `model, cpu_model, total_ram, disk_size, os_version, refresh_rate`
- `cpu`: `usage: Double, per_core: [Double], load1/load5/load15, core_count, logical_cpu, ...`
- `memory`: `used: Int64, total: Int64, available: Int64, used_percent: Double, swap_used, swap_total, cached, pressure`
- `disks`: `[{mount, device, used, total, used_percent, fstype, external, smart_status}]`
- `health_score: Int`, `health_score_msg: String`, `top_processes: [ ... ]`

Note: under sandbox or permission restrictions, stderr may contain
`status: collect failed: fork/exec /bin/ps: operation not permitted`, while the stdout JSON is
still complete → **trust stdout; treat stderr as a diagnostic hint only, never as a failure.**

### `analyze --json PATH`

```
{ scan_status, path, overview, entries: [{ scan_status, name, path, size: Int64, is_dir: Bool }],
  total_size: Int64, total_files: Int }
```

### `history --json --limit N`

```
{ logs: {operations, deletions}, limit,
  sessions: [{command, run_id, attribution, started_at, ended_at, items, size,
              operation_count, failed_tasks, actions: {removed,trashed,skipped,failed,rebuilt,other}}],
  deletions: [{timestamp, mode, status, size_kb, path}] }
```

### `uninstall --list`

```
[{ name, bundle_id, source, uninstall_name, path, size }]   // size is usually "--"
```

### `clean --dry-run` manifest — `~/.config/mole/clean-list.txt`

```
# comment lines (start with #)
=== category name ===
/absolute/path  # 54.4MB
/absolute/path  # size unknown
```

The text stdout ends with `Potential space: 1.06GB · 50 items` and
`Detailed file list: <path>`. Categories are display groupings after de-duplication; the same
path can appear under several categories, and the GUI totals the **first occurrence only**.

## Safety Rules (enforced by MoleDesk)

1. **Read-only by default.** Every scan or preview uses `--dry-run` or a read-only `--json`
   command.
2. **Destructive execution is never embedded.** The GUI only builds a command line and runs it in
   the built-in terminal panel — a real PTY in the main window, with no arguments spliced in by the
   GUI. Mole's own interactive confirmation, whitelist and Trash mechanisms still apply; the panel
   only forwards keystrokes and renders output.
3. **Move to Trash** is used only for files the user explicitly selects in Disk Usage. It goes
   through `FileManager.trashItem` (recoverable), after a second confirmation that lists the
   full paths.
4. **Uniform child process handling.** Non-interactive environment (stdin `DEVNULL`, `TERM=dumb`,
   `NO_COLOR=1`), cancellable with timeouts, stdout capped at 8 MiB, stderr collected separately.
   Cancellation escalates SIGTERM → SIGKILL and leaves no zombies.
5. **Success is not judged by exit code alone.** `optimize --dry-run` was measured exiting with
   code 1 while its output was valid. The criterion is "output parseable / contains a completion
   marker / did not time out".
6. **No automatic whole-machine scans.** Disk Usage starts from a directory the user chooses; a
   machine-wide overview requires an explicit click and gets a long timeout.
