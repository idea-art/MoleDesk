<div align="center">

# MoleDesk

**[Mole](https://github.com/tw93/Mole)（`mo`）的原生 macOS 图形界面。**

只读可视化 + 原生 AppKit，零 WebView。

[![macOS](https://img.shields.io/badge/macOS-14%2B-000000?style=flat-square&logo=apple&logoColor=white)](https://www.apple.com/macos/)
[![Swift](https://img.shields.io/badge/Swift-5.9-F05138?style=flat-square&logo=swift&logoColor=white)](https://swift.org/)
[![License](https://img.shields.io/badge/license-MIT-2ea44f?style=flat-square)](LICENSE)
[![Localization](https://img.shields.io/badge/i18n-en%20%7C%20zh--Hans%20%7C%20zh--Hant-0071bc?style=flat-square)](Resources/Locales)

[English](README.md) · [简体中文](README.zh-CN.md) · [繁體中文](README.zh-TW.md)

</div>

---

MoleDesk 是 **Mole CLI 的图形外壳**。它不重新实现任何删除逻辑，只读取 Mole 自身的只读输出，
并以原生 macOS 应用的形式呈现：

- **纯 Swift + AppKit。** 无 WebView、无 Electron、无第三方依赖，主二进制约 940 KB，
  只链接 22 个系统库。
- **架构级只读。** MoleDesk 无法执行破坏性命令——这是进程层的硬约束，不是界面提示。
  破坏性动作一律交回内置终端面板，由 Mole 用它自己的逐项确认、白名单、运行中应用保护与
  废纸篓机制完成。
- **内置终端，不再弹新窗口。** 「在终端执行」会在主窗口右侧滑出终端面板，而不是打开
  Terminal.app。面板里是真正的 PTY：彩色输出、方向键菜单、单键确认、sudo 密码都能用；
  右上角有关闭按钮，任务仍在运行时关闭会先确认，再中断整个进程组。页头下方常驻显示本次
  执行的命令行，页头显示已运行时长；命令的结束以 shell 退出为准，不等 pty 关闭。
- **多语言。** 内置英文、简体中文、繁体中文。新增语言只需丢一个 JSON 文件，不改一行 Swift。
- **安静。** 无后台轮询、无定时器、无常驻线程，空闲 CPU 实测 0.0%。

![内置终端面板](TestResults/screenshots/terminal_panel_en.png)

![概览页](TestResults/screenshots/zh-Hans__overview.png)

---

## 环境要求

| | |
|---|---|
| macOS | 14.0 及以上 |
| 工具链 | Xcode Command Line Tools（Swift 5.9+） |
| 依赖 | [Mole](https://github.com/tw93/Mole) CLI（`mo`）v1.75 及以上 |

```bash
brew install mole     # 已安装可跳过
```

## 快速开始

```bash
git clone https://github.com/xileng/MoleDesk.git
cd MoleDesk
./Scripts/build.sh         # 构建 → dist/MoleDesk.app
open dist/MoleDesk.app     # 启动
```

MoleDesk 会自动在 `/opt/homebrew/bin` 和 `PATH` 中探测 `mo`。若二进制放在别处，
到 **设置 → Mole 可执行文件** 手动指定。

> 应用只做了 ad-hoc 签名，未公证。首次打开需右键选择「打开」，或在
> **系统设置 → 隐私与安全性** 中放行。

## 功能

| 页面 | 能力 | 数据来源 |
|---|---|---|
| **概览** | 磁盘 / 健康分 / 内存 / CPU 四张指标卡、启动磁盘占用、本机信息、占用靠前的进程 | `mo status --json` |
| **清理预览** | 按分类逐项列出可清理项、勾选、合计可释放空间、复制命令 | `mo clean --dry-run` + `~/.config/mole/clean-list.txt` |
| **磁盘分析** | 原生 treemap + 表格、下钻、在 Finder 显示、移到废纸篓 | `mo analyze --json` |
| **应用卸载** | 搜索 / 过滤已安装应用、预览卸载影响面 | `mo uninstall --list`、`mo uninstall --dry-run` |
| **维护工具** | 系统优化 / 构建产物 / 安装包 / 应用瘦身的只读预览 | `mo optimize\|purge\|installer\|slim --dry-run` |
| **操作记录** | Mole 自身的会话记录与删除明细 | `mo history --json` |
| **设置** | 指定 `mo` 路径、默认分析目录、语言、契约自检 | 本地偏好 + 内置自检 |

## 安全模型

MoleDesk **从不执行破坏性命令**，这是架构级约束而非警告标签：

- **白名单参数。** 子进程只允许固定集合的只读参数组合（`status`/`analyze`/`history --json`、
  各类 `--dry-run`、`--help`）。参数个数、顺序、路径全部校验，畸形输入不会让校验器自己越界。
- **路径防护。** `analyze` 会先解析符号链接再判断：拒绝 `/`、`/System`、`/Library`、`/usr`、
  `/private/etc` 等系统路径，但允许 `/var/folders` 这类临时目录与 `/Volumes/*` 外接卷。
- **「在终端执行」是移交，不是执行。** 命令行在主窗口右侧的内置终端面板里启动（真实 PTY），
  由 Mole 用它自己的确认与安全机制完成操作。面板不允许本地编辑输出；任务未结束时关闭会先
  确认，再按 Ctrl-C → SIGHUP → SIGKILL 收掉整个进程组。
- **删除只走废纸篓。** 且执行前二次确认并列出受影响路径。
- **子进程有界。** stdin 立即 EOF（不会停在 TUI 菜单）、输出上限 8 MB、
  超时先 SIGTERM 后 SIGKILL，且作用于整棵进程树。

## 多语言

内置 **English**、**简体中文**、**繁體中文** 三种语言。在
**设置 → 语言** 中切换，或按次启动指定：

```bash
MoleDesk.app/Contents/MacOS/MoleDesk --lang en
```

新增语言只需一个文件：

```bash
cp Resources/Locales/en.json Resources/Locales/fr.json
# 再改 "code"、"name"、"nativeName" 与各条文案
```

`Scripts/check_locales.py` 强制校验：各语言键集合完全一致、格式占位符一致、
英文包不含中日韩字符（漏翻会在界面上露出方框）。该脚本是交付闸门之一。

### 国际化适配说明

英文文案普遍比中文长，因此专门做了两处布局机制：

- **页头溢出菜单。** 页头动作放不下时，末尾几个动作收进「⋯」溢出菜单，而不是溢出内容区。
  判定用的是按钮的真实排版宽度，不是字符数。
- **页面内容可滚动。** 内容超出窗口高度的页面内部滚动，页头永远不会被挤到压住窗口控件。

## 窗口与布局规范

| 项 | 值 |
|---|---|
| 窗口 | 固定 **1120 × 740**，不可缩放（`minSize == maxSize`，无 `.resizable`，取消 frame autosave） |
| 内容区 | 907 × 740（1120 − 侧边栏 212 − 分隔线 1） |
| 页边距 | 左右各 28，顶部 22，底部 20 |
| 对齐 | 所有页面一级视图显式约束为「满宽 + 左对齐」 |
| 卡片间距 | 纵向 12–14，网格横向 12 |

> **关于 `.width` 对齐的坑：** AppKit 的 `NSStackView.alignment = .width` 只让子视图「等宽」，
> **不锚定左右边缘**。用它时 `bodyView` 会按 intrinsic 宽度缩到内容区右侧（实测 x 从 28 漂到 643，
> 窗口越宽漂得越多）。现在改为 `.leading` + 显式 `widthAnchor == stack.widthAnchor`。

## 测试与交付闸门

```bash
swift test --disable-sandbox                                  # 6 个 XCTest
python3 Scripts/check_locales.py                             # 语言包一致性
dist/MoleDesk.app/Contents/MacOS/MoleDesk --selftest         # 契约自检（含真实 mo 只读集成）
dist/MoleDesk.app/Contents/MacOS/MoleDesk --uitest           # 视图装配
dist/MoleDesk.app/Contents/MacOS/MoleDesk --layouttest       # 逐页几何断言
dist/MoleDesk.app/Contents/MacOS/MoleDesk --sweep            # 页面往返内存
python3 Scripts/loop_test.py                                 # 8 步完整闸门（--slow 触发慢契约检查）
```

闸门包含：构建、单测、语言包一致性、契约自检、UI 装配、**双语**布局对齐、窗口固定尺寸、
内存泄漏、逐页渲染、启停稳定性、崩溃报告、空闲 CPU、RSS 上限、孤儿进程、零删除副作用。

```bash
python3 Scripts/loop_test.py --cycles 10   # 更长的稳定性浸泡
```

## 性能实测（Apple M5 / 16GB / macOS 27.2.1）

| 指标 | 实测 |
|---|---|
| 主二进制 | ~940 KB，22 个系统库（无 WebView） |
| 空闲 CPU | **0.0%** — 无常驻线程、无定时器、无轮询 |
| 空闲 RSS | ~110 MB（纯 AppKit 空窗口基线 76.5 MB，其余为表格/搜索框/TextKit 等子系统） |
| 单页峰值 RSS | ~140 MB |
| 页面往返 3 轮 | 增长在噪声范围内（≤1 MB，无泄漏） |
| 退出残留进程 | 0（SIGTERM/SIGINT 会递归终止 Mole 子进程树） |
| 启停循环 | 5/5 成功，0 失败 |

## 已知边界

- `mo clean --dry-run` 的耗时取决于缓存规模（本机曾在「App caches」统计阶段超过 5 分钟）。
  页面会提示进度并可「取消扫描」；取消会终止整棵子进程树。
- 需要 `sudo` 的系统缓存不在预览范围内（Mole 上游行为）。
- 未做公证（notarization），首次打开需右键「打开」。

## 目录结构

```
MoleDesk/
├── Package.swift
├── Sources/
│   ├── MoleCore/          # CLI 契约、解析器、安全规则、本地化运行时
│   └── MoleDesk/          # AppKit 界面
├── Resources/
│   ├── Locales/           # en.json / zh-Hans.json / zh-Hant.json
│   └── Info.plist
├── Scripts/
│   ├── build.sh           # release 构建 → .app bundle → ad-hoc 签名
│   ├── check_locales.py   # 语言包一致性闸门
│   ├── loop_test.py       # 完整交付闸门
│   └── make_icon.swift
├── Tests/MoleCoreTests/
└── docs/CLI_CONTRACT.md
```

`MoleCore` 收纳所有不需要 UI 就能测试的部分：只读白名单、路径防护、JSON 解析器与本地化运行时。
`MoleDesk` 是 AppKit 界面层。

## 文档

- [`docs/CLI_CONTRACT.md`](docs/CLI_CONTRACT.md) — MoleDesk 依赖的 Mole CLI 接口全貌（English version: [CLI_CONTRACT.md](docs/CLI_CONTRACT.md)）
- [`CONTRIBUTING.md`](CONTRIBUTING.md) — 开发流程与闸门要求
- [`SECURITY.md`](SECURITY.md) — 安全模型与漏洞报告方式
- [`CHANGELOG.md`](CHANGELOG.md) — 版本记录

## 许可证

MIT，见 [LICENSE](LICENSE)。

Mole 是 tw93 的独立项目，采用 GPL-3.0 许可证。MoleDesk 是独立的图形界面配套工具，
不内嵌、不链接 Mole 的代码，仅以外部进程方式调用已安装的 `mo` 二进制。

## 致谢

- [Mole](https://github.com/tw93/Mole) by tw93 — 本应用围绕的 CLI
- [MangoDisk](https://github.com/stanghong/mangodisk) — 空间占用视图的视觉参考
