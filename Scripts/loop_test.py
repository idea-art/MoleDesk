#!/usr/bin/env python3
"""MoleDesk 交付闸门：构建 → 单元/契约 → 布局几何 → 逐页 GUI → 启停与资源稳定性 → 安全审计。

用法：
  python3 Scripts/loop_test.py            # 完整（含真实 mo 集成，约 3 分钟）
  python3 Scripts/loop_test.py --fast     # 跳过耗时的完整集成自检

设计要点：
- 进程采样一律走 libproc（内核接口），不依赖 ps/pgrep —— 沙箱里 exec /bin/ps 会 EPERM，
  旧实现因此把整轮测试打断过。
- 每次启动失败会自愈一次：清理残留进程、启动参数文件、冒烟报告与陈旧 saved state 后重试。
- 全程只读；绝不执行 Mole 的破坏性命令，并在结束前核对操作日志里的 REMOVED 计数。
"""
import argparse
import ctypes
import json
import os
import re
import shutil
import subprocess
import sys
import time
from datetime import datetime
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
APP = ROOT / "dist" / "MoleDesk.app"
EXE = APP / "Contents" / "MacOS" / "MoleDesk"
RESULTS = ROOT / "TestResults"
SHOTS = RESULTS / "screenshots"
ARGS_FILE = Path("/tmp/moledesk_launch_args")
SMOKE = Path("/tmp/moledesk_smoke.json")
OPS_LOG = Path.home() / "Library/Logs/mole/operations.log"
CRASH_DIR = Path.home() / "Library/Logs/DiagnosticReports"
PREFS = Path.home() / "Library/Preferences/com.frank.moledesk.preferences.plist"
SAVED_STATE = Path.home() / "Library/Saved Application State/com.frank.moledesk.savedState"
PAGES = ["overview", "clean", "analyze", "apps", "maintenance", "history", "settings"]

for directory in (RESULTS, SHOTS):
    directory.mkdir(parents=True, exist_ok=True)

# ---------------------------------------------------------------- 进程采样（libproc）

_libproc = ctypes.CDLL("/usr/lib/libproc.dylib", use_errno=True)
PROC_ALL_PIDS = 1
PROC_PIDTASKINFO = 4


class _TaskInfo(ctypes.Structure):
    _fields_ = [
        ("virtual_size", ctypes.c_uint64), ("resident_size", ctypes.c_uint64),
        ("total_user", ctypes.c_uint64), ("total_system", ctypes.c_uint64),
        ("threads_user", ctypes.c_uint64), ("threads_system", ctypes.c_uint64),
        ("policy", ctypes.c_int32), ("faults", ctypes.c_int32), ("pageins", ctypes.c_int32),
        ("cow_faults", ctypes.c_int32), ("messages_sent", ctypes.c_int32),
        ("messages_received", ctypes.c_int32), ("syscalls_mach", ctypes.c_int32),
        ("syscalls_unix", ctypes.c_int32), ("csw", ctypes.c_int32),
        ("threadnum", ctypes.c_int32), ("numrunning", ctypes.c_int32), ("priority", ctypes.c_int32),
    ]


def _all_pids():
    size = 4096
    buf = (ctypes.c_int * size)()
    n = _libproc.proc_listpids(PROC_ALL_PIDS, 0, ctypes.byref(buf), ctypes.sizeof(buf))
    if n <= 0:
        return []
    return [buf[i] for i in range(n // ctypes.sizeof(ctypes.c_int)) if buf[i] > 0]


def _pid_path(pid):
    buf = ctypes.create_string_buffer(4096)
    n = _libproc.proc_pidpath(ctypes.c_int(pid), buf, ctypes.sizeof(buf))
    return buf.value.decode("utf-8", "replace") if n > 0 else ""


def pids_matching(*needles):
    return [pid for pid in _all_pids()
            if (path := _pid_path(pid)) and any(n in path for n in needles)]


_cpu_cache = {}


def sample(pid):
    """RSS 与 CPU 占用。CPU% 由两次 total_cpu 的差值除以真实经过时间得到。"""
    if not pid:
        return {"rss_kb": 0, "cpu_pct": 0.0}
    info = _TaskInfo()
    n = _libproc.proc_pidinfo(ctypes.c_int(pid), PROC_PIDTASKINFO, 0,
                              ctypes.byref(info), ctypes.sizeof(info))
    now = time.monotonic()
    if n <= 0:
        return {"rss_kb": 0, "cpu_pct": 0.0}
    cpu_ns = info.total_user + info.total_system
    prev, _cpu_cache[pid] = _cpu_cache.get(pid), (cpu_ns, now)
    pct = 0.0
    if prev and now > prev[1]:
        pct = (cpu_ns - prev[0]) / 1e9 / (now - prev[1]) * 100.0
    return {"rss_kb": int(info.resident_size // 1024), "cpu_pct": round(max(0.0, pct), 2)}


def cpu_over(pid, seconds=0.8):
    """在一个采样窗口内测平均 CPU，避免单点抖动。"""
    if not pid:
        return 0.0
    sample(pid)  # 建立基线
    time.sleep(seconds)
    return sample(pid)["cpu_pct"]


# ---------------------------------------------------------------- 外部命令


def run(cmd, timeout=200, cwd=ROOT):
    try:
        p = subprocess.run(cmd, cwd=cwd, capture_output=True, text=True, timeout=timeout)
        return p.returncode, p.stdout, p.stderr
    except subprocess.TimeoutExpired as e:
        return 124, (e.stdout or b"").decode(errors="replace"), "TIMEOUT"
    except PermissionError as e:      # 沙箱拒绝 exec，不要让它掀掉整轮测试
        return 126, "", f"EPERM {e}"
    except FileNotFoundError as e:
        return 127, "", f"ENOENT {e}"
    except OSError as e:
        return 125, "", f"OSError {e}"


def app_pids():
    return pids_matching("MoleDesk.app/Contents/MacOS/MoleDesk")


def mole_orphans():
    return pids_matching("/Cellar/mole/", "libexec/mole/bin/mo", "libexec/mole/bin/status-go",
                         "libexec/mole/bin/analyze-go")


def kill_all():
    for pid in app_pids():
        try:
            os.kill(pid, 15)
        except (ProcessLookupError, PermissionError):
            pass
    for _ in range(24):
        if not app_pids():
            return
        time.sleep(0.15)
    for pid in app_pids():
        try:
            os.kill(pid, 9)
        except (ProcessLookupError, PermissionError):
            pass
    time.sleep(0.3)


# ---------------------------------------------------------------- 状态自愈


def repair_state():
    """清理会让下次启动直接失败的陈旧状态；返回修复动作列表。"""
    actions = []
    kill_all()
    if ARGS_FILE.exists():
        ARGS_FILE.unlink(missing_ok=True)
        actions.append("removed launch-args")
    if SMOKE.exists():
        SMOKE.unlink(missing_ok=True)
        actions.append("removed stale smoke report")
    if SAVED_STATE.exists():
        shutil.rmtree(SAVED_STATE, ignore_errors=True)
        actions.append("reset saved application state")
    # 说明：不改 ~/Library/Preferences —— cfprefsd 有缓存，直接写 plist 反而可能写坏用户偏好；
    # selectedTab 非法值时 App 自己会回落到 overview，无需外部修复。
    return actions


def crash_reports_since(ts):
    if not CRASH_DIR.exists():
        return []
    found = []
    for path in CRASH_DIR.glob("MoleDesk*"):
        try:
            if path.stat().st_mtime >= ts:
                found.append(path.name)
        except OSError:
            pass
    return found


# ---------------------------------------------------------------- 启动


def window_id():
    rc, out, _ = run(["swift", "Scripts/window_id.swift", "MoleDesk"], timeout=25)
    m = re.search(r'"id"\s*:\s*(\d+)', out)
    return int(m.group(1)) if m else None


def wait_file(path, seconds=15):
    end = time.time() + seconds
    while time.time() < end:
        if path.exists() and path.stat().st_size > 0:
            return True
        time.sleep(0.25)
    return False


def launch_with(args_list, wait_smoke=True, attempts=2):
    """启动一次 GUI；失败则自愈后重试，避免一次偶发失败打断整轮回归。"""
    last_err = ""
    for attempt in range(1, attempts + 1):
        kill_all()
        SMOKE.unlink(missing_ok=True)
        ARGS_FILE.write_text(" ".join(args_list) + "\n")
        rc, out, err = run(["open", "-n", "-a", str(APP)], timeout=20, cwd=ROOT)
        last_err = err or out
        if rc == 0:
            ok = wait_file(SMOKE, 18) if wait_smoke else True
            pids = app_pids()
            if ok or not wait_smoke:
                return {"pid": pids[-1] if pids else None, "smoke": ok, "attempt": attempt}, None
        repair_state()
        time.sleep(0.5)
    pids = app_pids()
    return {"pid": pids[-1] if pids else None, "smoke": False, "attempt": attempts}, last_err


def smoke_report():
    try:
        return json.loads(SMOKE.read_text())
    except Exception:
        return {}


def wait_for_analyze(pid, seconds=150):
    """等待磁盘分析页的扫描结果就绪。

    analyze 页的 treemap 与表格都依赖 Mole 扫描完成才有内容。smoke 报告在
    启动后 1.5s 写出，此时扫描通常还在跑——直接截图只会拍到空白。
    这里轮询 smoke 报告里的 analyzeReady 标志，直到数据到位或超时。
    """
    deadline = time.time() + seconds
    while time.time() < deadline:
        time.sleep(2.0)
        if pid and not app_pids():
            return False          # 进程没了，等下去也没意义
        sm = smoke_report()
        if sm.get("analyzeReady"):
            return True
    return False


def run_memory_sweep():
    """反复进出 7 个页面，验证没有随切页累积的内存泄漏。"""
    path = RESULTS / "loop_sweep.json"
    for attempt in range(2):
        path.unlink(missing_ok=True)
        kill_all()
        ARGS_FILE.write_text(f"--sweep --out {path}\n")
        rc, _, _ = run(["open", "-n", "-a", str(APP)], timeout=20)
        if rc == 0 and wait_file(path, 45):
            break
        repair_state()
    kill_all()
    ARGS_FILE.unlink(missing_ok=True)
    try:
        data = json.loads(path.read_text())
    except Exception:
        return {"samples": [], "rounds": 0}
    samples = data.get("samples", [])
    rounds = data.get("rounds", 3)
    per_round = {}
    if samples and rounds:
        size = len(samples) // rounds
        for r in range(rounds):
            chunk = [x["rssKB"] for x in samples[r * size:(r + 1) * size]]
            if chunk:
                per_round[r + 1] = {"start": chunk[0], "peak": max(chunk), "last": chunk[-1]}
    # 第 2 轮之后仍在增长 => 泄漏；首轮增长是控件子系统首次装载，属正常。
    growth = 0
    if 2 in per_round and 3 in per_round:
        growth = per_round[3]["peak"] - per_round[2]["peak"]
    return {"rounds": rounds, "steps": len(samples), "per_round": per_round,
            "growth_kb": growth, "samples": samples}


def count_removals():
    if not OPS_LOG.exists():
        return 0
    try:
        return sum(1 for line in OPS_LOG.read_text(errors="ignore").splitlines() if " REMOVED " in line)
    except OSError:
        return 0


# ---------------------------------------------------------------- 主流程


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--fast", action="store_true")
    ap.add_argument("--slow", action="store_true",
                    help="额外执行慢契约检查（真实 clean --dry-run，本机可达数分钟）")
    ap.add_argument("--cycles", type=int, default=5)
    args = ap.parse_args()

    started = time.time()
    report = {"timestamp": datetime.now().isoformat(timespec="seconds"), "root": str(ROOT)}
    repairs = repair_state()
    report["preflight_repairs"] = repairs
    if repairs:
        print("preflight 自愈：" + "; ".join(repairs))

    # 记录运行前既有的 Mole 进程：可能是用户自己跑的 mo，也可能是上一轮遗留，
    # 不能算到本轮头上（旧实现在这里误报过 2 个孤儿）。
    mole_baseline = set(mole_orphans())
    report["preflight_mole_pids"] = sorted(mole_baseline)
    if mole_baseline:
        print(f"preflight: 已存在 {len(mole_baseline)} 个 Mole 进程，不计入本轮孤儿")

    removals_before = count_removals()
    report["safety"] = {"removals_before": removals_before}

    # 1. 构建
    rc, out, err = run(["bash", "Scripts/build.sh"], timeout=300)
    report["build"] = {"rc": rc, "ok": rc == 0, "tail": out.strip().splitlines()[-3:]}
    print(f"[1/8] build: {'OK' if rc == 0 else 'FAIL'}")

    # 1.5 语言包一致性（键集合 / 占位符 / 英文包无 CJK / LKey 枚举同步）
    rc, out, err = run(["python3", "Scripts/check_locales.py", "--json"], timeout=60)
    try:
        loc = json.loads(out)
    except Exception:
        loc = {"passed": False, "problems": [out.strip()[:400]], "keyCount": 0}
    report["locales"] = {
        "rc": rc,
        "ok": rc == 0 and loc.get("passed") is True,
        "keyCount": loc.get("keyCount", 0),
        "locales": loc.get("locales", []),
        "problems": loc.get("problems", [])[:20],
    }
    print(f"[1.5/8] locales: {'OK' if report['locales']['ok'] else 'FAIL'} "
          f"({loc.get('keyCount', 0)} keys, {'/'.join(loc.get('locales', []))})")

    # 2. XCTest
    rc, out, err = run(["swift", "test", "--disable-sandbox"], timeout=300)
    passed = rc == 0 and "Executed 6 tests, with 0 failures" in out + err
    report["unit_tests"] = {"rc": rc, "ok": passed,
                            "tail": (out + err).strip().splitlines()[-3:]}
    print(f"[2/8] unit tests: {'OK' if passed else 'FAIL'}")

    # 3. 契约自检（headless）
    selftest_out = RESULTS / "loop_selftest.json"
    # 默认不跑 clean --dry-run 慢检查：它受机器缓存规模影响（本机实测 2~5 分钟），
    # 会让回归结果不可比。需要时用 --slow 显式触发。
    selftest_args = [str(EXE), "--selftest", "--out", str(selftest_out)]
    if args.slow:
        selftest_args.append("--slow")
    rc, out, err = run(selftest_args, timeout=480)   # clean --dry-run 本机可达 120s+
    try:
        st = json.loads(selftest_out.read_text())
    except Exception:
        st = {"total": 0, "passed": 0, "failed": -1}
    report["contract_selftest"] = {"rc": rc, "total": st["total"],
                                   "passed": st["passed"], "failed": st["failed"],
                                   "ok": rc == 0 and st["failed"] == 0,
                                   "mole_version": st.get("moleVersion", "")}
    print(f"[3/8] contract selftest: {st['passed']}/{st['total']} (rc={rc})")

    # 4. UI 装配
    uitest_out = RESULTS / "loop_uitest.json"
    rc, out, err = run([str(EXE), "--uitest", "--out", str(uitest_out)], timeout=60)
    try:
        ut = json.loads(uitest_out.read_text())
    except Exception:
        ut = {"total": 0, "passed": 0, "failed": -1}
    report["ui_assembly"] = {"rc": rc, **{k: ut.get(k) for k in ("total", "passed", "failed")},
                             "ok": rc == 0 and ut.get("failed") == 0}
    print(f"[4/8] UI assembly: {ut.get('passed')}/{ut.get('total')}")

    # 5. 布局几何审计（逐页满宽/左对齐 + 窗口固定尺寸）
    # 语言维度：英文文案普遍比中文长，按钮更容易撑破页头，因此两种语言都要过审计。
    layout_results = {}
    for lang in ("zh-Hans", "en"):
        layout_out = RESULTS / f"loop_layout_{lang}.json"
        rc, out, err = run([str(EXE), "--layouttest", "--lang", lang, "--out", str(layout_out)], timeout=120)
        try:
            lay = json.loads(layout_out.read_text())
        except Exception:
            lay = {"total": 0, "passed": 0, "failed": -1, "checks": []}
        layout_results[lang] = {
            "rc": rc,
            **{k: lay.get(k) for k in ("total", "passed", "failed")},
            "ok": rc == 0 and lay.get("failed") == 0,
            "failures": [c for c in lay.get("checks", []) if not c.get("passed")],
        }
        print(f"[5/8] layout audit [{lang}]: {lay.get('passed')}/{lay.get('total')} (rc={rc})")
    report["layout_audit"] = {
        "ok": all(v["ok"] for v in layout_results.values()),
        "per_locale": layout_results,
        "passed": sum(v["passed"] for v in layout_results.values()),
        "total": sum(v["total"] for v in layout_results.values()),
        "failed": sum(v["failed"] for v in layout_results.values()),
    }

    # 5.6 内置终端面板：几何 + 真实 PTY（输出 / 输入回显 / 退出码 / 中断回收）
    term_out = RESULTS / "loop_terminal.json"
    rc, out, err = run([str(EXE), "--terminaltest", "--out", str(term_out)], timeout=150)
    try:
        term = json.loads(term_out.read_text())
    except Exception:
        term = {"total": 0, "passed": 0, "failed": -1, "checks": []}
    report["terminal"] = {
        "rc": rc,
        "ok": rc == 0 and term.get("failed") == 0,
        "total": term.get("total"), "passed": term.get("passed"), "failed": term.get("failed"),
        "failures": [c for c in term.get("checks", []) if not c.get("passed")],
    }
    print(f"[5.6/8] terminal panel: {term.get('passed')}/{term.get('total')} (rc={rc})")

    # 5.5 页面往返内存巡检（泄漏检测）
    sweep = run_memory_sweep()
    report["memory_sweep"] = {k: sweep[k] for k in ("rounds", "steps", "per_round", "growth_kb")}
    print(f"[6/8] memory sweep: rounds={sweep['rounds']} growth={sweep['growth_kb']}KB "
          f"peaks={ {k: v['peak'] for k, v in sweep['per_round'].items()} }")

    # 6. 逐页 GUI 巡检 + 截图 + 单页资源占用
    # 语言维度：中文（默认）与英文各跑一遍。英文版文案普遍比中文长，
    # 截断/溢出问题只有在英文下才暴露得出来，所以两套都要截图。
    pages = []
    for lang in ("zh-Hans", "en"):
        for page in PAGES:
            info, err = launch_with(["--smoke", "--out", str(SMOKE), "--light",
                                     "--lang", lang, "--page", page])
            pid = info["pid"] if info else None
            sm = smoke_report() if info and info["smoke"] else {}
            wid = window_id()
            shot = SHOTS / f"{lang}__{page}.png"
            captured = False
            if wid:
                # analyze 页需要等 Mole 扫描完才有内容（treemap 与表格都依赖扫描结果），
                # 其他页面在 smoke 报告写出时已完成首屏渲染，立即截图即可。
                if page == "analyze":
                    wait_for_analyze(pid, seconds=150)
                rc, _, _ = run(["screencapture", "-x", "-l", str(wid), str(shot)], timeout=30)
                captured = rc == 0 and shot.exists() and shot.stat().st_size > 1000
            rss = sample(pid)["rss_kb"] if pid else 0
            cpu = cpu_over(pid, 0.7) if pid else 0.0
            frame = str(sm.get("windowFrame", ""))
            fixed = "1120, 740" in frame
            entry = {"page": page, "lang": lang, "pid": pid, "window_id": wid,
                     "window_visible": bool(sm.get("windowVisible")),
                     "window_frame": frame, "window_fixed": fixed,
                     "root_subviews": sm.get("rootSubviews", 0),
                     "screenshot": str(shot) if captured else None,
                     "launch_attempt": info["attempt"] if info else 0,
                     "rss_kb": rss, "cpu_pct": cpu,
                     "ok": bool(sm.get("windowVisible")) and bool(sm.get("contentViewController"))
                           and captured and fixed}
            pages.append(entry)
            print(f"      {lang:8s} {page:12s} visible={entry['window_visible']} fixed={fixed} "
                  f"shot={captured} rss={rss}KB cpu={cpu}%")
    report["pages"] = pages
    print(f"[7/8] GUI pages: {sum(1 for p in pages if p['ok'])}/{len(pages)}")

    # 6.5 内置终端面板截图：浅色 / 深色各一张，演示脚本只打印不碰文件
    terminal_shots = []
    for theme in ("light", "dark"):
        launch_with(["--smoke", "--out", str(SMOKE), f"--{theme}", "--lang", "zh-Hans",
                     "--page", "clean", "--terminal-demo"])
        wid = window_id()
        shot = SHOTS / f"terminal_panel_{theme}.png"
        time.sleep(1.2)
        captured = False
        if wid:
            rc, _, _ = run(["screencapture", "-x", "-l", str(wid), str(shot)], timeout=30)
            captured = rc == 0 and shot.exists() and shot.stat().st_size > 1000
        terminal_shots.append({"theme": theme, "screenshot": str(shot) if captured else None, "ok": captured})
        print(f"      terminal drawer [{theme}] shot={captured}")
    report["terminal_screenshots"] = terminal_shots

    # 7. 启停稳定性 + 空闲资源
    cycles = []
    for i in range(args.cycles):
        info, err = launch_with(["--smoke", "--out", str(SMOKE), "--exit-after-smoke"])
        # --exit-after-smoke 会主动退出，用「报告写出」判定成功，而不是进程仍存活。
        ok = bool(info and info["smoke"])
        cycles.append({"cycle": i + 1, "launched": ok, "smoke_written": ok,
                       "attempt": info["attempt"] if info else 0})
    kill_all()
    time.sleep(0.6)
    orphan = app_pids()
    mole_left = [p for p in mole_orphans() if p not in mole_baseline]

    # 空闲 CPU：等首页数据加载完成后，用串行窗口采样；首个样本建立基线，不计入均值。
    info, err = launch_with(["--smoke", "--out", str(SMOKE), "--page", "overview"])
    pid = info["pid"] if info else None
    time.sleep(1.6)
    idle = []
    if pid:
        sample(pid)
        for _ in range(3):
            time.sleep(0.7)
            idle.append(sample(pid))
    idle_cpu = [x["cpu_pct"] for x in idle]
    idle_avg = round(sum(idle_cpu) / len(idle_cpu), 3) if idle_cpu else 0.0
    idle_rss = idle[-1]["rss_kb"] if idle else 0
    max_rss = max([x["rss_kb"] for x in idle] + [p["rss_kb"] for p in pages] + [0])
    kill_all()
    ARGS_FILE.unlink(missing_ok=True)

    crashes = crash_reports_since(started)
    removals_after = count_removals()
    report["stability"] = {
        "cycles": cycles,
        "cycle_failures": sum(1 for c in cycles if not c["launched"] or not c["smoke_written"]),
        "retried_launches": sum(1 for c in cycles if c["attempt"] > 1)
                            + sum(1 for p in pages if p["launch_attempt"] > 1),
        "app_orphans_after_kill": len(orphan),
        "mole_orphans": mole_left,
        "mole_preexisting": sorted(mole_baseline),
        "idle_cpu_samples": idle_cpu,
        "idle_cpu_avg": idle_avg,
        "idle_rss_kb": idle_rss,
        "max_rss_kb": max_rss,
        "crash_reports": crashes,
        "binary_kb": EXE.stat().st_size // 1024 if EXE.exists() else 0,
    }
    report["safety"]["removals_after"] = removals_after
    report["safety"]["new_removals"] = removals_after - removals_before
    print(f"[8/8] stability: cycle_failures={report['stability']['cycle_failures']} "
          f"idle_cpu={idle_avg}% idle_rss={idle_rss}KB max_rss={max_rss}KB "
          f"orphans={len(orphan)} mole_left={len(mole_left)} crashes={len(crashes)} "
          f"new_removals={report['safety']['new_removals']}")

    gates = {
        "build": report["build"]["ok"],
        "locales_consistent": report["locales"]["ok"],
        "unit_tests": report["unit_tests"]["ok"],
        "contract_selftest": report["contract_selftest"]["ok"],
        "ui_assembly": report["ui_assembly"]["ok"],
        "layout_aligned": report["layout_audit"]["ok"],
        "terminal_panel": report["terminal"]["ok"],
        "terminal_screenshot": all(s["ok"] for s in terminal_shots),
        "window_fixed_size": all(p["window_fixed"] for p in pages),
        "all_pages_render": all(p["ok"] for p in pages),
        "both_languages_rendered": all(
            any(p["lang"] == lang and p["ok"] for p in pages) for lang in ("zh-Hans", "en")
        ),
        "no_cycle_failures": report["stability"]["cycle_failures"] == 0,
        "no_crash_reports": len(crashes) == 0,
        "idle_cpu_below_1pct": idle_avg < 1.0,
        # 阈值依据实测：纯 AppKit 空窗口基线 76.5MB，本 App 装载全部控件子系统后
        # 常驻约 117MB、单页峰值约 124MB，留出合理余量后设 130 / 150MB。
        "idle_rss_below_130mb": idle_rss < 130_000,
        "peak_rss_below_150mb": max_rss < 150_000,
        "no_memory_leak": sweep["rounds"] >= 3 and sweep["growth_kb"] <= 8_000,
        "no_orphans": len(orphan) == 0 and not mole_left,
        "no_destructive_actions": report["safety"]["new_removals"] == 0,
    }
    report["gates"] = gates
    report["all_passed"] = all(gates.values())
    report["duration_s"] = round(time.time() - started, 1)
    out_path = RESULTS / "loop_report.json"
    out_path.write_text(json.dumps(report, ensure_ascii=False, indent=2))
    print("\n交付闸门：")
    for k, v in gates.items():
        print(f"  {'✓' if v else '✗'} {k}")
    print(f"\n{'ALL GATES PASSED' if report['all_passed'] else 'GATES FAILED'} → {out_path}")
    return 0 if report["all_passed"] else 1


if __name__ == "__main__":
    sys.exit(main())
