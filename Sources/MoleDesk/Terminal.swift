import AppKit
import Darwin
import Foundation
import MoleCore

// MARK: - 设计说明
//
// 「在终端执行」不再跳到 Terminal.app 开新窗口，而是在主窗口右侧滑出一个内置终端面板。
//
// 关键约束：
// 1. 不改安全模型——MoleDesk 仍然不自己执行破坏性命令。这里只是把一个 PTY 交给
//    Mole，`mo clean` 依旧在它自己的交互确认界面里逐项询问。面板只负责「托管终端」。
// 2. 不引第三方依赖——PTY 用 forkpty(3)，字符格用一个够用的迷你终端模拟器
//    （光标移动 / 清屏 / 清行 / SGR 颜色 / 备用屏忽略），覆盖 Mole 的菜单重绘方式。
// 3. 低开销——输出按 64ms 合批，文本只重建末尾 800 行；空闲时零定时器、零轮询。

// MARK: - PTY 会话

/// 一条 zsh -lc 子进程 + 它的伪终端。
/// 读写都在一条串行 IO 队列上，UI 只通过回调拿字符串。
final class PTYSession {
    private static let registry = NSHashTable<PTYSession>.weakObjects()

    private(set) var pid: pid_t = 0
    private var master: Int32 = -1
    private var readSource: DispatchSourceRead?
    private var processSource: DispatchSourceProcess?
    private var exited = false
    private var stopRequested = false
    private let io = DispatchQueue(label: "com.frank.moledesk.pty", qos: .userInitiated)
    private let lock = NSLock()
    private var pendingBytes = Data()

    private(set) var isRunning = false
    /// 输出回调可能在 IO 队列上，调用方自己切主线程。
    var onOutput: ((String) -> Void)?
    var onExit: ((Int32) -> Void)?

    var cols = 96
    var rows = 32

    // MARK: 启动

    @discardableResult
    func start(command: String, cols: Int, rows: Int) -> Bool {
        guard master < 0, pid == 0 else { return false }
        self.cols = max(20, cols)
        self.rows = max(8, rows)

        // 所有可能分配内存的准备都放在 fork 之前：fork 之后只允许 async-signal-safe 调用。
        let shell = "/bin/zsh"
        // rc 文件跑完之后再前置一次 PATH：/etc/zprofile 的 path_helper 会按 /etc/paths
        // 重排，把 x86 的 /usr/local/bin 顶到前面。mo 的 cask 检测就是被那个迁移遗留的
        // 旧 Homebrew 拖死的（实测：报 unknown or unsupported macOS version 后直接中止，
        // 一个文件都不删，用户看到的就是「命令没执行」）。
        let shellCommand = TerminalEnvironment.shellCommand(command)
        let argvStrings = [shell, "-lc", shellCommand]
        let envStrings = TerminalEnvironment.entries()

        var argv: [UnsafeMutablePointer<CChar>?] = argvStrings.map(Self.cString)
        argv.append(nil)
        var envp: [UnsafeMutablePointer<CChar>?] = envStrings.map(Self.cString)
        envp.append(nil)

        var window = winsize(ws_row: UInt16(self.rows), ws_col: UInt16(self.cols),
                             ws_xpixel: 0, ws_ypixel: 0)
        var fd: Int32 = -1
        let child = forkpty(&fd, nil, nil, &window)

        if child == 0 {
            // 子进程：只做 execve，失败就直接 _exit（绝不回到 Cocoa 运行时）。
            //
            // fork 会把调用线程的信号掩码和信号处置一起继承过去，Cocoa App 里这两样
            // 都不是默认值（GUI 进程会屏蔽一批信号，框架也会忽略 SIGPIPE 之类）。
            // 实测后果非常隐蔽：Mole 的 uninstall 收尾时 `kill -TERM <spinner>`，
            // TERM 在子进程里被屏蔽，spinner 杀不掉、`wait` 永远不返回，
            // 面板就卡在 “Finalizing list...” —— 看起来像命令没执行。
            // 这里把掩码和处置都恢复成终端里的默认值，只做 async-signal-safe 调用。
            var empty = sigset_t()
            sigemptyset(&empty)
            sigprocmask(SIG_SETMASK, &empty, nil)
            for sig in [SIGTERM, SIGINT, SIGQUIT, SIGHUP, SIGCHLD,
                        SIGTSTP, SIGTTIN, SIGTTOU, SIGPIPE, SIGWINCH] {
                var action = sigaction()
                action.__sigaction_u.__sa_handler = SIG_DFL
                sigemptyset(&action.sa_mask)
                sigaction(sig, &action, nil)
            }
            _ = chdir(NSHomeDirectory())
            execve(shell, argv, envp)
            _exit(127)
        }

        argv.forEach { free($0) }
        envp.forEach { free($0) }

        guard child > 0, fd >= 0 else { return false }

        // 必须置为非阻塞：DispatchSourceRead 的 handler 在一条串行队列上，
        // 阻塞式 read 会把这条队列连同后续 write 一起卡死（实测输入送不进去）。
        _ = fcntl(fd, F_SETFL, O_NONBLOCK)

        pid = child
        master = fd
        isRunning = true
        exited = false
        stopRequested = false
        Self.registry.add(self)
        startReading(fd)
        return true
    }

    private static func cString(_ s: String) -> UnsafeMutablePointer<CChar>? {
        s.withCString { strdup($0) }
    }

    private func startReading(_ fd: Int32) {
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: io)
        source.setEventHandler { [weak self] in self?.drain() }
        source.setCancelHandler { close(fd) }
        readSource = source
        source.resume()

        // 只靠 read() 返回 EIO/0 判断结束是不够的：Mole 的 uninstall 会把元数据刷新
        // 子进程 disown 掉，孙进程仍然持有这个 pty，EOF 永远不会到。实测后果是
        // 命令早就退出了，面板却一直显示「运行中」，用户以为命令根本没执行。
        // 所以要直接盯子进程本身：它一退出就收尾，不等 EOF。
        guard pid > 0 else { return }
        let exitSource = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: io)
        exitSource.setEventHandler { [weak self] in self?.childExited() }
        processSource = exitSource
        exitSource.resume()
    }

    /// 子进程（zsh）退出：先把 pty 里剩下的输出抽干，再收尾。
    /// 残留的孙进程之后写 pty 会拿到 EIO——面板已经结束，这符合预期。
    private func childExited() {
        drain()
        finish()
    }

    // MARK: 读

    private func drain() {
        var buffer = [UInt8](repeating: 0, count: 65536)
        while true {
            let n = read(master, &buffer, buffer.count)
            if n > 0 {
                pendingBytes.append(contentsOf: buffer[0..<n])
                emitDecoded()
            } else if n == 0 {
                finish()
                return
            } else {
                if errno == EAGAIN || errno == EWOULDBLOCK { return }
                if errno == EINTR { continue }
                // 子进程退出时伪终端返回 EIO，这是正常结束而不是错误。
                finish()
                return
            }
        }
    }

    /// UTF-8 可能被 64KB 边界切开：只解码完整前缀，残缺的几字节留到下一轮。
    private func emitDecoded() {
        guard !pendingBytes.isEmpty else { return }
        if let text = String(data: pendingBytes, encoding: .utf8) {
            pendingBytes.removeAll(keepingCapacity: true)
            if !text.isEmpty { onOutput?(text) }
            return
        }
        var keep = 0
        while keep < 3, keep < pendingBytes.count {
            let cut = pendingBytes.count - keep
            if let text = String(data: pendingBytes.prefix(cut), encoding: .utf8) {
                pendingBytes.removeFirst(cut)
                if !text.isEmpty { onOutput?(text) }
                return
            }
            keep += 1
        }
        // 整段都不是合法 UTF-8：按替换字符吞掉，避免无限堆积。
        pendingBytes.removeAll(keepingCapacity: true)
        onOutput?("\u{FFFD}")
    }

    // MARK: 写

    func write(_ text: String) {
        guard !text.isEmpty else { return }
        let bytes = Array(text.utf8)
        io.async { [weak self] in
            guard let self else { return }
            let fd = self.master
            guard fd >= 0 else { return }
            bytes.withUnsafeBufferPointer { buf in
                guard let base = buf.baseAddress else { return }
                var offset = 0
                var spins = 0
                while offset < buf.count {
                    let n = Darwin.write(fd, base + offset, buf.count - offset)
                    if n > 0 {
                        offset += n
                        spins = 0
                    } else if n < 0 && (errno == EAGAIN || errno == EWOULDBLOCK) {
                        // 非阻塞 fd 写满时等一下可写，最多约 1s，绝不无限阻塞 IO 队列。
                        spins += 1
                        if spins > 50 { return }
                        var pfd = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
                        _ = poll(&pfd, 1, 20)
                    } else if n < 0 && errno == EINTR {
                        continue
                    } else {
                        return
                    }
                }
            }
        }
    }

    func resize(cols: Int, rows: Int) {
        guard master >= 0 else { return }
        self.cols = max(20, cols)
        self.rows = max(8, rows)
        var window = winsize(ws_row: UInt16(self.rows), ws_col: UInt16(self.cols),
                             ws_xpixel: 0, ws_ypixel: 0)
        _ = ioctl(master, TIOCSWINSZ, &window)
        if pid > 0 { kill(pid, SIGWINCH) }
    }

    // MARK: 结束

    /// 先 Ctrl-C 让 Mole 自己收尾，再对整个进程组发 SIGHUP；仍不退出才 SIGKILL。
    /// forkpty 的子进程是会话首进程，pgid == pid，所以 `kill(-pid, …)` 能带走它的所有子进程。
    func terminate(gracePeriod: TimeInterval = 1.2) {
        guard isRunning, pid > 0 else { return }
        stopRequested = true
        write("\u{03}")
        let child = pid
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + gracePeriod) { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let alive = self.isRunning
            self.lock.unlock()
            guard alive else { return }
            kill(-child, SIGHUP)
            usleep(350_000)
            self.lock.lock()
            let stillAlive = self.isRunning
            self.lock.unlock()
            if stillAlive { kill(-child, SIGKILL) }
        }
    }

    static func terminateAll() {
        for session in registry.allObjects { session.terminate(gracePeriod: 0.2) }
    }

    private var exitReported = false

    private func finish() {
        lock.lock()
        if exited {
            lock.unlock()
            return
        }
        exited = true
        isRunning = false
        let wasStopped = stopRequested
        lock.unlock()

        readSource?.cancel()
        readSource = nil
        processSource?.cancel()
        processSource = nil

        // 子进程已退出或正在退出：在专用队列上阻塞回收，不占用主线程。
        var status: Int32 = 0
        if pid > 0 { waitpid(pid, &status, 0) }
        let code = Self.exitCode(status)

        guard !exitReported else { return }
        exitReported = true

        let mapped: Int32 = wasStopped ? -1 : code
        DispatchQueue.main.async { [weak self] in
            self?.onExit?(mapped)
        }
    }

    private static func exitCode(_ status: Int32) -> Int32 {
        if status & 0x7f == 0 { return (status >> 8) & 0xff }
        return -(status & 0x7f)
    }
}

// MARK: - 子进程环境

enum TerminalEnvironment {
    /// GUI 进程从 Finder 启动时 PATH 很短，而 Mole 依赖 Homebrew 路径。
    /// 这里显式补齐常见目录，并给出 TERM/COLORTERM，让 Mole 输出颜色而不是降级成纯文本。
    /// 把可用的 Homebrew 前缀塞到 PATH 最前面（和用户 .zshrc 里的偏好一致）。
    /// 只在对应 brew 真的存在时才加，Intel 机器上自然退化成 /usr/local。
    static var pathPrefix: String? {
        for prefix in ["/opt/homebrew/bin:/opt/homebrew/sbin", "/usr/local/bin:/usr/local/sbin"] {
            guard let bin = prefix.components(separatedBy: ":").first else { continue }
            if FileManager.default.isExecutableFile(atPath: bin + "/brew") { return prefix }
        }
        return nil
    }

    static func shellCommand(_ command: String) -> String {
        guard let prefix = pathPrefix else { return command }
        return "export PATH=\"\(prefix):$PATH\"\n" + command
    }

    static func entries() -> [String] {
        var env = ProcessInfo.processInfo.environment
        let basePath = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        if let existing = env["PATH"], !existing.isEmpty {
            env["PATH"] = basePath + ":" + existing
        } else {
            env["PATH"] = basePath
        }
        env["TERM"] = "xterm-256color"
        env["COLORTERM"] = "truecolor"
        env["TERM_PROGRAM"] = "MoleDesk"
        env["TERM_PROGRAM_VERSION"] = AppVersion.current
        // 保证 UTF-8：Mole 的输出里有中文与 emoji，C locale 下会乱码。
        if env["LANG"]?.contains("UTF-8") != true { env["LANG"] = "en_US.UTF-8" }
        env["LC_ALL"] = env["LC_ALL"] ?? env["LANG"] ?? "en_US.UTF-8"
        env["SHELL"] = env["SHELL"] ?? "/bin/zsh"
        env["HOME"] = NSHomeDirectory()
        env["MOLE_MANAGED_ALT_SCREEN"] = "1"
        return env.map { "\($0.key)=\($0.value)" }.sorted()
    }
}

// MARK: - 迷你终端模拟器
//
// 只实现 Mole 实际会用到的那一小部分：光标定位、清屏/清行、SGR 颜色、
// 以及 `\r` 覆盖当前行（进度条）。刻意不做备用屏切换——保留完整输出比
// 「还原屏幕」更适合一个可以被回滚阅读的面板。

struct TerminalStyle: Hashable {
    /// -1 = 默认前景；0…255 = xterm 调色板；≥ 0x1000000 = 打包 RGB。
    var color: Int32 = -1
    var bold = false
    var dim = false
    var reverse = false

    static let packedFlag: Int32 = 0x1000000

    static func packed(_ r: Int, _ g: Int, _ b: Int) -> Int32 {
        packedFlag | Int32((r & 0xff) << 16 | (g & 0xff) << 8 | (b & 0xff))
    }
}

struct TerminalScreen {
    struct Cell {
        var scalar: Unicode.Scalar
        var style: TerminalStyle
    }

    private enum ParserState { case ground, escape, charset, csi, osc, oscEscape }

    private(set) var lines: [[Cell]] = [[]]
    private var row = 0
    private var col = 0
    private var style = TerminalStyle()
    private var state: ParserState = .ground
    private var csi = ""
    private let maxLines: Int

    init(maxLines: Int = 3000) {
        self.maxLines = maxLines
    }

    var lineCount: Int { lines.count }

    mutating func reset() {
        lines = [[]]
        row = 0
        col = 0
        style = TerminalStyle()
        state = .ground
        csi = ""
    }

    // MARK: 解析

    mutating func feed(_ text: String) {
        for scalar in text.unicodeScalars { consume(scalar) }
    }

    private mutating func consume(_ u: Unicode.Scalar) {
        switch state {
        case .ground:
            switch u.value {
            case 0x1B: state = .escape
            case 0x0D: col = 0
            case 0x0A: newline()
            case 0x08: if col > 0 { col -= 1 }
            case 0x09: col = ((col / 8) + 1) * 8
            case 0x07: break
            default:
                if u.value < 0x20 { break }
                put(u)
            }
        case .escape:
            switch u.value {
            case 0x5B: state = .csi; csi = ""            // [
            case 0x5D: state = .osc                       // ]
            case 0x28, 0x29, 0x23, 0x25: state = .charset // ( ) # %
            default: state = .ground                      // ESC 7 / 8 / = / > 等
            }
        case .charset:
            state = .ground
        case .csi:
            let v = u.value
            if v >= 0x20 && v <= 0x3F {
                if csi.count < 32 { csi.unicodeScalars.append(u) }
            } else if v >= 0x40 && v <= 0x7E {
                executeCSI(final: u)
                state = .ground
            } else {
                state = .ground
            }
        case .osc:
            if u.value == 0x07 { state = .ground }
            else if u.value == 0x1B { state = .oscEscape }
        case .oscEscape:
            state = (u.value == 0x5C) ? .ground : .osc     // ESC \
        }
    }

    private mutating func executeCSI(final: Unicode.Scalar) {
        var body = csi
        if body.hasPrefix("?") || body.hasPrefix(">") || body.hasPrefix("!") {
            body.removeFirst()          // 私有模式（含 1049 备用屏）：忽略
        }
        let params: [Int] = body.split(separator: ";", omittingEmptySubsequences: false)
            .map { Int($0) ?? 0 }
        let n = params.first ?? 0

        switch final {
        case "A": moveRow(-max(1, n))
        case "B": moveRow(max(1, n))
        case "C": col += max(1, n)
        case "D": col = max(0, col - max(1, n))
        case "E": moveRow(max(1, n)); col = 0
        case "F": moveRow(-max(1, n)); col = 0
        case "G": col = max(0, max(1, n) - 1)
        case "H", "f":
            let targetRow = max(0, (params.first ?? 1) - 1)
            let targetCol = max(0, (params.count > 1 ? params[1] : 1) - 1)
            moveTo(row: targetRow, col: targetCol)
        case "J":
            switch n {
            case 2, 3:
                lines = [[]]; row = 0; col = 0
            case 0:
                truncateBelowCursor()
            default:
                break
            }
        case "K":
            switch n {
            case 1: eraseInLine(0..<col + 1)
            case 2: clearLine()
            default: truncateLine(at: col)
            }
        case "m":
            applySGR(params)
        case "P": deleteChars(at: col, count: max(1, n))
        case "X": eraseInLine(col..<col + max(1, n))
        case "@": insertBlanks(at: col, count: max(1, n))
        default:
            break
        }
    }

    private mutating func applySGR(_ params: [Int]) {
        if params.isEmpty { style = TerminalStyle(); return }
        var i = 0
        while i < params.count {
            let p = params[i]
            switch p {
            case 0: style = TerminalStyle()
            case 1: style.bold = true
            case 2: style.dim = true
            case 7: style.reverse = true
            case 22: style.bold = false; style.dim = false
            case 27: style.reverse = false
            case 30...37: style.color = Int32(p - 30)
            case 39: style.color = -1
            case 90...97: style.color = Int32(p - 90 + 8)
            case 38:
                if i + 2 < params.count, params[i + 1] == 5 {
                    style.color = Int32(clamping: params[i + 2])
                    i += 2
                } else if i + 4 < params.count, params[i + 1] == 2 {
                    style.color = TerminalStyle.packed(params[i + 2], params[i + 3], params[i + 4])
                    i += 4
                }
            default:
                break
            }
            i += 1
        }
    }

    // MARK: 光标与写入

    private mutating func put(_ u: Unicode.Scalar) {
        ensureRow()
        var line = lines[row]
        if col > line.count {
            let blank = Cell(scalar: " ", style: style)
            line.append(contentsOf: repeatElement(blank, count: col - line.count))
        }
        let cell = Cell(scalar: u, style: style)
        if col < line.count { line[col] = cell } else { line.append(cell) }
        lines[row] = line
        col += 1
    }

    private mutating func newline() {
        row += 1
        if row >= lines.count { lines.append([]) }
        col = 0
        trimIfNeeded()
    }

    private mutating func ensureRow() {
        if row >= lines.count {
            lines.append(contentsOf: Array(repeating: [], count: row - lines.count + 1))
        }
    }

    private mutating func moveRow(_ delta: Int) {
        row = max(0, row + delta)
        ensureRow()
    }

    private mutating func moveTo(row targetRow: Int, col targetCol: Int) {
        row = targetRow
        col = targetCol
        ensureRow()
    }

    private mutating func truncateBelowCursor() {
        guard row < lines.count else { return }
        truncateLine(at: col)
        if row + 1 < lines.count { lines.removeSubrange((row + 1)..<lines.count) }
    }

    // 下面几个都先取局部数组再写回：直接 `lines[row][i] = …` 会触发每格一次 COW 复制。

    private mutating func truncateLine(at index: Int) {
        guard row < lines.count else { return }
        var line = lines[row]
        if index < line.count { line.removeSubrange(index..<line.count) }
        lines[row] = line
    }

    private mutating func clearLine() {
        guard row < lines.count else { return }
        lines[row] = []
    }

    private mutating func eraseInLine(_ range: Range<Int>) {
        guard !range.isEmpty, row < lines.count else { return }
        var line = lines[row]
        for i in range where i < line.count {
            line[i] = Cell(scalar: " ", style: TerminalStyle())
        }
        lines[row] = line
    }

    private mutating func deleteChars(at index: Int, count: Int) {
        guard row < lines.count else { return }
        var line = lines[row]
        guard index < line.count else { return }
        line.removeSubrange(index..<min(line.count, index + count))
        lines[row] = line
    }

    private mutating func insertBlanks(at index: Int, count: Int) {
        guard row < lines.count else { return }
        var line = lines[row]
        guard index <= line.count else { return }
        line.insert(contentsOf: Array(repeating: Cell(scalar: " ", style: style), count: count), at: index)
        lines[row] = line
    }

    /// 只保留最后 maxLines 行。一次多删一些，避免每行都 removeFirst 的 O(n) 抖动。
    private mutating func trimIfNeeded() {
        guard lines.count > maxLines + 200 else { return }
        let drop = lines.count - maxLines
        lines.removeFirst(drop)
        row = max(0, row - drop)
    }

    // MARK: 渲染

    func attributedText(limit: Int, palette: TerminalPalette) -> NSAttributedString {
        let start = max(0, lines.count - limit)
        let out = NSMutableAttributedString()
        for i in start..<lines.count {
            if i > start {
                out.append(NSAttributedString(string: "\n", attributes: palette.attributes(for: TerminalStyle())))
            }
            let line = lines[i]
            var end = line.count
            while end > 0, line[end - 1].scalar == " ", line[end - 1].style == TerminalStyle() { end -= 1 }
            var j = 0
            while j < end {
                let runStyle = line[j].style
                var k = j + 1
                while k < end, line[k].style == runStyle { k += 1 }
                var text = ""
                text.unicodeScalars.reserveCapacity(k - j)
                for t in j..<k { text.unicodeScalars.append(line[t].scalar) }
                out.append(NSAttributedString(string: text, attributes: palette.attributes(for: runStyle)))
                j = k
            }
        }
        return out
    }

    /// 纯文本（不含格式），用于「有没有变化」的比较与复制。
    func plainText(limit: Int) -> String {
        let start = max(0, lines.count - limit)
        var out = ""
        for i in start..<lines.count {
            if i > start { out.append("\n") }
            var end = lines[i].count
            while end > 0, lines[i][end - 1].scalar == " ", lines[i][end - 1].style == TerminalStyle() { end -= 1 }
            for t in 0..<end { out.unicodeScalars.append(lines[i][t].scalar) }
        }
        return out
    }
}

// MARK: - 调色板

struct TerminalPalette {
    let text: NSColor
    let background: NSColor
    let font: NSFont
    let boldFont: NSFont
    let paragraph: NSParagraphStyle
    private let colors: [NSColor]

    init(dark: Bool) {
        // 深色沿用企鹅石板底，浅色用冷雾白；两种都给足对比度（正文 ≥ 9:1）。
        background = dark
            ? NSColor(calibratedRed: 0.071, green: 0.086, blue: 0.102, alpha: 1)
            : NSColor(calibratedRed: 0.977, green: 0.984, blue: 0.988, alpha: 1)
        text = dark
            ? NSColor(calibratedRed: 0.902, green: 0.894, blue: 0.863, alpha: 1)
            : NSColor(calibratedRed: 0.157, green: 0.208, blue: 0.243, alpha: 1)
        font = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular)
        boldFont = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .semibold)
        let p = NSMutableParagraphStyle()
        p.lineSpacing = 2
        p.lineBreakMode = .byCharWrapping
        paragraph = p
        colors = dark ? TerminalPalette.darkColors : TerminalPalette.lightColors
    }

    private static let lightColors: [NSColor] = [
        NSColor(calibratedRed: 0.20, green: 0.23, blue: 0.26, alpha: 1), // 0 黑
        NSColor(calibratedRed: 0.72, green: 0.22, blue: 0.20, alpha: 1), // 1 红
        NSColor(calibratedRed: 0.22, green: 0.50, blue: 0.24, alpha: 1), // 2 绿
        NSColor(calibratedRed: 0.60, green: 0.42, blue: 0.06, alpha: 1), // 3 黄
        NSColor(calibratedRed: 0.18, green: 0.36, blue: 0.62, alpha: 1), // 4 蓝
        NSColor(calibratedRed: 0.52, green: 0.26, blue: 0.56, alpha: 1), // 5 品红
        NSColor(calibratedRed: 0.10, green: 0.44, blue: 0.48, alpha: 1), // 6 青
        NSColor(calibratedRed: 0.55, green: 0.58, blue: 0.60, alpha: 1), // 7 白
        NSColor(calibratedRed: 0.42, green: 0.45, blue: 0.48, alpha: 1), // 8 亮黑
        NSColor(calibratedRed: 0.82, green: 0.26, blue: 0.24, alpha: 1), // 9
        NSColor(calibratedRed: 0.18, green: 0.56, blue: 0.28, alpha: 1), // 10
        NSColor(calibratedRed: 0.68, green: 0.48, blue: 0.08, alpha: 1), // 11
        NSColor(calibratedRed: 0.22, green: 0.42, blue: 0.72, alpha: 1), // 12
        NSColor(calibratedRed: 0.60, green: 0.32, blue: 0.64, alpha: 1), // 13
        NSColor(calibratedRed: 0.12, green: 0.50, blue: 0.55, alpha: 1), // 14
        NSColor(calibratedRed: 0.13, green: 0.16, blue: 0.19, alpha: 1), // 15
    ]

    private static let darkColors: [NSColor] = [
        NSColor(calibratedRed: 0.28, green: 0.31, blue: 0.35, alpha: 1),
        NSColor(calibratedRed: 0.90, green: 0.42, blue: 0.38, alpha: 1),
        NSColor(calibratedRed: 0.49, green: 0.78, blue: 0.44, alpha: 1),
        NSColor(calibratedRed: 0.87, green: 0.70, blue: 0.31, alpha: 1),
        NSColor(calibratedRed: 0.45, green: 0.66, blue: 0.92, alpha: 1),
        NSColor(calibratedRed: 0.76, green: 0.55, blue: 0.84, alpha: 1),
        NSColor(calibratedRed: 0.38, green: 0.79, blue: 0.80, alpha: 1),
        NSColor(calibratedRed: 0.80, green: 0.79, blue: 0.75, alpha: 1),
        NSColor(calibratedRed: 0.52, green: 0.56, blue: 0.60, alpha: 1),
        NSColor(calibratedRed: 0.96, green: 0.48, blue: 0.44, alpha: 1),
        NSColor(calibratedRed: 0.58, green: 0.86, blue: 0.52, alpha: 1),
        NSColor(calibratedRed: 0.95, green: 0.78, blue: 0.40, alpha: 1),
        NSColor(calibratedRed: 0.55, green: 0.75, blue: 0.98, alpha: 1),
        NSColor(calibratedRed: 0.84, green: 0.64, blue: 0.92, alpha: 1),
        NSColor(calibratedRed: 0.46, green: 0.87, blue: 0.88, alpha: 1),
        NSColor(calibratedRed: 0.93, green: 0.94, blue: 0.95, alpha: 1),
    ]

    /// xterm 索引 → 颜色：0-15 走调色板，16-231 走 6×6×6 色立方，232-255 是灰阶。
    func color(at index: Int32) -> NSColor {
        if index >= TerminalStyle.packedFlag {
            let v = index - TerminalStyle.packedFlag
            return NSColor(calibratedRed: CGFloat((v >> 16) & 0xff) / 255,
                           green: CGFloat((v >> 8) & 0xff) / 255,
                           blue: CGFloat(v & 0xff) / 255, alpha: 1)
        }
        if index < 0 { return text }
        if index < 16 { return colors[Int(index)] }
        if index < 232 {
            let i = Int(index) - 16
            let steps: [CGFloat] = [0, 95, 135, 175, 215, 255]
            return NSColor(calibratedRed: steps[(i / 36) % 6] / 255,
                           green: steps[(i / 6) % 6] / 255,
                           blue: steps[i % 6] / 255, alpha: 1)
        }
        let level = CGFloat(8 + (Int(index) - 232) * 10) / 255
        return NSColor(calibratedRed: level, green: level, blue: level, alpha: 1)
    }

    func attributes(for style: TerminalStyle) -> [NSAttributedString.Key: Any] {
        var fg = style.color < 0 ? text : color(at: style.color)
        var bg: NSColor? = nil
        if style.reverse {
            bg = fg
            fg = background
        }
        if style.dim { fg = fg.withAlphaComponent(0.62) }
        var attrs: [NSAttributedString.Key: Any] = [
            .font: style.bold ? boldFont : font,
            .foregroundColor: fg,
            .paragraphStyle: paragraph,
        ]
        if let bg { attrs[.backgroundColor] = bg }
        return attrs
    }
}
