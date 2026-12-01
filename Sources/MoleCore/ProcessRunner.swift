import Foundation
import Darwin

/// 按需启动 Mole 子进程；无常驻、无轮询、无后台定时器。
/// 关键约束：stdin 立即 EOF（防止 Mole 进入 TUI 等待输入）、输出有上限、
/// 超时先 SIGTERM 后 SIGKILL、取消可打断、结束后回收所有句柄。
public final class MoleProcessRunner {

    public static let outputCapBytes = 8 * 1024 * 1024

    private let lock = NSLock()
    private let executablePath: String
    private var currentProcess: Process?
    private var cancelRequested = false
    /// 「正在执行」必须在同一次加锁内检查并置位，否则并发调用会同时通过检查。
    private var busy = false

    public init(executablePath: String) {
        self.executablePath = executablePath
    }

    public convenience init?(settings: MoleSettings = .shared) {
        guard let p = settings.resolvedBinary() else { return nil }
        self.init(executablePath: p)
    }

    public func cancel() {
        lock.lock()
        cancelRequested = true
        let p = currentProcess
        lock.unlock()
        if let p, p.isRunning { Self.terminateTree(p.processIdentifier, signal: SIGTERM) }
    }

    private func stateLock<T>(_ body: () -> T) -> T {
        lock.lock(); defer { lock.unlock() }
        return body()
    }

    /// 同步执行（调用方负责放到后台队列）。validate=true 时会强制只读白名单校验。
    public func run(_ arguments: [String],
                    timeout: TimeInterval,
                    validate: Bool = true) throws -> CommandResult {
        if validate { try MoleSafety.validateReadOnly(arguments) }
        guard MoleBinary.isExecutable(executablePath) else { throw MoleSafetyError.emptyExecutable }
        // 同一 runner 不允许并发执行：否则 currentProcess / cancelRequested 会互相覆盖。
        let acquired = stateLock { () -> Bool in
            if busy { return false }
            busy = true
            cancelRequested = false
            return true
        }
        guard acquired else { throw MoleSafetyError.alreadyRunning }
        defer { stateLock { busy = false; currentProcess = nil } }

        let start = Date()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = arguments

        var env = ProcessInfo.processInfo.environment
        env["NO_COLOR"] = "1"
        env["TERM"] = "dumb"
        env["LC_ALL"] = "en_US.UTF-8"
        env["MOLE_GUI"] = "1"
        process.environment = env

        // stdin 立即 EOF：绝不让子进程停在交互菜单上。
        // 句柄必须由本类持有并在 cleanup 关闭：否则每次 run() 泄漏 1 个 fd
        // （实测 30 次调用 fd 从 9 涨到 39，最终进程创建会整体失败）。
        var stdinHandle: FileHandle?
        if let devNull = FileHandle(forReadingAtPath: "/dev/null") {
            process.standardInput = devNull
            stdinHandle = devNull
        } else {
            let p = Pipe(); process.standardInput = p
            try? p.fileHandleForWriting.close()
        }

        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe

        var outData = Data()
        var errData = Data()
        var outCapped = false
        var errCapped = false
        let dataLock = NSLock()
        let cap = Self.outputCapBytes

        outPipe.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            guard !chunk.isEmpty else { return }
            dataLock.lock(); defer { dataLock.unlock() }
            if outData.count < cap { outData.append(chunk) } else { outCapped = true }
        }
        errPipe.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            guard !chunk.isEmpty else { return }
            dataLock.lock(); defer { dataLock.unlock() }
            if errData.count < cap { errData.append(chunk) } else { errCapped = true }
        }

        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }

        stateLock { currentProcess = process }

        do {
            try process.run()
        } catch {
            cleanup(process, outPipe, errPipe, stdinHandle)
            throw error
        }

        // 看门狗：超时或用户取消 → SIGTERM，再留 2s 宽限，仍活着则 SIGKILL。
        // timedOut / cancelled 会被看门狗线程和调用线程同时读写，必须经由加锁的 RunState。
        let state = RunState()
        let watchdogQueue = DispatchQueue(label: "com.frank.moledesk.watchdog")
        let watchdog = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let cancelled = self.stateLock { self.cancelRequested }
            if cancelled { state.markCancelled() } else { state.markTimedOut() }
            if process.isRunning { Self.terminateTree(process.processIdentifier, signal: SIGTERM) }
        }
        watchdogQueue.asyncAfter(deadline: .now() + max(timeout, 0.1), execute: watchdog)

        _ = finished.wait(timeout: .now() + max(timeout, 0.1) + 2.2)
        watchdog.cancel()

        if process.isRunning {
            Self.terminateTree(process.processIdentifier, signal: SIGKILL)
            _ = finished.wait(timeout: .now() + 1.0)
        }

        cleanup(process, outPipe, errPipe, stdinHandle)

        dataLock.lock()
        let stdout = String(decoding: outData, as: UTF8.self)
        let stderr = String(decoding: errData, as: UTF8.self)
        let capped = outCapped || errCapped
        dataLock.unlock()

        // 取消标志可能在 wait 返回后才被置位（边界情况），统一收口。
        if stateLock({ cancelRequested }) { state.markCancelled() }
        let flags = state.snapshot()

        return CommandResult(
            stdout: stdout,
            stderr: stderr,
            exitCode: process.isRunning ? -1 : process.terminationStatus,
            timedOut: flags.timedOut && !flags.cancelled,
            cancelled: flags.cancelled,
            duration: Date().timeIntervalSince(start),
            byteCapReached: capped
        )
    }

    private func cleanup(_ process: Process, _ out: Pipe, _ err: Pipe, _ stdinHandle: FileHandle?) {
        process.terminationHandler = nil
        out.fileHandleForReading.readabilityHandler = nil
        err.fileHandleForReading.readabilityHandler = nil
        try? out.fileHandleForReading.close()
        try? err.fileHandleForReading.close()
        // 父进程持有的写端也要关，否则 Pipe 缓冲区与 fd 会一直留在本进程。
        try? out.fileHandleForWriting.close()
        try? err.fileHandleForWriting.close()
        try? stdinHandle?.close()
    }

    // MARK: - 子进程树终止
    // `mo` 是 Bash 脚本，会再拉起 status-go / analyze-go。只 kill 直接子进程会留孤儿
    // （实测 App 退出后残留 2 个 Mole 进程），必须按父子关系递归终止。

    private static let PROC_ALL_PIDS: UInt32 = 1
    private static let PROC_PIDTBSDINFO: Int32 = 3

    private static func allPids() -> [pid_t] {
        var buf = [UInt8](repeating: 0, count: 4096 * 4)
        let n = proc_listpids(PROC_ALL_PIDS, 0, &buf, Int32(buf.count))
        guard n > 0 else { return [] }
        let count = Int(n) / MemoryLayout<pid_t>.size
        return buf.withUnsafeBytes { raw in
            (0..<count).map { raw.load(fromByteOffset: $0 * MemoryLayout<pid_t>.size, as: pid_t.self) }
                .filter { $0 > 0 }
        }
    }

    private static func parentPid(of pid: pid_t) -> pid_t {
        var buf = [UInt8](repeating: 0, count: 256)
        let n = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &buf, Int32(buf.count))
        guard n >= 24 else { return 0 }
        return buf.withUnsafeBytes { pid_t($0.load(fromByteOffset: 16, as: UInt32.self)) }
    }

    static func descendants(of root: pid_t) -> [pid_t] {
        var children: [pid_t: [pid_t]] = [:]
        for pid in allPids() {
            let parent = parentPid(of: pid)
            if parent > 0 { children[parent, default: []].append(pid) }
        }
        var out: [pid_t] = []
        var queue = [root]
        while let current = queue.popLast() {
            for child in children[current] ?? [] {
                out.append(child)
                queue.append(child)
            }
        }
        return out
    }

    static func terminateTree(_ root: pid_t, signal sig: Int32) {
        for child in descendants(of: root) { kill(child, sig) }
        kill(root, sig)
    }
}

/// 看门狗线程与调用线程共享的「结束原因」。直接读写 var 是数据竞争，
/// 极端情况下会把「超时」误判成「用户取消」或反之。
private final class RunState: @unchecked Sendable {
    private let lock = NSLock()
    private var timedOut = false
    private var cancelled = false

    func markTimedOut() { lock.lock(); timedOut = true; lock.unlock() }
    func markCancelled() { lock.lock(); cancelled = true; lock.unlock() }

    func snapshot() -> (timedOut: Bool, cancelled: Bool) {
        lock.lock(); defer { lock.unlock() }
        return (timedOut, cancelled)
    }
}

// MARK: - 高层只读服务（UI 与自检共用）

public final class MoleService {
    public let executablePath: String
    private let runner: MoleProcessRunner
    private let timeoutScale: Double

    public init?(settings: MoleSettings = .shared) {
        guard let p = settings.resolvedBinary() else { return nil }
        self.executablePath = p
        self.runner = MoleProcessRunner(executablePath: p)
        self.timeoutScale = settings.timeoutScale
    }

    public init(executablePath: String, timeoutScale: Double = 1.0) {
        self.executablePath = executablePath
        self.runner = MoleProcessRunner(executablePath: executablePath)
        self.timeoutScale = timeoutScale
    }

    public func cancel() { runner.cancel() }

    @discardableResult
    public func run(_ command: ReadOnlyCommand) throws -> CommandResult {
        try runner.run(command.arguments, timeout: command.timeout * timeoutScale)
    }

    public func status() throws -> (StatusSnapshot?, CommandResult) {
        let r = try run(.status)
        return (MoleParser.parseStatus(r.stdout), r)
    }

    public func analyze(_ path: String) throws -> (AnalyzeResult?, CommandResult) {
        let r = try run(.analyze(path))
        return (MoleParser.parseAnalyze(r.stdout), r)
    }

    public func history(limit: Int = 100) throws -> (HistoryResult?, CommandResult) {
        let r = try run(.history(limit))
        return (MoleParser.parseHistory(r.stdout), r)
    }

    public func appList() throws -> ([InstalledApp], CommandResult) {
        let r = try run(.appList)
        return (MoleParser.parseAppList(r.stdout), r)
    }

    public func cleanPreview() throws -> (CleanPreview?, CommandResult) {
        let started = Date()
        let r = try run(.previewClean)
        let listPath = NSHomeDirectory() + "/.config/mole/clean-list.txt"
        // 超时/取消时必须丢弃旧清单：Mole 在流程末端才写 clean-list.txt，
        // 命令未完成时读到的是上一次扫描结果，会被误当成本次预览。
        guard r.hasUsableOutput else { return (nil, r) }
        let attrs = try? FileManager.default.attributesOfItem(atPath: listPath)
        guard let mtime = attrs?[.modificationDate] as? Date,
              mtime >= started.addingTimeInterval(-2) else { return (nil, r) }
        let items = MoleParser.parseCleanList(at: listPath)
        let (space, count) = MoleParser.parseCleanSummary(r.stdout)
        let preview = CleanPreview(
            items: items,
            generatedAt: Date(),
            potentialSpaceText: space,
            itemCountText: count,
            sourceFile: listPath,
            rawOutput: MoleFormat.stripANSI(r.stdout)
        )
        return (items.isEmpty ? nil : preview, r)
    }

    public func textPreview(_ command: ReadOnlyCommand) throws -> TextPreview {
        let r = try run(command)
        return TextPreview(
            commandLabel: command.title,
            rawOutput: MoleFormat.stripANSI(r.stdout),
            generatedAt: Date(),
            usable: r.hasUsableOutput
        )
    }
}
