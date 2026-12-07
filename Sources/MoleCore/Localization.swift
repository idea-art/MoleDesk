import Foundation

// MARK: - 语言包元信息

/// 一套语言包 = `Resources/Locales/<code>.json`。新增语言只需要加一个 JSON 文件，
/// 不需要改动任何 Swift 代码（`Scripts/check_locales.py` 会校验键集合与占位符一致）。
public struct LocaleMeta: Equatable, Sendable {
    public let code: String
    public let nativeName: String
    public let englishName: String

    public init(code: String, nativeName: String, englishName: String) {
        self.code = code
        self.nativeName = nativeName
        self.englishName = englishName
    }

    public var displayName: String {
        englishName == nativeName ? nativeName : "\(nativeName) · \(englishName)"
    }
}

// MARK: - 强类型键
// 与 Resources/Locales/en.json 的键一一对应；`--selftest` 会断言两边完全同步，
// 因此拼错键在测试阶段就会失败，而不是在界面上显示成裸键名。

public enum LKey: String, CaseIterable, Sendable {
    case appMenuAbout = "app.menu.about"
    case appMenuHide = "app.menu.hide"
    case appMenuQuit = "app.menu.quit"
    case appMenuWindow = "app.menu.window"
    case appMenuMinimize = "app.menu.minimize"
    case appMenuClose = "app.menu.close"

    case navGroupWorkbench = "nav.group.workbench"
    case navGroupManage = "nav.group.manage"
    case navGroupSystem = "nav.group.system"

    case pageOverviewTitle = "page.overview.title"
    case pageOverviewSubtitle = "page.overview.subtitle"
    case pageCleanTitle = "page.clean.title"
    case pageCleanSubtitle = "page.clean.subtitle"
    case pageAnalyzeTitle = "page.analyze.title"
    case pageAnalyzeSubtitle = "page.analyze.subtitle"
    case pageAppsTitle = "page.apps.title"
    case pageAppsSubtitle = "page.apps.subtitle"
    case pageMaintenanceTitle = "page.maintenance.title"
    case pageMaintenanceSubtitle = "page.maintenance.subtitle"
    case pageHistoryTitle = "page.history.title"
    case pageHistorySubtitle = "page.history.subtitle"
    case pageSettingsTitle = "page.settings.title"
    case pageSettingsSubtitle = "page.settings.subtitle"

    case shellDetecting = "shell.detecting"
    case shellNoBinaryShort = "shell.noBinaryShort"
    case shellSetPathHint = "shell.setPathHint"
    case shellBusy = "shell.busy"
    case shellUpdated = "shell.updated"
    case shellFailed = "shell.failed"
    case shellTaskFailed = "shell.taskFailed"
    case shellNoBinaryBanner = "shell.noBinaryBanner"
    case shellNoBinaryStatus = "shell.noBinaryStatus"
    case shellCancelled = "shell.cancelled"

    case commonOk = "common.ok"
    case commonCancel = "common.cancel"
    case commonUnknown = "common.unknown"
    case commonReadOnly = "common.readOnly"
    case commonNotLoaded = "common.notLoaded"
    case commonRefresh = "common.refresh"
    case commonRescan = "common.rescan"
    case commonReveal = "common.reveal"
    case commonTerminalFailed = "common.terminalFailed"

    case overviewCardDisk = "overview.card.disk"
    case overviewCardHealth = "overview.card.health"
    case overviewCardMemory = "overview.card.memory"
    case overviewCardCpu = "overview.card.cpu"
    case overviewDiskTitle = "overview.disk.title"
    case overviewQuickTitle = "overview.quick.title"
    case overviewQuickClean = "overview.quick.clean"
    case overviewQuickAnalyze = "overview.quick.analyze"
    case overviewQuickHistory = "overview.quick.history"
    case overviewQuickSafety = "overview.quick.safety"
    case overviewInfoTitle = "overview.info.title"
    case overviewProcTitle = "overview.proc.title"
    case overviewActionRefresh = "overview.action.refresh"
    case overviewSourceIdle = "overview.source.idle"
    case overviewSourceLoaded = "overview.source.loaded"
    case overviewDiskDetail = "overview.disk.detail"
    case overviewStatDiskDetail = "overview.stat.diskDetail"
    case overviewStatMemDetail = "overview.stat.memDetail"
    case overviewStatCpuDetail = "overview.stat.cpuDetail"
    case overviewInfoModel = "overview.info.model"
    case overviewInfoChip = "overview.info.chip"
    case overviewInfoOs = "overview.info.os"
    case overviewInfoMemory = "overview.info.memory"
    case overviewInfoHost = "overview.info.host"
    case overviewProcRow = "overview.proc.row"
    case overviewProcEmpty = "overview.proc.empty"
    case overviewBusy = "overview.busy"
    case overviewErrorUnparsable = "overview.error.unparsable"
    case overviewErrorLoad = "overview.error.load"
    case overviewDiag = "overview.diag"

    case cleanTitlePotential = "clean.title.potential"
    case cleanSelectedNone = "clean.selected.none"
    case cleanSelectedFormat = "clean.selected.format"
    case cleanFootnote = "clean.footnote"
    case cleanFootnoteScanning = "clean.footnote.scanning"
    case cleanActionCancelScan = "clean.action.cancelScan"
    case cleanActionToggleAll = "clean.action.toggleAll"
    case cleanActionCopy = "clean.action.copy"
    case cleanActionExecute = "clean.action.execute"
    case cleanActionRaw = "clean.action.raw"
    case cleanColumnMain = "clean.column.main"
    case cleanBusy = "clean.busy"
    case cleanBannerCancelled = "clean.banner.cancelled"
    case cleanBannerTimeout = "clean.banner.timeout"
    case cleanBannerNoList = "clean.banner.noList"
    case cleanItemsFormat = "clean.items.format"
    case cleanBadge = "clean.badge"
    case cleanSizeUnknown = "clean.size.unknown"
    case cleanDiag = "clean.diag"
    case cleanErrorScan = "clean.error.scan"
    case cleanInfoCopied = "clean.info.copied"
    case cleanRawTitle = "clean.raw.title"
    case cleanRawHint = "clean.raw.hint"
    case cleanSectionOther = "clean.section.other"

    case analyzeNotScanned = "analyze.notScanned"
    case analyzeActionChoose = "analyze.action.choose"
    case analyzeActionUp = "analyze.action.up"
    case analyzeActionTrash = "analyze.action.trash"
    case analyzeColumnName = "analyze.column.name"
    case analyzeColumnSize = "analyze.column.size"
    case analyzeColumnRatio = "analyze.column.ratio"
    case analyzeColumnType = "analyze.column.type"
    case analyzeNote = "analyze.note"
    case analyzeBusy = "analyze.busy"
    case analyzeBannerBlocked = "analyze.banner.blocked"
    case analyzeErrorUnparsable = "analyze.error.unparsable"
    case analyzeTotalFormat = "analyze.total.format"
    case analyzeErrorLoad = "analyze.error.load"
    case analyzeTypeDir = "analyze.type.dir"
    case analyzeTypeFile = "analyze.type.file"
    case analyzeBannerTrashed = "analyze.banner.trashed"
    case analyzeErrorTrash = "analyze.error.trash"

    case appsActionReload = "apps.action.reload"
    case appsActionCancel = "apps.action.cancel"
    case appsBusySlowHint = "apps.busy.slowHint"
    case appsBannerCancelled = "apps.banner.cancelled"
    case appsActionPreview = "apps.action.preview"
    case appsActionExecute = "apps.action.execute"
    case appsSearchPlaceholder = "apps.search.placeholder"
    case appsColumnName = "apps.column.name"
    case appsColumnBundle = "apps.column.bundle"
    case appsColumnPath = "apps.column.path"
    case appsEmptyHint = "apps.empty.hint"
    case appsCountFormat = "apps.count.format"
    case appsBusy = "apps.busy"
    case appsErrorLoad = "apps.error.load"
    case appsBannerEmpty = "apps.banner.empty"
    case appsBannerSelectFirst = "apps.banner.selectFirst"
    case appsBusyPreview = "apps.busy.preview"
    case appsPreviewEmpty = "apps.preview.empty"
    case appsErrorPreview = "apps.error.preview"

    case maintenanceActionCancel = "maintenance.action.cancel"
    case maintenanceActionPreview = "maintenance.action.preview"
    case maintenanceActionTerminal = "maintenance.action.terminal"
    case maintenanceHint = "maintenance.hint"
    case maintenanceBannerCancelled = "maintenance.banner.cancelled"
    case maintenanceBusy = "maintenance.busy"
    case maintenanceStatusFormat = "maintenance.status.format"
    case maintenanceStatusOk = "maintenance.status.ok"
    case maintenanceStatusPartial = "maintenance.status.partial"
    case maintenanceEmpty = "maintenance.empty"
    case maintenanceErrorPreview = "maintenance.error.preview"
    case maintenanceOptimizeTitle = "maintenance.optimize.title"
    case maintenanceOptimizeDesc = "maintenance.optimize.desc"
    case maintenancePurgeTitle = "maintenance.purge.title"
    case maintenancePurgeDesc = "maintenance.purge.desc"
    case maintenanceInstallerTitle = "maintenance.installer.title"
    case maintenanceInstallerDesc = "maintenance.installer.desc"
    case maintenanceSlimTitle = "maintenance.slim.title"
    case maintenanceSlimDesc = "maintenance.slim.desc"

    case historySegmentSessions = "history.segment.sessions"
    case historySegmentDeletions = "history.segment.deletions"
    case historyActionReload = "history.action.reload"
    case historySourceFormat = "history.source.format"
    case historyFooter = "history.footer"
    case historyColumnC0 = "history.column.c0"
    case historyColumnC1 = "history.column.c1"
    case historyColumnC2 = "history.column.c2"
    case historyColumnC3 = "history.column.c3"
    case historyColumnC4 = "history.column.c4"
    case historySessionActions = "history.session.actions"
    case historySessionRemovedTrashed = "history.session.removedTrashed"
    case historySessionFailedCount = "history.session.failedCount"
    case historySessionFailed = "history.session.failed"
    case historySessionDone = "history.session.done"
    case historyBusy = "history.busy"
    case historyErrorUnparsable = "history.error.unparsable"
    case historyErrorLoad = "history.error.load"

    case settingsVersionFormat = "settings.version.format"
    case settingsBinaryTitle = "settings.binary.title"
    case settingsBinaryDesc = "settings.binary.desc"
    case settingsDirTitle = "settings.dir.title"
    case settingsDirDesc = "settings.dir.desc"
    case settingsSafetyTitle = "settings.safety.title"
    case settingsSafety1 = "settings.safety.1"
    case settingsSafety2 = "settings.safety.2"
    case settingsSafety3 = "settings.safety.3"
    case settingsSafety4 = "settings.safety.4"
    case settingsLanguageTitle = "settings.language.title"
    case settingsLanguageDesc = "settings.language.desc"
    case settingsLanguageSystem = "settings.language.system"
    case settingsActionChooseBinary = "settings.action.chooseBinary"
    case settingsActionRedetect = "settings.action.redetect"
    case settingsActionChooseDir = "settings.action.chooseDir"
    case settingsActionSelfTest = "settings.action.selfTest"
    case settingsBinaryFound = "settings.binary.found"
    case settingsBinaryMissing = "settings.binary.missing"
    case settingsBannerBinarySet = "settings.banner.binarySet"
    case settingsBannerLanguageSet = "settings.banner.languageSet"
    case settingsSelfTestNever = "settings.selfTest.never"
    case settingsSelfTestBusy = "settings.selfTest.busy"
    case settingsSelfTestUpdated = "settings.selfTest.updated"
    case settingsSelfTestSummary = "settings.selfTest.summary"
    case settingsSelfTestPass = "settings.selfTest.pass"
    case settingsSelfTestFail = "settings.selfTest.fail"

    case dialogTerminalTitle = "dialog.terminal.title"
    case dialogTerminalBody = "dialog.terminal.body"
    case dialogTerminalOpen = "dialog.terminal.open"

    // 内置终端面板（右侧滑出）
    case terminalTitleFormat = "terminal.title.format"
    case terminalStatusRunning = "terminal.status.running"
    case terminalStatusDone = "terminal.status.done"
    case terminalStatusStopped = "terminal.status.stopped"
    case terminalStatusElapsed = "terminal.status.elapsed"
    case terminalStatusStalled = "terminal.status.stalled"
    case terminalCommandLabel = "terminal.command.label"
    case terminalHint = "terminal.hint"
    case terminalClose = "terminal.close"
    case terminalSpawnFailed = "terminal.spawnFailed"
    case terminalCloseTitle = "terminal.close.title"
    case terminalCloseBody = "terminal.close.body"
    case terminalCloseConfirm = "terminal.close.confirm"
    case terminalReplaceTitle = "terminal.replace.title"
    case terminalReplaceBody = "terminal.replace.body"
    case terminalReplaceConfirm = "terminal.replace.confirm"
    case dialogTrashTitle = "dialog.trash.title"
    case dialogTrashMore = "dialog.trash.more"
    case dialogTrashBody = "dialog.trash.body"
    case dialogTrashConfirm = "dialog.trash.confirm"

    case cmdVersion = "cmd.version"
    case cmdHelp = "cmd.help"
    case cmdStatus = "cmd.status"
    case cmdAnalyze = "cmd.analyze"
    case cmdHistory = "cmd.history"
    case cmdAppList = "cmd.appList"
    case cmdPreviewClean = "cmd.previewClean"
    case cmdPreviewUninstall = "cmd.previewUninstall"
    case cmdPreviewOptimize = "cmd.previewOptimize"
    case cmdPreviewPurge = "cmd.previewPurge"
    case cmdPreviewInstaller = "cmd.previewInstaller"
    case cmdPreviewSlim = "cmd.previewSlim"

    case actionClean = "action.clean"
    case actionUninstall = "action.uninstall"
    case actionOptimize = "action.optimize"
    case actionPurge = "action.purge"
    case actionInstaller = "action.installer"
    case actionSlim = "action.slim"
    case actionWhitelist = "action.whitelist"
    case actionPurgePaths = "action.purgePaths"
    case actionUpdate = "action.update"
    case actionTouchID = "action.touchID"
    case actionAnalyze = "action.analyze"

    case errorNotReadOnly = "error.notReadOnly"
    case errorEmptyExecutable = "error.emptyExecutable"
    case errorInvalidPath = "error.invalidPath"
    case errorAlreadyRunning = "error.alreadyRunning"
}

// MARK: - 本地化运行时

public enum L10n {
    /// 回退语言：任何键缺失都退到它，最后才退到键名本身。
    public static let fallbackCode = "en"

    /// 首选顺序（设置页展示顺序）；未列出的语言按 code 排序追加。
    private static let preferredOrder = ["en", "zh-Hans", "zh-Hant"]

    public private(set) static var activeCode = fallbackCode
    public private(set) static var activeMeta: LocaleMeta?
    public private(set) static var localesDirectory: String?
    private static var active: [String: String] = [:]
    private static var fallback: [String: String] = [:]
    private static var cache: [String: LocaleMeta] = [:]
    private static var didBootstrap = false

    // MARK: 启动

    /// - Parameters:
    ///   - explicit: 命令行 `--lang <code>`，优先级最高（自动化截图/CI 用）。
    ///   - stored: 用户在设置页选的语言，"system" 表示跟随系统。
    public static func bootstrap(explicit: String? = nil, stored: String? = nil) {
        didBootstrap = true
        let available = availableLocales().map(\.code)
        var wanted = explicit
        if wanted == nil, let env = ProcessInfo.processInfo.environment["MOLEDESK_LANG"],
           !env.isEmpty { wanted = env }
        if wanted == nil, let stored, stored != "system", !stored.isEmpty { wanted = stored }
        let code = resolveCode(wanted: wanted, available: available)
        load(code: code, available: available)
    }

    /// 只在需要时加载一次：单元测试直接调用 `L10n.t` 也不会拿到裸键名。
    private static func ensureLoaded() {
        guard !didBootstrap else { return }
        bootstrap()
    }

    private static func load(code: String, available: [String]) {
        guard let pack = loadPack(code: code) else {
            activeCode = fallbackCode
            activeMeta = nil
            active = [:]
            fallback = [:]
            return
        }
        activeCode = pack.meta.code
        activeMeta = pack.meta
        active = pack.strings
        fallback = pack.meta.code == fallbackCode ? pack.strings : (loadPack(code: fallbackCode)?.strings ?? [:])
    }

    /// 显式指定语言（不改偏好，只影响当前进程）：`--lang`、测试、截图用。
    public static func useRuntimeLanguage(_ code: String) {
        let available = availableLocales().map(\.code)
        load(code: resolveCode(wanted: code, available: available), available: available)
    }

    // MARK: 系统语言解析

    /// 把 `zh-Hans-CN` / `zh_TW` / `en-GB` 之类的 BCP-47 标签映射到可用语言包。
    public static func resolveCode(wanted: String?, available: [String]) -> String {
        let pool = available.isEmpty ? [fallbackCode] : available
        if let wanted, let hit = bestMatch(wanted, in: pool) { return hit }
        for tag in Locale.preferredLanguages {
            if let hit = bestMatch(tag, in: pool) { return hit }
        }
        if let hit = bestMatch(Locale.current.identifier, in: pool) { return hit }
        return pool.contains(fallbackCode) ? fallbackCode : pool[0]
    }

    static func bestMatch(_ tag: String, in available: [String]) -> String? {
        let normalized = tag.replacingOccurrences(of: "_", with: "-").lowercased()
        if let exact = available.first(where: { $0.lowercased() == normalized }) { return exact }
        // 中文必须靠脚本/地区区分简繁，Hant/TW/HK/MO 归到繁体。
        if normalized.hasPrefix("zh") {
            let traditional = ["hant", "-tw", "-hk", "-mo"].contains { normalized.contains($0) }
            let target = traditional ? "zh-hant" : "zh-hans"
            if let hit = available.first(where: { $0.lowercased() == target }) { return hit }
        }
        let language = normalized.split(separator: "-").first.map(String.init) ?? normalized
        if let hit = available.first(where: { $0.lowercased() == language }) { return hit }
        return available.first { $0.lowercased().hasPrefix(language + "-") }
    }

    // MARK: 语言包发现与读取

    public static func availableLocales() -> [LocaleMeta] {
        if !cache.isEmpty { return ordered(Array(cache.values)) }
        for dir in searchDirectories() {
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: dir) else { continue }
            var found: [String: LocaleMeta] = [:]
            for name in names where name.hasSuffix(".json") {
                let code = String(name.dropLast(5))
                if let pack = loadPack(code: code, directory: dir) {
                    found[pack.meta.code] = pack.meta
                }
            }
            if !found.isEmpty {
                localesDirectory = dir
                cache = found
                return ordered(Array(found.values))
            }
        }
        return []
    }

    private static func ordered(_ metas: [LocaleMeta]) -> [LocaleMeta] {
        metas.sorted { a, b in
            let ia = preferredOrder.firstIndex(of: a.code) ?? Int.max
            let ib = preferredOrder.firstIndex(of: b.code) ?? Int.max
            return ia == ib ? a.code < b.code : ia < ib
        }
    }

    /// 依次尝试：环境变量 → App Bundle → 可执行文件同级 → 仓库目录（开发/测试）。
    static func searchDirectories() -> [String] {
        var dirs: [String] = []
        if let override = ProcessInfo.processInfo.environment["MOLEDESK_LOCALE_DIR"], !override.isEmpty {
            dirs.append(override)
        }
        if let res = Bundle.main.resourceURL {
            dirs.append(res.appendingPathComponent("Locales").path)
        }
        let exeDir = (Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0]))
            .deletingLastPathComponent()
        dirs.append(exeDir.appendingPathComponent("Locales").path)
        dirs.append(exeDir.appendingPathComponent("../Resources/Locales").path)
        dirs.append(FileManager.default.currentDirectoryPath + "/Resources/Locales")
        // 源码树回退：仅用于 `swift test` / `swift run`，发布包不依赖它。
        let source = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()   // MoleCore
            .deletingLastPathComponent()   // Sources
            .deletingLastPathComponent()   // repo root
            .appendingPathComponent("Resources/Locales")
        dirs.append(source.path)
        return dirs
    }

    static func loadPack(code: String, directory: String? = nil) -> (meta: LocaleMeta, strings: [String: String])? {
        let dirs = directory.map { [$0] } ?? searchDirectories()
        for dir in dirs {
            let path = (dir as NSString).appendingPathComponent("\(code).json")
            guard let data = FileManager.default.contents(atPath: path) else { continue }
            guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let strings = root["strings"] as? [String: String] else { continue }
            let meta = LocaleMeta(
                code: (root["code"] as? String) ?? code,
                nativeName: (root["nativeName"] as? String) ?? code,
                englishName: (root["name"] as? String) ?? code
            )
            if localesDirectory == nil { localesDirectory = dir }
            return (meta, strings)
        }
        return nil
    }

    // MARK: 取值

    public static func t(_ key: LKey) -> String {
        ensureLoaded()
        if let v = active[key.rawValue] { return v }
        if let v = fallback[key.rawValue] { return v }
        return key.rawValue
    }

    /// 格式化：占位符统一用 `%@`（字符串）/ `%ld`（整数）/ `%.2f`（浮点）。
    public static func f(_ key: LKey, _ args: CVarArg...) -> String {
        String(format: t(key), arguments: args)
    }

    /// 测试与自检用：直接读某个语言包的原始字典，不受当前激活语言影响。
    public static func rawStrings(code: String) -> [String: String]? {
        loadPack(code: code)?.strings
    }
}
