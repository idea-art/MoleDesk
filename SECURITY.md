# Security Policy

## Supported Versions

| Version | Supported |
|---|---|
| 1.0.x | ✅ |

## Reporting a Vulnerability

Please **do not open a public issue** for security problems.

Report privately via GitHub's security advisory form:
**Security → Report a vulnerability** on the repository page.

Include:

- Description of the issue and its impact
- Steps to reproduce
- Affected MoleDesk version and macOS version
- `mo --version` output, if relevant

You can expect an acknowledgement within a few days. Please give the maintainers reasonable
time to release a fix before any public disclosure.

## Security Model

MoleDesk is a GUI around the [Mole](https://github.com/tw93/Mole) CLI. Because it reads and
presents disk usage information, it touches paths that users consider sensitive. The design
below is what keeps that exposure bounded.

### 1. Read-only by construction

MoleDesk **cannot execute a destructive command**. This is enforced in the process layer
(`MoleSafety.isReadOnly` / `validateReadOnly`), not by a UI warning that could be bypassed
by a future change.

Only these argument combinations are permitted:

```
--version
--help
clean --help
status --json
history --json --limit <n>
analyze --json
analyze --json <path>
uninstall --list
uninstall --dry-run <name>
clean --dry-run
optimize --dry-run
purge --dry-run
installer --dry-run
slim --dry-run
```

Everything else — `clean` without `--dry-run`, `uninstall` without `--dry-run`, `remove`,
`update`, `touchid`, `--permanent`, `--watch`, argument-count manipulation, embedded shell
metacharacters — is rejected before the process is spawned. The self-test asserts this for
every known destructive form.

### 2. Path analysis is guarded

Before `analyze` runs on a path, MoleDesk:

1. Resolves symlinks (`resolvingSymlinksInPath`), so a symlink cannot launder a forbidden path.
2. Compares the result component-aware, so `..` traversal cannot escape the allowed prefixes.
3. Rejects system locations: `/`, `/System`, `/Library`, `/usr`, `/private/etc`.
4. Allows user locations including `/var/folders` and external `/Volumes/*` volumes.

### 3. Destructive actions are handed off, not performed

"Run in Terminal" copies a command line to Terminal and does nothing else. Mole then applies
its own per-item confirmation, whitelist, running-application protection and Trash mechanism.
The user sees Mole's own confirmation UI before anything is removed.

The one exception is moving an item to the Trash from the Disk Usage page. That is done
directly by MoleDesk, through `FileManager.trashItem` (recoverable, not a hard delete), after
a confirmation alert that lists the affected paths.

### 4. Bounded child processes

- stdin is closed immediately, so a TUI menu cannot block the app.
- stdout/stderr are capped at 8 MB.
- Every command has a timeout; `clean --dry-run` gets 600 s because it can legitimately take
  minutes on large caches, everything else 60–240 s.
- On timeout the whole process tree is signalled: SIGTERM first, then SIGKILL.
- On app exit (including SIGTERM/SIGINT) the process tree is terminated recursively via
  libproc parent/child relationships, so no `analyze-go` orphans survive.

### 5. Shell quoting

Command lines handed to Terminal are single-quoted with proper `'\''` escaping. The self-test
asserts that a value containing `; rm -rf /` cannot produce a bare semicolon in the final
command line.

## Known Non-Issues

- **MoleDesk shows file paths.** That is the product. Paths are read from the local disk via
  `mo analyze`, never transmitted anywhere. MoleDesk has **no network code at all** — no
  analytics, no telemetry, no update check, no remote fonts.
- **The app is not notarized.** It is ad-hoc signed. Gatekeeper will require an explicit
  user action on first launch. This is a distribution limitation, not a vulnerability.

## Hardening History

Defects found and fixed during development are listed in [CHANGELOG.md](CHANGELOG.md) under
**Fixed** — including a file-descriptor leak, an Objective-C exception on process status
reads, orphan process survival, a TOCTOU race in concurrent runs, a path-traversal bypass, a
buffer-overflow crash in size parsing, and stale-manifest reads after timeouts.
