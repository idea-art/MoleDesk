import Foundation

// MARK: - 二进制探测

public enum MoleBinary {
    public static let standardCandidates: [String] = [
        "/opt/homebrew/bin/mo",
        "/usr/local/bin/mo",
        "\(NSHomeDirectory())/.local/bin/mo",
        "/opt/anaconda3/bin/mo",
        "/usr/bin/mo",
    ]

    public static func isExecutable(_ path: String) -> Bool {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir), !isDir.boolValue else { return false }
        return FileManager.default.isExecutableFile(atPath: path)
    }

    /// 优先用户自定义路径，其次标准位置，最后按 PATH 顺序查找。
    public static func resolve(customPath: String? = nil, pathEnvironment: String? = nil) -> String? {
        if let custom = customPath, !custom.isEmpty, isExecutable(custom) { return custom }
        for c in standardCandidates where isExecutable(c) { return c }
        let env = pathEnvironment ?? ProcessInfo.processInfo.environment["PATH"] ?? ""
        for dir in env.split(separator: ":") {
            let p = "\(dir)/mo"
            if isExecutable(p) { return p }
        }
        return nil
    }
}

// MARK: - 只读命令

/// MoleDesk 允许直接调用的命令集合。任何不在此枚举内的参数组合都会被 MoleSafety 拒绝。
public enum ReadOnlyCommand {
    case version
    case help
    case subcommandHelp(String)
    case status
    case analyze(String?)
    case history(Int)
    case appList
    case previewClean
    case previewUninstall(String)
    case previewOptimize
    case previewPurge
    case previewInstaller
    case previewSlim

    public var arguments: [String] {
        switch self {
        case .version: return ["--version"]
        case .help: return ["--help"]
        case .subcommandHelp(let sub): return [sub, "--help"]
        case .status: return ["status", "--json"]
        case .analyze(let path):
            if let path, !path.isEmpty { return ["analyze", "--json", path] }
            return ["analyze", "--json"]
        case .history(let limit): return ["history", "--json", "--limit", String(min(max(limit, 1), 200))]
        case .appList: return ["uninstall", "--list"]
        case .previewClean: return ["clean", "--dry-run"]
        case .previewUninstall(let app): return ["uninstall", "--dry-run", app]
        case .previewOptimize: return ["optimize", "--dry-run"]
        case .previewPurge: return ["purge", "--dry-run"]
        case .previewInstaller: return ["installer", "--dry-run"]
        case .previewSlim: return ["slim", "--dry-run"]
        }
    }

    /// slim / 整机 analyze 明显更慢，单独给长超时。
    ///
    /// 超时必须按「这台机器上实测的最坏耗时」留余量，而不是拍脑袋：
    /// `mo uninstall --list` 在 16GB/大量应用的机器上实测需要 64 秒，
    /// 原先的 60 秒上限会让它时快时慢地被杀掉（自检偶发 rc=9/rc=143）。
    public var timeout: TimeInterval {
        switch self {
        case .analyze(let path) where (path ?? "").isEmpty: return 240
        case .previewClean: return 600
        case .previewSlim: return 240
        // 实测 64s，留 3 倍余量覆盖应用数量更多的机器。
        case .appList: return 180
        case .previewUninstall: return 180
        case .status: return 30
        default: return 60
        }
    }

    public var title: String {
        switch self {
        case .version: return L10n.t(.cmdVersion)
        case .help, .subcommandHelp: return L10n.t(.cmdHelp)
        case .status: return L10n.t(.cmdStatus)
        case .analyze: return L10n.t(.cmdAnalyze)
        case .history: return L10n.t(.cmdHistory)
        case .appList: return L10n.t(.cmdAppList)
        case .previewClean: return L10n.t(.cmdPreviewClean)
        case .previewUninstall: return L10n.t(.cmdPreviewUninstall)
        case .previewOptimize: return L10n.t(.cmdPreviewOptimize)
        case .previewPurge: return L10n.t(.cmdPreviewPurge)
        case .previewInstaller: return L10n.t(.cmdPreviewInstaller)
        case .previewSlim: return L10n.t(.cmdPreviewSlim)
        }
    }
}

// MARK: - 安全策略

public enum MoleSafetyError: Error, LocalizedError, Equatable {
    case notReadOnly([String])
    case emptyExecutable
    case invalidAnalyzePath(String)
    case alreadyRunning

    public var errorDescription: String? {
        switch self {
        case .notReadOnly(let args):
            return L10n.f(.errorNotReadOnly, args.joined(separator: " "))
        case .emptyExecutable: return L10n.t(.errorEmptyExecutable)
        case .invalidAnalyzePath(let p): return L10n.f(.errorInvalidPath, p)
        case .alreadyRunning: return L10n.t(.errorAlreadyRunning)
        }
    }
}

public enum MoleSafety {
    /// 严格白名单：只有显式列出的参数组合可在本 App 内执行。
    /// 任何破坏性命令（clean / uninstall / optimize / purge / installer / slim / remove 不带 --dry-run）
    /// 都无法通过这里，从架构上杜绝误删。
    public static func isReadOnly(_ args: [String]) -> Bool {
        guard let first = args.first else { return false }
        switch first {
        case "--version", "--help": return args.count == 1
        case "status": return args == ["status", "--json"]
        case "history":
            // ["history", "--json", "--limit", "N"] —— 4 段，不是 5 段。
            guard args.count == 4, args[1] == "--json", args[2] == "--limit",
                  let n = Int(args[3]), n >= 1, n <= 200 else { return false }
            return true
        case "analyze":
            // 必须先校验参数个数再下标访问：畸形输入不能让安全校验器自己崩掉。
            guard args.count >= 2, args[1] == "--json" else { return false }
            return args.count == 2 || (args.count == 3 && isSafeAnalyzePath(args[2]))
        case "uninstall":
            if args == ["uninstall", "--list"] { return true }
            guard args.count == 3, args[1] == "--dry-run", !args[2].isEmpty else { return false }
            let app = args[2]
            // 应用名是单个位置参数：含路径分隔符/换行说明调用方拼错了参数。
            return !app.hasPrefix("-") && !app.contains("/") && !app.contains("\n")
        case "clean", "optimize", "purge", "installer", "slim":
            guard args.count == 2 else { return false }
            return args[1] == "--dry-run" || args[1] == "-n" || args[1] == "--help"
        default:
            // 只允许「已知子命令 + --help」。旧实现接受任意 "X --help"，
            // 白名单形同虚设（任何二进制都会被放行）。
            let helpable: Set<String> = ["analyze", "status", "history", "uninstall",
                                         "update", "touchid", "whitelist", "purge-paths"]
            return args.count == 2 && args[1] == "--help" && helpable.contains(first)
        }
    }

    /// 拒绝明显危险的分析目标（根目录、系统卷、/System 等），避免一次扫描拖垮机器。
    public static func isSafeAnalyzePath(_ path: String) -> Bool {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.hasPrefix("/") else { return false }
        // 先解符号链接：/tmp 实际指向 /private/tmp，只看字符串前缀会被 ..// 绕过。
        let resolved = URL(fileURLWithPath: trimmed)
            .resolvingSymlinksInPath()
            .standardizedFileURL
        let p = resolved.path.lowercased()
        guard p.hasPrefix("/") else { return false }
        let blockedExact: Set<String> = ["/", "/system", "/library", "/private", "/usr", "/bin",
                                         "/sbin", "/opt", "/applications", "/volumes", "/var", "/etc",
                                         "/private/etc", "/private/var", "/var/db", "/var/vm"]
        if blockedExact.contains(p) { return false }
        // 注意不能整段屏蔽 /private 或 /var：/var/folders 是系统临时目录，
        // 自检与正常使用都会在那里建沙箱目录。
        let blockedPrefixes = ["/system/", "/library/", "/usr/", "/bin/", "/sbin/", "/applications/",
                               "/etc/", "/private/etc/", "/private/var/db/", "/private/var/vm/",
                               "/var/db/", "/var/vm/"]
        if blockedPrefixes.contains(where: { p.hasPrefix($0) }) { return false }
        return true
    }

    public static func validateReadOnly(_ args: [String]) throws {
        guard isReadOnly(args) else {
            // analyze 的不合法路径要给出可操作的错误，而不是笼统的「非只读命令」。
            if args.first == "analyze", args.count >= 3, !isSafeAnalyzePath(args[2]) {
                throw MoleSafetyError.invalidAnalyzePath(args[2])
            }
            throw MoleSafetyError.notReadOnly(args)
        }
    }

    /// 只做单引号转义，用于生成给 Terminal.app 的命令；参数永不拼接进 shell 之外。
    public static func shellQuoted(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    public static func commandLine(_ args: [String], executable: String = "mo") -> String {
        ([executable] + args).map(shellQuoted).joined(separator: " ")
    }
}

/// 「在终端执行」动作：MoleDesk 只负责把用户送到 Mole 自己的交互确认界面。
public enum TerminalAction {
    case clean
    case uninstall(String)
    case optimize
    case purge
    case installer
    case slim
    case whitelist
    case purgePaths
    case update
    case touchID
    case analyze(String)

    public var arguments: [String] {
        switch self {
        case .clean: return ["clean"]
        case .uninstall(let app): return ["uninstall", app]
        case .optimize: return ["optimize"]
        case .purge: return ["purge"]
        case .installer: return ["installer"]
        case .slim: return ["slim"]
        case .whitelist: return ["clean", "--whitelist"]
        case .purgePaths: return ["purge", "--paths"]
        case .update: return ["update"]
        case .touchID: return ["touchid"]
        case .analyze(let p): return ["analyze", p]
        }
    }

    public var isDestructive: Bool {
        switch self {
        case .clean, .uninstall, .optimize, .purge, .installer, .slim, .whitelist, .purgePaths, .update, .touchID, .analyze:
            return true
        }
    }

    public var title: String {
        switch self {
        case .clean: return L10n.t(.actionClean)
        case .uninstall: return L10n.t(.actionUninstall)
        case .optimize: return L10n.t(.actionOptimize)
        case .purge: return L10n.t(.actionPurge)
        case .installer: return L10n.t(.actionInstaller)
        case .slim: return L10n.t(.actionSlim)
        case .whitelist: return L10n.t(.actionWhitelist)
        case .purgePaths: return L10n.t(.actionPurgePaths)
        case .update: return L10n.t(.actionUpdate)
        case .touchID: return L10n.t(.actionTouchID)
        case .analyze: return L10n.t(.actionAnalyze)
        }
    }

    public var shellLine: String { MoleSafety.commandLine(arguments) }
}

// MARK: - 用户设置

public final class MoleSettings {
    public static let shared = MoleSettings()
    private let defaults: UserDefaults

    public init(suite: String = "com.frank.moledesk.preferences") {
        self.defaults = UserDefaults(suiteName: suite) ?? .standard
        defaults.register(defaults: [
            "customBinaryPath": "",
            "defaultAnalyzePath": NSHomeDirectory() + "/Downloads",
            "allowInAppExecution": false,
            "timeoutScale": 1.0,
            "selectedTab": "overview",
            "appLanguage": "system",
        ])
    }

    public var customBinaryPath: String {
        get { defaults.string(forKey: "customBinaryPath") ?? "" }
        set { defaults.set(newValue, forKey: "customBinaryPath") }
    }
    public var defaultAnalyzePath: String {
        get { defaults.string(forKey: "defaultAnalyzePath") ?? NSHomeDirectory() + "/Downloads" }
        set { defaults.set(newValue, forKey: "defaultAnalyzePath") }
    }
    /// 永远默认为 false：App 内不执行破坏性命令。
    public var allowInAppExecution: Bool {
        get { defaults.bool(forKey: "allowInAppExecution") }
        set { defaults.set(newValue, forKey: "allowInAppExecution") }
    }
    public var timeoutScale: Double {
        get { let v = defaults.double(forKey: "timeoutScale"); return v > 0 ? v : 1.0 }
        set { defaults.set(newValue, forKey: "timeoutScale") }
    }
    public var selectedTab: String {
        get { defaults.string(forKey: "selectedTab") ?? "overview" }
        set { defaults.set(newValue, forKey: "selectedTab") }
    }
    /// "system" 跟随系统，其余为语言包 code（en / zh-Hans / zh-Hant …）。
    public var appLanguage: String {
        get { defaults.string(forKey: "appLanguage") ?? "system" }
        set { defaults.set(newValue, forKey: "appLanguage") }
    }

    public func resolvedBinary() -> String? {
        MoleBinary.resolve(customPath: customBinaryPath.isEmpty ? nil : customBinaryPath)
    }
}
