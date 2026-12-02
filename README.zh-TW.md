<div align="center">

# MoleDesk

**[Mole](https://github.com/tw93/Mole)（`mo`）的原生 macOS 圖形介面。**

唯讀視覺化 + 原生 AppKit，零 WebView。

[![macOS](https://img.shields.io/badge/macOS-14%2B-000000?style=flat-square&logo=apple&logoColor=white)](https://www.apple.com/macos/)
[![Swift](https://img.shields.io/badge/Swift-5.9-F05138?style=flat-square&logo=swift&logoColor=white)](https://swift.org/)
[![License](https://img.shields.io/badge/license-MIT-2ea44f?style=flat-square)](LICENSE)
[![Localization](https://img.shields.io/badge/i18n-en%20%7C%20zh--Hans%20%7C%20zh--Hant-0071bc?style=flat-square)](Resources/Locales)

[English](README.md) · [简体中文](README.zh-CN.md) · [繁體中文](README.zh-TW.md)

</div>

---

MoleDesk 是 **Mole CLI 的圖形外殼**。它不重新實作任何刪除邏輯，只讀取 Mole 自身的唯讀輸出，
並以原生 macOS 應用程式的形式呈現：

- **純 Swift + AppKit。** 無 WebView、無 Electron、無第三方相依套件，主二進位檔約 940 KB，
  只連結 22 個系統函式庫。
- **架構級唯讀。** MoleDesk 無法執行破壞性指令——這是行程層的硬約束，不是介面提示。
  破壞性動作一律交回內建終端機面板，由 Mole 用它自己的逐項確認、白名單、執行中應用程式保護與
  垃圾桶機制完成。
- **內建終端機，不再另開視窗。** 「在終端機執行」會在視窗右側滑出終端機面板，而不是開啟
  Terminal.app。面板裡是真正的 PTY：彩色輸出、方向鍵選單、單鍵確認、sudo 密碼都能用；
  右上角有關閉按鈕，任務仍在執行時關閉會先確認，再中斷整個程序群組。頁首下方常駐顯示本次
  執行的指令列，頁首顯示已執行時間；指令結束以 shell 結束為準，不等 pty 關閉。
- **多語言。** 內建英文、簡體中文、繁體中文。新增語言只需丟一個 JSON 檔案，不改一行 Swift。
- **安靜。** 無背景輪詢、無計時器、無常駐執行緒，閒置 CPU 實測 0.0%。

![內建終端機面板](TestResults/screenshots/terminal_panel_en.png)

![概覽頁](TestResults/screenshots/zh-Hans__overview.png)

---

## 環境需求

| | |
|---|---|
| macOS | 14.0 及以上 |
| 工具鏈 | Xcode Command Line Tools（Swift 5.9+） |
| 相依套件 | [Mole](https://github.com/tw93/Mole) CLI（`mo`）v1.75 及以上 |

```bash
brew install mole     # 已安裝可略過
```

## 快速開始

```bash
git clone https://github.com/xileng/MoleDesk.git
cd MoleDesk
./Scripts/build.sh         # 建置 → dist/MoleDesk.app
open dist/MoleDesk.app     # 啟動
```

MoleDesk 會自動在 `/opt/homebrew/bin` 與 `PATH` 中偵測 `mo`。若二進位檔放在別處，
到 **設定 → Mole 執行檔** 手動指定。

> 應用程式只做了 ad-hoc 簽署，未公證。首次開啟需右鍵選擇「打開」，或在
> **系統設定 → 隱私權與安全性** 中放行。

## 功能

| 頁面 | 能力 | 資料來源 |
|---|---|---|
| **概覽** | 磁碟 / 健康分 / 記憶體 / CPU 四張指標卡、啟動磁碟佔用、本機資訊、佔用靠前的行程 | `mo status --json` |
| **清理預覽** | 依分類逐項列出可清理項、勾選、合計可釋放空間、複製指令 | `mo clean --dry-run` + `~/.config/mole/clean-list.txt` |
| **磁碟分析** | 原生 treemap + 表格、下鑽、在 Finder 顯示、移到垃圾桶 | `mo analyze --json` |
| **應用程式移除** | 搜尋 / 篩選已安裝應用程式、預覽移除影響範圍 | `mo uninstall --list`、`mo uninstall --dry-run` |
| **維護工具** | 系統最佳化 / 建置產物 / 安裝套件 / 應用程式瘦身的唯讀預覽 | `mo optimize\|purge\|installer\|slim --dry-run` |
| **操作記錄** | Mole 自身的工作階段記錄與刪除明細 | `mo history --json` |
| **設定** | 指定 `mo` 路徑、預設分析目錄、語言、合約自我檢查 | 本機偏好 + 內建自我檢查 |

## 安全模型

MoleDesk **從不執行破壞性指令**，這是架構級約束而非警告標籤：

- **白名單參數。** 子行程只允許固定集合的唯讀參數組合（`status`/`analyze`/`history --json`、
  各種 `--dry-run`、`--help`）。參數個數、順序、路徑全部驗證，畸形輸入不會讓驗證器自己越界。
- **路徑防護。** `analyze` 會先解析符號連結再判斷：拒絕 `/`、`/System`、`/Library`、`/usr`、
  `/private/etc` 等系統路徑，但允許 `/var/folders` 這類暫存目錄與 `/Volumes/*` 外接磁碟。
- **「在終端機執行」是移交，不是執行。** 指令列在視窗右側的內建終端機面板啟動（真實 PTY），
  由 Mole 用它自己的確認與安全機制完成操作。面板不允許本機編輯輸出；任務未結束時關閉會先
  確認，再依 Ctrl-C → SIGHUP → SIGKILL 收掉整個程序群組。
- **刪除只走垃圾桶。** 且執行前二次確認並列出受影響路徑。
- **子行程有界。** stdin 立即 EOF（不會停在 TUI 選單）、輸出上限 8 MB、
  逾時先 SIGTERM 後 SIGKILL，且作用於整棵行程樹。

## 多語言

內建 **English**、**简体中文**、**繁體中文** 三種語言。在
**設定 → 語言** 中切換，或按次啟動指定：

```bash
MoleDesk.app/Contents/MacOS/MoleDesk --lang en
```

新增語言只需一個檔案：

```bash
cp Resources/Locales/en.json Resources/Locales/fr.json
# 再改 "code"、"name"、"nativeName" 與各條文案
```

`Scripts/check_locales.py` 強制驗證：各語言鍵集合完全一致、格式佔位符一致、
英文包不含中日韓字元（漏翻會在介面上露出方框）。該腳本是交付閘門之一。

### 國際化適配說明

英文文案普遍比中文長，因此專門做了兩處版面機制：

- **頁首溢位選單。** 頁首動作放不下時，末尾幾個動作收進「⋯」溢位選單，而不是溢出內容區。
  判定用的是按鈕的真實排版寬度，不是字元數。
- **頁面內容可捲動。** 內容超出視窗高度的頁面內部捲動，頁首永遠不會被擠到壓住視窗控制項。

## 視窗與版面規範

| 項 | 值 |
|---|---|
| 視窗 | 固定 **1120 × 740**，不可縮放（`minSize == maxSize`，無 `.resizable`，取消 frame autosave） |
| 內容區 | 907 × 740（1120 − 側邊欄 212 − 分隔線 1） |
| 頁邊距 | 左右各 28，頂部 22，底部 20 |
| 對齊 | 所有頁面一級視圖明確約束為「滿寬 + 左對齊」 |
| 卡片間距 | 縱向 12–14，網格橫向 12 |

> **關於 `.width` 對齊的坑：** AppKit 的 `NSStackView.alignment = .width` 只讓子視圖「等寬」，
> **不錨定左右邊緣**。用它時 `bodyView` 會按 intrinsic 寬度縮到內容區右側（實測 x 從 28 漂到 643，
> 視窗越寬漂得越多）。現在改為 `.leading` + 明確 `widthAnchor == stack.widthAnchor`。

## 測試與交付閘門

```bash
swift test --disable-sandbox                                  # 6 個 XCTest
python3 Scripts/check_locales.py                             # 語言包一致性
dist/MoleDesk.app/Contents/MacOS/MoleDesk --selftest         # 合約自我檢查（含真實 mo 唯讀整合）
dist/MoleDesk.app/Contents/MacOS/MoleDesk --uitest           # 視圖組裝
dist/MoleDesk.app/Contents/MacOS/MoleDesk --layouttest       # 逐頁幾何斷言
dist/MoleDesk.app/Contents/MacOS/MoleDesk --sweep            # 頁面往返記憶體
python3 Scripts/loop_test.py                                 # 8 步完整閘門（--slow 觸發慢合約檢查）
```

閘門包含：建置、單元測試、語言包一致性、合約自我檢查、UI 組裝、**雙語**版面對齊、
固定視窗尺寸、記憶體洩漏、逐頁渲染、啟停穩定性、崩潰報告、閒置 CPU、RSS 上限、
孤兒行程、零刪除副作用。

```bash
python3 Scripts/loop_test.py --cycles 10   # 更長的穩定性浸泡
```

## 效能實測（Apple M5 / 16GB / macOS 27.2.1）

| 指標 | 實測 |
|---|---|
| 主二進位檔 | ~940 KB，22 個系統函式庫（無 WebView） |
| 閒置 CPU | **0.0%** — 無常駐執行緒、無計時器、無輪詢 |
| 閒置 RSS | ~110 MB（純 AppKit 空視窗基準 76.5 MB，其餘為表格/搜尋欄位/TextKit 等子系統） |
| 單頁峰值 RSS | ~140 MB |
| 頁面往返 3 輪 | 成長在雜訊範圍內（≤1 MB，無洩漏） |
| 退出殘留行程 | 0（SIGTERM/SIGINT 會遞迴終止 Mole 子行程樹） |
| 啟停循環 | 5/5 成功，0 失敗 |

## 已知邊界

- `mo clean --dry-run` 的耗時取決於快取規模（本機曾在「App caches」統計階段超過 5 分鐘）。
  頁面會提示進度並可「取消掃描」；取消會終止整棵子行程樹。
- 需要 `sudo` 的系統快取不在預覽範圍內（Mole 上游行為）。
- 未做公證（notarization），首次開啟需右鍵「打開」。

## 目錄結構

```
MoleDesk/
├── Package.swift
├── Sources/
│   ├── MoleCore/          # CLI 合約、解析器、安全規則、本地化執行期
│   └── MoleDesk/          # AppKit 介面
├── Resources/
│   ├── Locales/           # en.json / zh-Hans.json / zh-Hant.json
│   └── Info.plist
├── Scripts/
│   ├── build.sh           # release 建置 → .app bundle → ad-hoc 簽署
│   ├── check_locales.py   # 語言包一致性閘門
│   ├── loop_test.py       # 完整交付閘門
│   └── make_icon.swift
├── Tests/MoleCoreTests/
└── docs/CLI_CONTRACT.md
```

`MoleCore` 收納所有不需要 UI 就能測試的部分：唯讀白名單、路徑防護、JSON 解析器與本地化執行期。
`MoleDesk` 是 AppKit 介面層。

## 文件

- [`docs/CLI_CONTRACT.md`](docs/CLI_CONTRACT.md) — MoleDesk 依賴的 Mole CLI 介面全貌（English version: [CLI_CONTRACT.md](docs/CLI_CONTRACT.md)）
- [`CONTRIBUTING.md`](CONTRIBUTING.md) — 開發流程與閘門要求
- [`SECURITY.md`](SECURITY.md) — 安全模型與漏洞回報方式
- [`CHANGELOG.md`](CHANGELOG.md) — 版本記錄

## 授權條款

MIT，見 [LICENSE](LICENSE)。

Mole 是 tw93 的獨立專案，採用 GPL-3.0 授權條款。MoleDesk 是獨立的圖形介面配套工具，
不內嵌、不連結 Mole 的程式碼，僅以外部行程方式呼叫已安裝的 `mo` 二進位檔。

## 致謝

- [Mole](https://github.com/tw93/Mole) by tw93 — 本應用程式圍繞的 CLI
- [MangoDisk](https://github.com/stanghong/mangodisk) — 空間佔用檢視的視覺參考
