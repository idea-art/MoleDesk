# Mole CLI 接口契约（本机实测 · Mole 1.75.0 / macOS 27.2.1 arm64）

> 采集方式：逐条执行 `mo <cmd> --help` 与只读命令；所有破坏性命令仅以 `--dry-run` 运行。
> 这是 MoleDesk 适配层的唯一事实来源。命令输出随版本可能变化，解析器一律做「宽松解析 + 缺失字段降级」。

## 安装位置

- `mo` / `mole` → `/opt/homebrew/bin/mo` → `../Cellar/mole/1.75.0/bin/mo` → `libexec/mole`（Bash 脚本）
- Go 二进制：`libexec/bin/status-go`、`libexec/bin/analyze-go`
- 配置：`~/.config/mole/`（`whitelist`、`purge_paths`、`clean-list.txt`）
- 日志：`~/Library/Logs/mole/operations.log`、`deletions.log`、`mole.log`

## 命令表

| 命令 | 只读 | 机器可读 | 说明 |
| --- | --- | --- | --- |
| `mo --version` | ✅ | 文本 | `Mole version 1.75.0` + 系统信息 |
| `mo --help` | ✅ | 文本 | 命令清单 |
| `mo status --json` | ✅ | JSON 对象 | 一次系统快照；另有 `--watch --interval 2s` NDJSON |
| `mo status --watch` | ✅ | NDJSON | **常驻**，GUI 不使用（省 CPU） |
| `mo analyze --json [PATH]` | ✅ | JSON 对象 | 不带 PATH 为整机概览（慢），带 PATH 为单目录 |
| `mo history --json --limit N` | ✅ | JSON 对象 | `1...200`，默认会话/删除记录 |
| `mo uninstall --list` | ✅ | JSON 数组 | 已安装 App，字段见下 |
| `mo clean --dry-run` | ✅ | 文本 + 清单文件 | 写 `~/.config/mole/clean-list.txt` |
| `mo uninstall --dry-run [APP]` | ✅ | 文本 | 预览卸载 |
| `mo optimize --dry-run` | ✅ | 文本 | **返回码可能为 1 但输出完整** |
| `mo purge --dry-run` | ✅ | 文本 | 项目构建产物 |
| `mo installer --dry-run` | ✅ | 文本（TUI 风格） | 安装包 |
| `mo slim --dry-run` | ✅ | 文本 | **可能很慢**，必须可超时取消 |
| `mo clean` / `uninstall` / `optimize` / `purge` / `installer` / `slim` / `remove` | ❌ 破坏性 | — | **MoleDesk 绝不直接执行** |

`--whitelist`、`--paths`、`--external`、`--permanent`、`touchid`、`completion`、`update` 等为交互/配置命令，GUI 仅在「在终端打开」中暴露。

## JSON Schema（实测字段）

### `status --json`
顶层：`collected_at, host, platform, uptime, uptime_seconds, procs, hardware, health_score,
health_score_msg, cpu, gpu, memory, disks, trash_size, trash_approx, disk_io, network,
network_history, proxy, batteries, thermal, sensors, bluetooth, top_processes,
zombie_parents, process_watch, process_alerts`

- `hardware`: `model, cpu_model, total_ram, disk_size, os_version, refresh_rate`
- `cpu`: `usage: Double, per_core: [Double], load1/load5/load15, core_count, logical_cpu, ...`
- `memory`: `used: Int64, total: Int64, available: Int64, used_percent: Double, swap_used, swap_total, cached, pressure`
- `disks`: `[{mount, device, used, total, used_percent, fstype, external, smart_status}]`
- `health_score: Int`, `health_score_msg: String`, `top_processes: [ ... ]`

注意：沙箱/权限受限时 stderr 可能出现 `status: collect failed: fork/exec /bin/ps: operation not permitted`，
但 stdout JSON 仍完整 → **以 stdout 为准，stderr 仅作诊断提示，不判失败**。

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
[{ name, bundle_id, source, uninstall_name, path, size }]   // size 常为 "--"
```

### `clean --dry-run` 清单文件 `~/.config/mole/clean-list.txt`
```
# 注释行（以 # 开头）
=== 分类名 ===
/absolute/path  # 54.4MB
/absolute/path  # size unknown
```
文本 stdout 末尾含 `Potential space: 1.06GB · 50 items` 与 `Detailed file list: <path>`。
分类是去重后的展示分组；同一路径可能出现在多个分类，GUI 按「首次出现」去重计总。

## 安全约定（MoleDesk 强制）

1. 默认只读：任何扫描/预览都带 `--dry-run` 或使用 `--json` 只读命令。
2. 破坏性执行不内嵌：GUI 只按固定参数生成命令行，并在主窗口右侧的内置终端面板（真实 PTY）里运行；GUI 不拼接任何额外参数，仍由 Mole 自身的交互确认/白名单/Trash 机制兜底。
3. 「移到废纸篓」仅用于磁盘分析里用户明确选中的文件，走 `FileManager.trashItem`（可恢复），事前二次确认并列出完整路径。
4. 子进程统一：非交互环境（stdin DEVNULL、`TERM=dumb`、`NO_COLOR=1`）、超时可取消、stdout 上限 8 MiB、stderr 单独收集；取消先 SIGTERM 再 SIGKILL，不留僵尸。
5. 判定成功不只看 exit code：`optimize --dry-run` 实测 rc=1 但内容有效；以「输出可解析 / 含完成标记 / 未超时」为准。
6. 不自动扫描整机：磁盘分析默认要求用户选择目录；整机概览需显式点击并给长超时。

---

> 英文版见 [CLI_CONTRACT.md](CLI_CONTRACT.md)。
