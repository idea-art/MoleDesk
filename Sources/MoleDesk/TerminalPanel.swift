import AppKit
import Foundation
import MoleCore

// MARK: - 终端面板（右侧滑出）
//
// 交互约定：
// - 「在终端执行」不再打开 Terminal.app，而是在主窗口右侧滑出这个面板；
// - 面板里跑的是真正的 PTY + zsh，Mole 的交互确认、sudo 密码、方向键菜单都能用；
// - 右上角有关闭按钮；任务仍在运行时关闭会先确认，并按 Ctrl-C → SIGHUP → SIGKILL 收尾。

final class TerminalDrawer: NSView {
    static let preferredWidth: CGFloat = 680
    static let preferredHeight: CGFloat = 620
    static let margin: CGFloat = 18
    static let textLimit = 900          // 只渲染最后 900 行，保证重绘开销恒定

    /// 关闭动画结束后通知持有者释放引用。
    var onDismiss: (() -> Void)?

    private let header = NSStackView()
    private let titleLabel = Theme.label("", size: 12, weight: .semibold)
    private let statusDot = NSView()
    private let statusLabel = Theme.label("", size: 10.5, color: .tertiaryLabelColor)
    private let closeButton = HoverIconButton(symbol: "xmark", pointSize: 11)
    private let divider = NSView()
    /// 常驻命令行：Mole 的扫描输出会用 `\r\x1b[K` 反复覆盖同一行，甚至清屏，
    /// 所以命令不能只写在滚动体里——放在页头下方固定显示，随时可核对。
    private let commandLabel = Theme.label("", size: 10.5, weight: .regular, color: .tertiaryLabelColor)
    private let consoleBox = NSView()
    private let scroll = NSScrollView()
    private let textView = TerminalTextView()
    private let hintLabel = Theme.label(L10n.t(.terminalHint), size: 10, color: .tertiaryLabelColor)

    private var session = PTYSession()
    private var screen = TerminalScreen()
    private var palette = TerminalPalette(dark: false)
    private var lastPlain = ""
    private var pendingOutput = ""
    private var flushScheduled = false
    private var phase: TerminalPhase = .running
    private var commandTitle = ""
    private var lastCommand = ""
    private var runStartedAt = Date()
    private var lastOutputAt = Date()
    private var clockTimer: Timer?
    /// 每次 run() 递增：旧会话的延迟回调不能改到新会话的状态。
    private var runToken = 0

    // MARK: 初始化

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 14
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = false
        layer?.borderWidth = 1
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = 0.26
        layer?.shadowRadius = 24
        layer?.shadowOffset = CGSize(width: 0, height: -10)
        translatesAutoresizingMaskIntoConstraints = true
        alphaValue = 0

        build()
        applyColors()
        setAccessibilityRole(.group)
        setAccessibilityLabel(L10n.t(.terminalClose))
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    private func build() {
        // 圆角裁切层：面板自身的 layer 负责阴影（不能 masksToBounds），内容放在这里裁圆角。
        let clip = NSView()
        clip.wantsLayer = true
        clip.layer?.cornerRadius = 13
        clip.layer?.cornerCurve = .continuous
        clip.layer?.masksToBounds = true
        clip.translatesAutoresizingMaskIntoConstraints = false
        addSubview(clip)

        let iconName = NSImage(systemSymbolName: "apple.terminal", accessibilityDescription: nil) != nil
            ? "apple.terminal" : "terminal"
        let icon = Theme.symbol(iconName, size: 13, tint: .controlAccentColor)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        statusDot.wantsLayer = true
        statusDot.layer?.cornerRadius = 3
        statusDot.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            statusDot.widthAnchor.constraint(equalToConstant: 6),
            statusDot.heightAnchor.constraint(equalToConstant: 6),
        ])

        closeButton.target = self
        closeButton.action = #selector(closeTapped)
        closeButton.toolTip = L10n.t(.terminalClose)
        closeButton.setAccessibilityLabel(L10n.t(.terminalClose))

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        header.orientation = .horizontal
        header.alignment = .centerY
        header.spacing = 8
        header.edgeInsets = NSEdgeInsets(top: 0, left: 16, bottom: 0, right: 10)
        header.translatesAutoresizingMaskIntoConstraints = false
        [icon, titleLabel, spacer, statusDot, statusLabel, closeButton].forEach { header.addArrangedSubview($0) }
        header.setCustomSpacing(4, after: statusDot)
        header.setCustomSpacing(10, after: statusLabel)

        divider.wantsLayer = true
        divider.translatesAutoresizingMaskIntoConstraints = false

        commandLabel.font = Theme.mono(10.5)
        commandLabel.lineBreakMode = .byTruncatingMiddle
        commandLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        commandLabel.translatesAutoresizingMaskIntoConstraints = false
        commandLabel.setAccessibilityLabel(L10n.t(.terminalCommandLabel))

        consoleBox.wantsLayer = true
        consoleBox.layer?.cornerRadius = 9
        consoleBox.layer?.cornerCurve = .continuous
        consoleBox.layer?.borderWidth = 1
        consoleBox.translatesAutoresizingMaskIntoConstraints = false

        configureTextView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.scrollerStyle = .overlay
        scroll.documentView = textView

        clip.addSubview(header)
        clip.addSubview(divider)
        clip.addSubview(commandLabel)
        clip.addSubview(consoleBox)
        clip.addSubview(hintLabel)
        consoleBox.addSubview(scroll)

        NSLayoutConstraint.activate([
            clip.leadingAnchor.constraint(equalTo: leadingAnchor),
            clip.trailingAnchor.constraint(equalTo: trailingAnchor),
            clip.topAnchor.constraint(equalTo: topAnchor),
            clip.bottomAnchor.constraint(equalTo: bottomAnchor),

            header.leadingAnchor.constraint(equalTo: clip.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: clip.trailingAnchor),
            header.topAnchor.constraint(equalTo: clip.topAnchor),
            header.heightAnchor.constraint(equalToConstant: 44),
            closeButton.widthAnchor.constraint(equalToConstant: 22),
            closeButton.heightAnchor.constraint(equalToConstant: 22),

            divider.leadingAnchor.constraint(equalTo: clip.leadingAnchor),
            divider.trailingAnchor.constraint(equalTo: clip.trailingAnchor),
            divider.topAnchor.constraint(equalTo: header.bottomAnchor),
            divider.heightAnchor.constraint(equalToConstant: 1),

            commandLabel.leadingAnchor.constraint(equalTo: clip.leadingAnchor, constant: 16),
            commandLabel.trailingAnchor.constraint(equalTo: clip.trailingAnchor, constant: -16),
            commandLabel.topAnchor.constraint(equalTo: divider.bottomAnchor, constant: 5),
            commandLabel.heightAnchor.constraint(equalToConstant: 14),

            consoleBox.leadingAnchor.constraint(equalTo: clip.leadingAnchor, constant: 14),
            consoleBox.trailingAnchor.constraint(equalTo: clip.trailingAnchor, constant: -14),
            consoleBox.topAnchor.constraint(equalTo: commandLabel.bottomAnchor, constant: 6),
            consoleBox.bottomAnchor.constraint(equalTo: hintLabel.topAnchor, constant: -8),

            scroll.leadingAnchor.constraint(equalTo: consoleBox.leadingAnchor, constant: 1),
            scroll.trailingAnchor.constraint(equalTo: consoleBox.trailingAnchor, constant: -1),
            scroll.topAnchor.constraint(equalTo: consoleBox.topAnchor, constant: 1),
            scroll.bottomAnchor.constraint(equalTo: consoleBox.bottomAnchor, constant: -1),

            hintLabel.leadingAnchor.constraint(equalTo: clip.leadingAnchor, constant: 16),
            hintLabel.trailingAnchor.constraint(equalTo: clip.trailingAnchor, constant: -16),
            hintLabel.bottomAnchor.constraint(equalTo: clip.bottomAnchor, constant: -9),
            hintLabel.heightAnchor.constraint(equalToConstant: 14),
        ])

        consoleBox.heightAnchor.constraint(greaterThanOrEqualToConstant: 200).isActive = true
    }

    private func configureTextView() {
        textView.isRichText = false
        textView.isEditable = true          // 保留光标，输入事件会被转发到 PTY
        textView.isSelectable = true
        textView.allowsUndo = false
        textView.drawsBackground = true
        textView.font = palette.font
        textView.textContainerInset = NSSize(width: 10, height: 9)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainer?.lineFragmentPadding = 0
        textView.focusRingType = .none
        textView.smartInsertDeleteEnabled = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.isGrammarCheckingEnabled = false
        textView.isAutomaticLinkDetectionEnabled = false
        textView.isAutomaticDataDetectionEnabled = false
        textView.onSend = { [weak self] text in self?.session.write(text) }
        // ⌘W 是「关面板」，不是「关主窗口」——终端有焦点时这个语义更符合直觉。
        textView.onCloseRequest = { [weak self] in self?.closeTapped() }
    }

    // MARK: 外观

    private static func dynamic(light: NSColor, dark: NSColor) -> NSColor {
        NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
        }
    }

    private static let panelFill = dynamic(
        light: NSColor(calibratedRed: 0.965, green: 0.973, blue: 0.978, alpha: 1),
        dark: NSColor(calibratedRed: 0.106, green: 0.125, blue: 0.145, alpha: 1))
    private static let panelBorder = dynamic(
        light: NSColor(calibratedRed: 0.11, green: 0.16, blue: 0.20, alpha: 0.14),
        dark: NSColor(calibratedWhite: 1, alpha: 0.10))
    private static let consoleBorder = dynamic(
        light: NSColor(calibratedRed: 0.11, green: 0.16, blue: 0.20, alpha: 0.12),
        dark: NSColor(calibratedWhite: 1, alpha: 0.07))

    private var isDark: Bool {
        effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    }

    private func applyColors() {
        palette = TerminalPalette(dark: isDark)
        textView.font = palette.font
        layer?.backgroundColor = Self.panelFill.cgColor
        layer?.borderColor = Self.panelBorder.cgColor
        divider.layer?.backgroundColor = Self.panelBorder.cgColor
        consoleBox.layer?.backgroundColor = palette.background.cgColor
        consoleBox.layer?.borderColor = Self.consoleBorder.cgColor
        textView.backgroundColor = palette.background
        textView.textColor = palette.text
        textView.insertionPointColor = palette.text
        titleLabel.textColor = palette.text
        commandLabel.textColor = palette.text.withAlphaComponent(0.55)
        hintLabel.textColor = palette.text.withAlphaComponent(0.55)
        statusLabel.textColor = palette.text.withAlphaComponent(0.6)
        closeButton.contentTintColor = palette.text.withAlphaComponent(0.82)
        statusDot.layer?.backgroundColor = statusColor.cgColor
    }

    private var statusColor: NSColor {
        switch phase {
        case .running: return .systemOrange
        case .finished(let code): return code == 0 ? .systemGreen : .systemRed
        case .stopped: return palette.text.withAlphaComponent(0.35)
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
        rerender(force: true)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // 窗口的 appearance 在 attach 之后才最终确定：这里再同步一次底色。
        applyColors()
        rerender(force: true)
    }

    override func layout() {
        super.layout()
        layer?.shadowPath = CGPath(roundedRect: bounds, cornerWidth: 14, cornerHeight: 14, transform: nil)
    }

    // MARK: 展示

    static func panelSize(in host: NSRect) -> NSSize {
        let width = min(preferredWidth, max(420, host.width - 120))
        let height = min(preferredHeight, max(320, host.height - margin * 2))
        return NSSize(width: width, height: height)
    }

    private func targetFrame(in host: NSRect) -> NSRect {
        let size = Self.panelSize(in: host)
        return NSRect(x: host.maxX - Self.margin - size.width,
                      y: Self.margin,
                      width: size.width, height: size.height)
    }

    func present(in host: NSView, animated: Bool = true) {
        let target = targetFrame(in: host.bounds)
        if superview == nil {
            frame = animated ? target.offsetBy(dx: target.width * 0.5, dy: 0) : target
            alphaValue = animated ? 0 : 1
            host.addSubview(self)
        } else if superview !== host {
            host.addSubview(self)
        }
        layoutSubtreeIfNeeded()
        syncPtySize()
        guard animated, alphaValue < 1 || frame != target else { return }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.24
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.25, 1)
            animator().frame = target
            animator().alphaValue = 1
        }
    }

    /// 再次触发时把面板提到最前（页面可能重排过子视图）。
    func bringForward() {
        guard let host = superview else { return }
        host.addSubview(self, positioned: .above, relativeTo: nil)
        window?.makeFirstResponder(textView)
        rerender(force: true)
    }

    var isRunning: Bool { session.isRunning }

    // MARK: 运行

    func run(command: String, title: String) {
        commandTitle = title
        lastCommand = command
        titleLabel.stringValue = L10n.f(.terminalTitleFormat, title)
        commandLabel.stringValue = "$ " + command
        commandLabel.toolTip = command
        if session.isRunning { session.terminate(gracePeriod: 0.2) }

        screen.reset()
        lastPlain = ""
        pendingOutput = ""
        phase = .running
        startClock()
        // 先把这一行写进滚动体：Mole 的输出全是 `\r` 覆盖式进度条，没有回显时
        // 面板看起来像「什么都没传进来」。清屏后靠页头下方的常驻命令行兜底。
        screen.feed("\u{1B}[1;36m❯\u{1B}[0m " + Self.displayCommand(command) + "\n\n")
        updateStatus()
        textView.textStorage?.setAttributedString(NSAttributedString(string: ""))

        // 必须先 attach（present）再 run：PTY 的列宽/行数取自文本视图的真实尺寸。
        guard superview != nil else { return }

        runToken += 1
        let token = runToken
        let size = ptySize()
        let session = PTYSession()
        self.session = session
        session.onOutput = { [weak self] text in
            DispatchQueue.main.async {
                guard let self, self.runToken == token else { return }
                self.enqueue(text)
            }
        }
        session.onExit = { [weak self] code in
            guard let self, self.runToken == token else { return }
            self.handleExit(code)
        }
        if !session.start(command: command, cols: size.cols, rows: size.rows) {
            phase = .finished(127)
            updateStatus()
            screen.feed(L10n.f(.terminalSpawnFailed, command) + "\n")
            rerender(force: true)
        }
        window?.makeFirstResponder(textView)
        // 立刻画出回显行：等第一段 PTY 输出到达可能要好几百毫秒，
        // 空面板会让人以为命令没进来。
        rerender(force: true)
    }

    /// 控制台里的回显要短：多行脚本直接铺开会把屏幕占满，反而看不到 Mole 的输出。
    /// 页头下方的常驻命令行始终是完整命令（中段省略 + tooltip）。
    static func displayCommand(_ command: String, limit: Int = 96) -> String {
        let firstLine = command.split(separator: "\n", omittingEmptySubsequences: true)
            .first.map(String.init) ?? command
        var text = firstLine.trimmingCharacters(in: .whitespaces)
        let hasMore = command.split(separator: "\n", omittingEmptySubsequences: true).count > 1
        if text.count > limit {
            text = String(text.prefix(limit)).trimmingCharacters(in: .whitespaces) + "…"
        } else if hasMore {
            text += " …"
        }
        return text
    }

    private func ptySize() -> (cols: Int, rows: Int) {
        let advance = ("0" as NSString).size(withAttributes: [.font: palette.font]).width
        let usableWidth = textView.bounds.width - textView.textContainerInset.width * 2
        let lineHeight = NSLayoutManager().defaultLineHeight(for: palette.font) + 2
        let usableHeight = textView.bounds.height - textView.textContainerInset.height * 2
        let cols = max(40, Int(usableWidth / max(1, advance)))
        let rows = max(10, Int(usableHeight / max(1, lineHeight)))
        return (cols, rows)
    }

    private func syncPtySize() {
        guard session.isRunning else { return }
        let size = ptySize()
        if size.cols != session.cols || size.rows != session.rows {
            session.resize(cols: size.cols, rows: size.rows)
        }
    }

    func dismiss(animated: Bool = true) {
        stopClock()
        session.terminate(gracePeriod: 0.2)
        guard superview != nil else { return }
        let finish: () -> Void = { [weak self] in
            self?.removeFromSuperview()
            self?.onDismiss?()
        }
        guard animated else { finish(); return }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.18
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            animator().alphaValue = 0
            animator().frame = frame.offsetBy(dx: 40, dy: 0)
        }, completionHandler: finish)
    }

    // MARK: 输出合批

    private func enqueue(_ text: String) {
        pendingOutput += text
        // 极端情况下（例如误跑了会疯打印的命令）截断，避免把 App 内存拖爆。
        if pendingOutput.utf8.count > 1_000_000 {
            pendingOutput = String(pendingOutput.suffix(600_000))
        }
        guard !flushScheduled else { return }
        flushScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.064) { [weak self] in
            self?.flush()
        }
    }

    private func flush() {
        flushScheduled = false
        let chunk = pendingOutput
        pendingOutput.removeAll(keepingCapacity: true)
        guard !chunk.isEmpty else { return }
        lastOutputAt = Date()
        screen.feed(chunk)
        rerender(force: false)
    }

    private func rerender(force: Bool) {
        let plain = screen.plainText(limit: Self.textLimit)
        guard force || plain != lastPlain else { return }
        lastPlain = plain

        let clip = scroll.contentView
        let wasAtBottom = clip.bounds.maxY >= textView.frame.height - 14
        let savedOrigin = clip.bounds.origin

        let attributed = screen.attributedText(limit: Self.textLimit, palette: palette)
        textView.textStorage?.setAttributedString(attributed)
        textView.layoutManager?.ensureLayout(for: textView.textContainer!)

        if wasAtBottom {
            textView.scrollToEndOfDocument(nil)
        } else {
            clip.scroll(to: savedOrigin)
            scroll.reflectScrolledClipView(clip)
        }
    }

    private func handleExit(_ code: Int32) {
        stopClock()
        phase = code < 0 ? .stopped : .finished(code)
        updateStatus()
        rerender(force: false)
    }

    private func updateStatus() {
        switch phase {
        case .running:
            let elapsed = Int(Date().timeIntervalSince(runStartedAt))
            let idle = Int(Date().timeIntervalSince(lastOutputAt))
            if elapsed >= 8 && idle >= 15 {
                statusLabel.stringValue = L10n.f(.terminalStatusStalled, idle)
            } else if elapsed >= 3 {
                statusLabel.stringValue = L10n.f(.terminalStatusElapsed, elapsed)
            } else {
                statusLabel.stringValue = L10n.t(.terminalStatusRunning)
            }
        case .finished(let code):
            statusLabel.stringValue = L10n.f(.terminalStatusDone, code)
        case .stopped:
            statusLabel.stringValue = L10n.t(.terminalStatusStopped)
        }
        statusDot.layer?.backgroundColor = statusColor.cgColor
    }

    // MARK: 计时

    private func startClock() {
        runStartedAt = Date()
        lastOutputAt = Date()
        stopClock()
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            guard let self, self.phase == .running else { return }
            self.updateStatus()
        }
        // .common：滚动控制台时计时器不能停。
        RunLoop.main.add(timer, forMode: .common)
        clockTimer = timer
    }

    private func stopClock() {
        clockTimer?.invalidate()
        clockTimer = nil
    }

    // MARK: 关闭

    @objc private func closeTapped() {
        guard session.isRunning else {
            dismiss()
            return
        }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L10n.t(.terminalCloseTitle)
        alert.informativeText = L10n.t(.terminalCloseBody)
        alert.addButton(withTitle: L10n.t(.commonCancel))
        alert.addButton(withTitle: L10n.t(.terminalCloseConfirm))
        if let icon = NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: nil) {
            alert.icon = icon
        }
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        dismiss()
    }

    override func cancelOperation(_ sender: Any?) {
        // Esc 属于终端（Mole 用它取消菜单），不是关面板。
        session.write("\u{1b}")
    }

    // MARK: 自动化钩子（仅 --terminaltest 使用）

    var phaseForTest: TerminalPhase { phase }
    var plainTextForTest: String { lastPlain }
    var childPIDForTest: pid_t { session.pid }
    var closeButtonForTest: NSButton { closeButton }
    var titleLabelForTest: NSTextField { titleLabel }
    var consoleBoxForTest: NSView { consoleBox }
    var commandLabelForTest: NSTextField { commandLabel }
    var lastCommandForTest: String { lastCommand }
    var statusTextForTest: String { statusLabel.stringValue }

    func sendInputForTest(_ text: String) { session.write(text) }

    func terminateForTest() { session.terminate(gracePeriod: 0.2) }
}

// MARK: - 状态

enum TerminalPhase: Equatable {
    case running
    case finished(Int32)
    case stopped
}

// MARK: - 可发送按键的文本视图

/// 只负责「把按键翻译成 PTY 字节」：
/// 可编辑是为了让光标可见，但所有输入都被拦下来转发给子进程，本地文本永不改动。
final class TerminalTextView: NSTextView {
    var onSend: ((String) -> Void)?
    var onCloseRequest: (() -> Void)?

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.contains(.command),
           event.charactersIgnoringModifiers?.lowercased() == "w" {
            onCloseRequest?()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func keyDown(with event: NSEvent) {
        // ⌘ 组合交给系统（复制 / 全选 / 粘贴在下面单独处理，因为本 App 没有编辑菜单）。
        if event.modifierFlags.contains(.command) {
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "c": copySelection(); return
            case "v": pasteFromClipboard(); return
            case "a": selectAll(nil); return
            default: super.keyDown(with: event); return
            }
        }
        // Ctrl + 字母 → 控制字符（Ctrl-C 中断、Ctrl-D EOF、Ctrl-L 清屏…）。
        if event.modifierFlags.contains(.control),
           let scalar = event.charactersIgnoringModifiers?.unicodeScalars.first,
           scalar.value >= 0x61, scalar.value <= 0x7A,
           let control = Unicode.Scalar(scalar.value - 0x60) {
            onSend?(String(control))
            return
        }
        switch event.keyCode {
        case 36, 76: onSend?("\r")          // Return / 小键盘 Enter
        case 48: onSend?("\t")
        case 51: onSend?("\u{7f}")          // Delete
        case 53: onSend?("\u{1b}")          // Esc
        case 117: onSend?("\u{1b}[3~")      // Forward Delete
        case 123: onSend?("\u{1b}[D")
        case 124: onSend?("\u{1b}[C")
        case 125: onSend?("\u{1b}[B")
        case 126: onSend?("\u{1b}[A")
        case 115: onSend?("\u{1b}[H")
        case 119: onSend?("\u{1b}[F")
        case 116: onSend?("\u{1b}[5~")      // Page Up
        case 121: onSend?("\u{1b}[6~")      // Page Down
        default:
            super.keyDown(with: event)
        }
    }

    override func insertText(_ string: Any, replacementRange: NSRange) {
        let text = (string as? String) ?? (string as? NSAttributedString)?.string ?? ""
        guard !text.isEmpty else { return }
        onSend?(text)
    }

    override func insertNewline(_ sender: Any?) { onSend?("\r") }
    override func insertTab(_ sender: Any?) { onSend?("\t") }
    override func insertBacktab(_ sender: Any?) { onSend?("\u{1b}[Z") }
    override func deleteBackward(_ sender: Any?) { onSend?("\u{7f}") }
    override func deleteForward(_ sender: Any?) { onSend?("\u{1b}[3~") }
    override func moveUp(_ sender: Any?) { onSend?("\u{1b}[A") }
    override func moveDown(_ sender: Any?) { onSend?("\u{1b}[B") }
    override func moveLeft(_ sender: Any?) { onSend?("\u{1b}[D") }
    override func moveRight(_ sender: Any?) { onSend?("\u{1b}[C") }
    override func moveToBeginningOfLine(_ sender: Any?) { onSend?("\u{1b}[H") }
    override func moveToEndOfLine(_ sender: Any?) { onSend?("\u{1b}[F") }
    override func pageUp(_ sender: Any?) { onSend?("\u{1b}[5~") }
    override func pageDown(_ sender: Any?) { onSend?("\u{1b}[6~") }
    override func complete(_ sender: Any?) { /* 别让 F5 / ⌥Esc 弹补全 */ }
    override func cut(_ sender: Any?) { copySelection() }
    override func paste(_ sender: Any?) { pasteFromClipboard() }

    private func copySelection() {
        let range = selectedRange()
        guard range.length > 0, let swiftRange = Range(range, in: string) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(String(string[swiftRange]), forType: .string)
    }

    private func pasteFromClipboard() {
        guard let text = NSPasteboard.general.string(forType: .string) else { return }
        onSend?(text)
    }
}

// MARK: - 悬停高亮的图标按钮（关闭按钮）

final class HoverIconButton: NSButton {
    private var tracking: NSTrackingArea?
    private var hovering = false {
        didSet { layer?.backgroundColor = hovering ? NSColor.labelColor.withAlphaComponent(0.10).cgColor : NSColor.clear.cgColor }
    }

    init(symbol: String, pointSize: CGFloat) {
        super.init(frame: .zero)
        let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .semibold)
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(config)
        imagePosition = .imageOnly
        isBordered = false
        bezelStyle = .inline
        wantsLayer = true
        layer?.cornerRadius = 11
        layer?.cornerCurve = .continuous
        translatesAutoresizingMaskIntoConstraints = false
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }
}

// MARK: - 演示用的只读脚本

/// 自动化截图专用：只打印，不读盘、不删除，输出里带一点 SGR 颜色以验证配色解析。
enum TerminalDemo {
    /// 截图专用：真实命令、只读、秒级结束。用 mo --help 而不是 printf 造数据，
    /// 这样截图里的命令行和真实交互完全一致（也顺带验证了完成态与退出码）。
    static let command = "mo --help"
}

// MARK: - 内置终端自检（headless）

enum TerminalAudit {
    static func report() -> [String: Any] {
        AppMode.headless = true
        var checks: [[String: Any]] = []

        func add(_ name: String, _ ok: Bool, _ detail: String) {
            checks.append(["name": name, "passed": ok, "detail": detail])
        }
        func r1(_ v: CGFloat) -> Double { (v * 10).rounded() / 10 }

        let controller = MainWindowController()
        controller.loadWindow()
        guard let window = controller.window,
              let root = window.contentViewController as? RootViewController else {
            add("terminal harness", false, "main window or root controller missing")
            return summarize(checks)
        }
        window.setContentSize(MainWindowController.fixedSize)
        root.view.frame = NSRect(origin: .zero, size: MainWindowController.fixedSize)
        root.view.layoutSubtreeIfNeeded()

        // 1. 几何：面板必须完整落在窗口内，关闭按钮在右上角且不与标题相撞。
        root.presentTerminalCommand("printf 'MOLE-TERM-OK\\n'", title: "Layout", animated: false)
        root.view.layoutSubtreeIfNeeded()
        guard let drawer = root.terminalDrawer else {
            add("terminal panel mounted", false, "drawer not created")
            return summarize(checks)
        }
        add("terminal panel mounted", true, "subviews=\(root.view.subviews.count)")

        let host = root.view.bounds
        let frame = drawer.frame
        let inside = frame.minX >= 0 && frame.minY >= 0
            && frame.maxX <= host.maxX + 0.5 && frame.maxY <= host.maxY + 0.5
        add("terminal panel inside window", inside,
            "panel=\(r1(frame.width))×\(r1(frame.height)) at (\(r1(frame.minX)),\(r1(frame.minY))) host=\(r1(host.width))×\(r1(host.height))")

        let widthOK = abs(frame.width - TerminalDrawer.preferredWidth) < 0.5
        let heightOK = abs(frame.height - TerminalDrawer.preferredHeight) < 0.5
        add("terminal panel preferred size", widthOK && heightOK,
            "actual=\(r1(frame.width))×\(r1(frame.height)) expected=\(TerminalDrawer.preferredWidth)×\(TerminalDrawer.preferredHeight)")

        do {
            let close = drawer.closeButtonForTest
            let closeFrame = close.convert(close.bounds, to: drawer)
            let rightGap = frame.width - closeFrame.maxX
            let topGap = frame.height - closeFrame.maxY
            // 面板坐标未翻转：页头贴着面板顶边（maxY = height）。
            let inHeader = closeFrame.maxY <= frame.height - 0.5 && closeFrame.minY >= frame.height - 46
            let ok = inHeader && rightGap >= 6 && rightGap <= 14 && topGap >= 8 && topGap <= 26
            add("terminal close button top-right", ok,
                "rightGap=\(r1(rightGap)) topGap=\(r1(topGap)) size=\(r1(closeFrame.width))×\(r1(closeFrame.height))")
        }

        let title = drawer.titleLabelForTest
        let close = drawer.closeButtonForTest
        let titleFrame = title.convert(title.bounds, to: drawer)
        let closeFrame = close.convert(close.bounds, to: drawer)
        let gap = closeFrame.minX - titleFrame.maxX
        add("terminal header title/close no collision", gap >= 8,
            "titleRight=\(r1(titleFrame.maxX)) closeLeft=\(r1(closeFrame.minX)) gap=\(r1(gap))")

        let console = drawer.consoleBoxForTest
        let consoleFrame = console.convert(console.bounds, to: drawer)
        add("terminal console area usable", consoleFrame.height >= 200 && consoleFrame.width >= 400,
            "console=\(r1(consoleFrame.width))×\(r1(consoleFrame.height))")

        // 1.5 命令行必须常驻且真的显示本次命令（用户看不到时就会以为命令没传进来）
        do {
            let label = drawer.commandLabelForTest
            let labelFrame = label.convert(label.bounds, to: drawer)
            let text = label.stringValue
            let shows = text.contains("MOLE-TERM-OK") && text.hasPrefix("$ ")
            let insidePanel = labelFrame.minX >= 8 && labelFrame.maxX <= frame.width - 8
            let belowHeader = labelFrame.maxY <= frame.height - 44
            let aboveConsole = labelFrame.minY >= consoleFrame.maxY
            let noHeaderClash = labelFrame.minY >= frame.height - 44 - 30
            add("terminal command line always visible",
                shows && insidePanel && belowHeader && aboveConsole && noHeaderClash,
                "text=\(text.debugDescription) y=\(r1(labelFrame.minY))…\(r1(labelFrame.maxY)) header=\(r1(frame.height - 44)) consoleTop=\(r1(consoleFrame.maxY))")
        }

        // 2. 功能：真实 PTY 输出 + 退出码
        add("terminal pty output", waitFor(seconds: 5) {
            drawer.plainTextForTest.contains("MOLE-TERM-OK") && drawer.phaseForTest == .finished(0)
        }, "text=\(String(drawer.plainTextForTest.suffix(80)).debugDescription) phase=\(drawer.phaseForTest)")

        // 3. 功能：键盘输入能送到子进程（模拟 Mole 的单键确认）
        root.presentTerminalCommand("printf 'Q>'; read a; echo \"GOT:$a\"; exit 0", title: "Input", animated: false)
        _ = waitFor(seconds: 4) { drawer.plainTextForTest.contains("Q>") }
        drawer.sendInputForTest("abc\r")
        let got = waitFor(seconds: 5) { drawer.plainTextForTest.contains("GOT:abc") }
        add("terminal pty input round-trip", got,
            "text=\(String(drawer.plainTextForTest.suffix(80)).debugDescription)")

        // 4. 功能：退出码透传
        root.presentTerminalCommand("echo bye; exit 7", title: "Exit", animated: false)
        let exitOK = waitFor(seconds: 5) { drawer.phaseForTest == .finished(7) }
        add("terminal exit code passthrough", exitOK, "phase=\(drawer.phaseForTest)")

        // 5. 真实 Mole 输出：验证颜色/进度条这些 SGR 序列不会把文本吃掉。
        if let mo = MoleSettings.shared.resolvedBinary() {
            root.presentTerminalCommand("\(MoleSafety.shellQuoted(mo)) --help", title: "Mole", animated: false)
            let ok = waitFor(seconds: 12) {
                drawer.plainTextForTest.contains("COMMANDS") && drawer.phaseForTest == .finished(0)
            }
            // 既不能有替换字符，也不能把 ANSI 转义漏成可见文本（ESC 必须被解析掉）
            let clean = !drawer.plainTextForTest.contains("\u{FFFD}")
                && !drawer.plainTextForTest.unicodeScalars.contains { $0.value == 0x1B }
            add("terminal renders real Mole output", ok && clean,
                "phase=\(drawer.phaseForTest) replacementChars=\(!clean) chars=\(drawer.plainTextForTest.count)")
        } else {
            add("terminal renders real Mole output", true, "mo not installed — skipped")
        }

        // 5.5 运行中必须显示耗时，长时间没输出要说明——否则面板看起来是死的
        root.presentTerminalCommand("printf 'start\\n'; sleep 6; printf 'end\\n'", title: "Clock", animated: false)
        // 之前写 `waitFor { phase == .running }` 会立刻返回（本来就在跑），等于没等。
        let sawElapsed = waitFor(seconds: 6) {
            drawer.phaseForTest == .running && drawer.statusTextForTest.contains { $0.isNumber }
        }
        add("terminal running status shows elapsed", sawElapsed,
            "status=\(drawer.statusTextForTest.debugDescription) running=\(drawer.phaseForTest == .running)")

        // 5.6 子进程退出后，即使它 disown 的孙进程还占着 pty，面板也必须结束
        //     （Mole 的 uninstall 会这么干，原来会让面板永远停在「运行中」）
        root.presentTerminalCommand("( sleep 25 >/dev/null 2>&1 & ) ; echo LEFTOVER-DONE; exit 0", title: "Leftover", animated: false)
        let finishedWithLeftover = waitFor(seconds: 8) {
            drawer.phaseForTest == .finished(0) && drawer.plainTextForTest.contains("LEFTOVER-DONE")
        }
        add("terminal finish despite lingering grandchild", finishedWithLeftover,
            "phase=\(drawer.phaseForTest) tail=\(String(drawer.plainTextForTest.suffix(40)).debugDescription)")

        // 5.7 PATH：面板里的 brew 必须命中可用的那一套。
        //     迁移遗留的 x86 Homebrew 会让 mo 的 cask 检测直接退出 2，卸载一个文件都不删。
        if let prefix = TerminalEnvironment.pathPrefix,
           let first = prefix.components(separatedBy: ":").first {
            root.presentTerminalCommand("command -v brew", title: "Brew", animated: false)
            let expected = first + "/brew"
            let resolved = waitFor(seconds: 8) {
                drawer.phaseForTest == .finished(0) && drawer.plainTextForTest.contains(expected)
            }
            let echoClean = drawer.lastCommandForTest == "command -v brew"
            add("terminal path prefers working Homebrew", resolved && echoClean,
                "expected=\(expected) echoClean=\(echoClean) tail=\(String(drawer.plainTextForTest.suffix(90)).debugDescription)")
        } else {
            add("terminal path prefers working Homebrew", true, "no brew on this machine — skipped")
        }

        // 6. 功能：关闭时能中断并回收进程组（不留 mo 孤儿）
        root.presentTerminalCommand("sleep 30", title: "Stop", animated: false)
        _ = waitFor(seconds: 3) { drawer.phaseForTest == .running }
        let pid = drawer.childPIDForTest
        drawer.terminateForTest()
        let stopped = waitFor(seconds: 6) { drawer.phaseForTest == .stopped }
        let reaped = pid <= 0 || kill(pid, 0) != 0
        add("terminal interrupt reaps child", stopped && reaped,
            "phase=\(drawer.phaseForTest) pid=\(pid) reaped=\(reaped)")

        // 7. 关闭按钮真的能收起面板（任务已结束时不需要二次确认）
        let previous = drawer
        drawer.closeButtonForTest.performClick(nil)
        let closed = waitFor(seconds: 4) { root.terminalDrawer == nil }
        add("terminal close button dismisses panel", closed,
            "released=\(root.terminalDrawer == nil)")

        // 8. 收起后还能再次打开（用户每次点「在终端执行」都会走这条路径）
        root.presentTerminalCommand("echo REOPENED", title: "Reopen", animated: false)
        let reopened = root.terminalDrawer
        let reopenOK = waitFor(seconds: 5) {
            (reopened?.plainTextForTest.contains("REOPENED") ?? false)
                && reopened?.phaseForTest == .finished(0)
        }
        add("terminal reopen after dismiss", reopenOK && reopened !== previous,
            "recreated=\(reopened !== previous) phase=\(String(describing: reopened?.phaseForTest))")
        reopened?.dismiss(animated: false)

        return summarize(checks)
    }

    private static func waitFor(seconds: Double, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if condition() { return true }
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.02))
        }
        return condition()
    }

    private static func summarize(_ checks: [[String: Any]]) -> [String: Any] {
        let passed = checks.filter { ($0["passed"] as? Bool) == true }.count
        return [
            "total": checks.count,
            "passed": passed,
            "failed": checks.count - passed,
            "allPassed": passed == checks.count,
            "checks": checks,
        ]
    }
}
