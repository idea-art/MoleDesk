#!/usr/bin/env python3
"""语言包一致性校验。

检查四件事，任何一项失败即退出码 1：

1. **键集合一致**：所有语言包的键集合完全相同（与 en.json 对齐）。
2. **占位符一致**：同一个键在不同语言里的格式占位符（%@ / %ld / %.2f …）必须一致，
   否则 String(format:) 会写出乱码或崩溃。
3. **英文包无 CJK**：en.json 不允许出现中日韩字符——英文版一旦漏翻中文，
   界面上就会露出方框或乱码，这类问题必须在 CI 里挡住。
4. **枚举同步**：Localization.swift 里的 LKey 枚举与 en.json 的键一一对应。
   少一个键 → 拼错的键在运行时退化成裸键名；多一个键 → 死键没人用。

用法：
    python3 Scripts/check_locales.py [--json]
"""

import argparse
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
LOCALES_DIR = ROOT / "Resources" / "Locales"
LOCALIZATION_SWIFT = ROOT / "Sources" / "MoleCore" / "Localization.swift"

# String(format:) 支持的占位符：%@ / %d / %ld / %lld / %lu / %f / %.2f …
PLACEHOLDER_RE = re.compile(r"%(?:\d+\$)?[-+ #0]*(?:\d+|\*)?(?:\.\d+)?(?:hh|h|ll|l|L|z|j|t|q)?[@diouxXeEfFgGaAcCsSpn%]")
# %% 是转义的百分号，不是占位符
ESCAPED_PERCENT_RE = re.compile(r"%%")
CJK_RE = re.compile(r"[\u3400-\u4dbf\u4e00-\u9fff\uf900-\ufaff\u3040-\u30ff\uac00-\ud7af]")

REQUIRED_LOCALES = ["en", "zh-Hans", "zh-Hant"]


def load_pack(code):
    path = LOCALES_DIR / f"{code}.json"
    if not path.exists():
        return None
    try:
        with path.open(encoding="utf-8") as f:
            return json.load(f)
    except json.JSONDecodeError as e:
        raise SystemExit(f"✗ {path.name} 不是合法 JSON：{e}")


def placeholders(text):
    """提取占位符序列（去掉 %% 转义）。"""
    stripped = ESCAPED_PERCENT_RE.sub("", text)
    return PLACEHOLDER_RE.findall(stripped)


def swift_enum_keys():
    """从 Localization.swift 抽出 LKey 枚举的 rawValue。"""
    if not LOCALIZATION_SWIFT.exists():
        return None
    src = LOCALIZATION_SWIFT.read_text(encoding="utf-8")
    m = re.search(r"public enum LKey\s*:\s*String[^{]*\{(.*?)\n\}", src, re.S)
    if not m:
        return None
    body = m.group(1)
    return set(re.findall(r'=\s*"([^"]+)"', body))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--json", action="store_true", help="输出 JSON 报告")
    args = ap.parse_args()

    problems = []
    warnings = []

    # 1. 语言包存在性
    packs = {}
    for code in REQUIRED_LOCALES:
        pack = load_pack(code)
        if pack is None:
            problems.append(f"缺少语言包文件：Resources/Locales/{code}.json")
            continue
        if "strings" not in pack or not isinstance(pack["strings"], dict):
            problems.append(f"{code}.json 缺少 strings 对象")
            continue
        packs[code] = pack

    if not packs:
        _report([], [], args.json)
        return 1

    base = packs.get("en")
    if base is None:
        problems.append("en.json 是基准包，必须存在")
        _report(problems, warnings, args.json)
        return 1

    base_keys = set(base["strings"])

    # 2. 键集合一致
    for code, pack in packs.items():
        if code == "en":
            continue
        keys = set(pack["strings"])
        missing = sorted(base_keys - keys)
        extra = sorted(keys - base_keys)
        for k in missing:
            problems.append(f"{code}.json 缺少键：{k}")
        for k in extra:
            problems.append(f"{code}.json 多出键（en.json 中不存在）：{k}")

    # 3. 占位符一致
    for code, pack in packs.items():
        for key, text in pack["strings"].items():
            if key not in base["strings"]:
                continue
            want = placeholders(base["strings"][key])
            got = placeholders(text)
            if want != got:
                problems.append(
                    f"占位符不一致 {code}.json:{key} → 期望 {want}，实际 {got}"
                )

    # 4. 英文包不得含 CJK
    for key, text in base["strings"].items():
        if CJK_RE.search(text):
            problems.append(f"en.json:{key} 含中日韩字符（英文版漏翻）：{text!r}")

    # 5. 空串
    for code, pack in packs.items():
        for key, text in pack["strings"].items():
            if not isinstance(text, str) or not text.strip():
                problems.append(f"{code}.json:{key} 值为空")

    # 6. LKey 枚举同步
    enum_keys = swift_enum_keys()
    if enum_keys is None:
        warnings.append("未能从 Localization.swift 解析 LKey 枚举，跳过枚举同步检查")
    else:
        missing_enum = sorted(base_keys - enum_keys)
        extra_enum = sorted(enum_keys - base_keys)
        for k in missing_enum:
            problems.append(f"LKey 枚举缺少 case：{k}")
        for k in extra_enum:
            problems.append(f"LKey 枚举存在语言包中没有的 case：{k}")

    ok = not problems
    _report(problems, warnings, args.json, ok=ok, packs=packs, base_keys=base_keys)
    return 0 if ok else 1


def _report(problems, warnings, as_json, ok=None, packs=None, base_keys=None):
    if as_json:
        print(json.dumps({
            "passed": ok if ok is not None else not problems,
            "locales": sorted(packs.keys()) if packs else [],
            "keyCount": len(base_keys) if base_keys else 0,
            "problems": problems,
            "warnings": warnings,
        }, ensure_ascii=False, indent=2))
        return
    if problems:
        print(f"✗ 语言包校验失败：{len(problems)} 个问题")
        for p in problems:
            print(f"  - {p}")
    else:
        n = len(base_keys) if base_keys else 0
        locs = "/".join(sorted(packs.keys())) if packs else "-"
        print(f"✓ 语言包校验通过：{locs} · {n} 个键 · 键集合/占位符/枚举全部一致")
    for w in warnings:
        print(f"  ! {w}")


if __name__ == "__main__":
    sys.exit(main())
