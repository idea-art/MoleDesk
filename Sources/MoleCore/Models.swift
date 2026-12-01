import Foundation

// MARK: - 宽松 JSON 取值
// Mole 的 JSON 由 Bash + Go 混合生成，字段可能缺失或类型随版本漂移。
// 统一走可选取值 + 降级，绝不因为一个字段变化让整个页面崩掉。

public typealias JSONDict = [String: Any]

public extension Dictionary where Key == String, Value == Any {
    func string(_ key: String) -> String? { self[key] as? String }
    func number(_ key: String) -> Double? { (self[key] as? NSNumber)?.doubleValue }
    func integer(_ key: String) -> Int64? { (self[key] as? NSNumber)?.int64Value }
    func boolean(_ key: String) -> Bool? { (self[key] as? NSNumber)?.boolValue }
    func object(_ key: String) -> JSONDict? { self[key] as? JSONDict }
    func objects(_ key: String) -> [JSONDict]? { self[key] as? [JSONDict] }
    func anyArray(_ key: String) -> [Any]? { self[key] as? [Any] }
}

// MARK: - 进程执行结果

public struct CommandResult: Sendable {
    public let stdout: String
    public let stderr: String
    public let exitCode: Int32
    public let timedOut: Bool
    public let cancelled: Bool
    public let duration: TimeInterval
    public let byteCapReached: Bool

    public init(stdout: String, stderr: String, exitCode: Int32,
                timedOut: Bool, cancelled: Bool, duration: TimeInterval,
                byteCapReached: Bool) {
        self.stdout = stdout
        self.stderr = stderr
        self.exitCode = exitCode
        self.timedOut = timedOut
        self.cancelled = cancelled
        self.duration = duration
        self.byteCapReached = byteCapReached
    }

    /// Mole 的 optimize --dry-run 实测会返回 rc=1 但输出完整。
    /// 因此「有可用输出 && 没超时 && 没被取消」即视为数据可用。
    public var hasUsableOutput: Bool {
        !timedOut && !cancelled && !stdout.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

// MARK: - 系统状态

public struct DiskInfo: Identifiable, Sendable {
    public var id: String { mount }
    public let mount: String
    public let device: String
    public let used: Int64
    public let total: Int64
    public let usedPercent: Double
    public let external: Bool
}

public struct TopProcess: Sendable {
    public let name: String
    public let cpu: Double
    public let memory: Int64
}

public struct StatusSnapshot: Sendable {
    public let collectedAt: String
    public let healthScore: Int
    public let healthMessage: String
    public let cpuUsage: Double
    public let coreCount: Int
    public let memoryUsed: Int64
    public let memoryTotal: Int64
    public let memoryPercent: Double
    public let memoryPressure: String
    public let swapUsed: Int64
    public let disks: [DiskInfo]
    public let trashSize: Int64
    public let uptime: String
    public let host: String
    public let hardwareModel: String
    public let cpuModel: String
    public let totalRAM: String
    public let osVersion: String
    public let topProcesses: [TopProcess]

    public var primaryDisk: DiskInfo? {
        disks.first { $0.mount == "/" } ?? disks.first { !$0.external } ?? disks.first
    }
}

// MARK: - 磁盘分析

public struct AnalyzeEntry: Identifiable, Sendable {
    public var id: String { path }
    public let name: String
    public let path: String
    public let size: Int64
    public let isDir: Bool
    public let scanStatus: String
}

public struct AnalyzeResult: Sendable {
    public let path: String
    public let entries: [AnalyzeEntry]
    public let totalSize: Int64
    public let totalFiles: Int
    public let scanStatus: String
    public let overview: Bool
}

// MARK: - 历史记录

public struct HistorySession: Identifiable, Sendable {
    public var id: String { "\(command)-\(startedAt)-\(runId)" }
    public let command: String
    public let runId: String
    public let startedAt: String
    public let endedAt: String
    public let items: Int
    public let size: String
    public let operationCount: Int
    public let failedTasks: Int
    public let removed: Int
    public let trashed: Int
}

public struct HistoryDeletion: Identifiable, Sendable {
    public var id: String { "\(timestamp)-\(path)" }
    public let timestamp: String
    public let mode: String
    public let status: String
    public let sizeKB: Int64
    public let path: String
}

public struct HistoryResult: Sendable {
    public let sessions: [HistorySession]
    public let deletions: [HistoryDeletion]
    public let operationsLog: String
    public let deletionsLog: String
}

// MARK: - 应用卸载

public struct InstalledApp: Identifiable, Sendable {
    public var id: String { path }
    public let name: String
    public let bundleID: String
    public let source: String
    public let uninstallName: String
    public let path: String
    public let size: String
}

// MARK: - 清理预览

public struct CleanItem: Identifiable, Sendable, Equatable {
    public let id: String
    public let section: String
    public let path: String
    public let sizeBytes: Int64
    public let sizeKnown: Bool
    public var selected: Bool

    public init(section: String, path: String, sizeBytes: Int64, sizeKnown: Bool, selected: Bool = false) {
        self.id = "\(section)|\(path)"
        self.section = section
        self.path = path
        self.sizeBytes = sizeBytes
        self.sizeKnown = sizeKnown
        self.selected = selected
    }
}

public struct CleanPreview: Sendable {
    public var items: [CleanItem]
    public let generatedAt: Date
    public let potentialSpaceText: String
    public let itemCountText: String
    public let sourceFile: String
    public let rawOutput: String

    public var selectedBytes: Int64 {
        items.filter(\.selected).reduce(Int64(0)) { $0 + $1.sizeBytes }
    }
    public var totalBytes: Int64 {
        items.reduce(Int64(0)) { $0 + $1.sizeBytes }
    }
    public var sections: [String] {
        var seen = Set<String>()
        return items.compactMap { seen.insert($0.section).inserted ? $0.section : nil }
    }
}

// MARK: - 文本预览（optimize / purge / installer / slim / uninstall）

public struct TextPreview: Sendable {
    public let commandLabel: String
    public let rawOutput: String
    public let generatedAt: Date
    public let usable: Bool
}
