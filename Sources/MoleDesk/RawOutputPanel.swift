import AppKit
import MoleCore

// MARK: - 原始输出窗口

/// 普通可关闭窗口：原生交通灯 + 内容区关闭按钮 + Esc / ⌘W 都能关。
/// 之前用 NSAlert 展示原始输出，没有关闭按钮，Esc 也不会关闭。
final class RawOutputWindow: NSWindow {
    override func keyDown(with event: NSEvent) {
        if RawOutputWindowController.isDismissKey(event) {
            performClose(nil)
            return
        }
        super.keyDown(with: event)
    }
}

/// 只读文本视图：即使它拿到了第一响应者，Esc / ⌘W 也优先用于关闭窗口。
private final class RawOutputTextView: NSTextView {
    var onDismiss: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        if RawOutputWindowController.isDismissKey(event) {
            onDismiss?()
            return
        }
        super.keyDown(with: event)
    }

    override func cancelOperation(_ sender: Any?) {
        onDismiss?()
    }
}

final class RawOutputWindowController: NSWindowController, NSWindowDelegate {
    /// 同时只保留一个原始输出窗口，重复点击不会叠一摞。
    private static weak var active: RawOutputWindowController?

    private let closeButton = HoverIconButton(symbol: "xmark", pointSize: 11)
    private let textView = RawOutputTextView()
    private let titleLabel = Theme.label("", size: 13, weight: .semibold)
    private let hintLabel = Theme.label(L10n.t(.cleanRawHint), size: 11, color: .tertiaryLabelColor)

    convenience init(text: String, parent: NSWindow?) {
        let window = RawOutputWindow(
            contentRect: NSRect(x: 0, y: 0, width: 720, height: 460),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false)
        self.init(window: window)
        window.title = L10n.t(.cleanRawTitle)
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 480, height: 300)
        window.delegate = self
        buildUI(text: text)

        if let parent {
            let frame = window.frame
            let origin = NSPoint(x: parent.frame.midX - frame.width / 2,
                                 y: parent.frame.midY - frame.height / 2)
            window.setFrame(NSRect(origin: origin, size: frame.size), display: true)
        } else {
            window.center()
        }
    }

    override init(window: NSWindow?) {
        super.init(window: window)
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
    }

    func show() {
        Self.active?.window?.performClose(nil)
        Self.active = self
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        window?.makeFirstResponder(textView)
    }

    static func isDismissKey(_ event: NSEvent) -> Bool {
        if event.keyCode == 53 { return true } // Escape
        return event.modifierFlags.contains(.command)
            && event.charactersIgnoringModifiers?.lowercased() == "w"
    }

    // MARK: 界面

    private func buildUI(text: String) {
        let root = NSView()
        root.wantsLayer = true
        root.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        window?.contentView = root

        let header = NSView()
        header.translatesAutoresizingMaskIntoConstraints = false

        titleLabel.stringValue = L10n.t(.cleanRawTitle)
        titleLabel.lineBreakMode = .byTruncatingMiddle
        closeButton.target = self
        closeButton.action = #selector(closeTapped)
        closeButton.toolTip = L10n.t(.appMenuClose)
        closeButton.setAccessibilityLabel(L10n.t(.appMenuClose))

        header.addSubview(titleLabel)
        header.addSubview(closeButton)

        let scroll = NSScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.drawsBackground = false
        scroll.borderType = .noBorder

        textView.isEditable = false
        textView.isSelectable = true
        textView.drawsBackground = false
        textView.font = Theme.mono(12)
        textView.textColor = .labelColor
        textView.string = text.isEmpty ? L10n.t(.maintenanceEmpty) : text
        textView.textContainerInset = NSSize(width: 10, height: 8)
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.focusRingType = .none
        textView.onDismiss = { [weak self] in self?.window?.performClose(nil) }
        scroll.documentView = textView
        textView.frame = NSRect(x: 0, y: 0, width: 700, height: 400)

        hintLabel.alignment = .right
        hintLabel.translatesAutoresizingMaskIntoConstraints = false

        root.addSubview(header)
        root.addSubview(scroll)
        root.addSubview(hintLabel)

        NSLayoutConstraint.activate([
            header.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 16),
            header.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16),
            header.topAnchor.constraint(equalTo: root.topAnchor, constant: 12),
            header.heightAnchor.constraint(equalToConstant: 24),

            titleLabel.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            titleLabel.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: closeButton.leadingAnchor, constant: -12),

            closeButton.trailingAnchor.constraint(equalTo: header.trailingAnchor),
            closeButton.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            closeButton.widthAnchor.constraint(equalToConstant: 22),
            closeButton.heightAnchor.constraint(equalToConstant: 22),

            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 12),
            scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -12),
            scroll.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 10),
            scroll.bottomAnchor.constraint(equalTo: hintLabel.topAnchor, constant: -8),

            hintLabel.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 16),
            hintLabel.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16),
            hintLabel.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -10),
            hintLabel.heightAnchor.constraint(equalToConstant: 14),
        ])
    }

    // MARK: 关闭

    @objc private func closeTapped() {
        window?.performClose(nil)
    }

    override func cancelOperation(_ sender: Any?) {
        window?.performClose(nil)
    }

    func windowWillClose(_ notification: Notification) {
        if Self.active === self { Self.active = nil }
    }

    // MARK: 测试钩子

    var closeButtonForTest: NSButton { closeButton }
    var textViewForTest: NSTextView { textView }
    var windowForTest: NSWindow? { window }
}

// MARK: - 原始输出窗口自检（headless）

enum RawOutputAudit {
    static func report() -> [String: Any] {
        AppMode.headless = true
        var checks: [[String: Any]] = []
        func add(_ name: String, _ ok: Bool, _ detail: String) {
            checks.append(["name": name, "passed": ok, "detail": detail])
        }
        func r1(_ v: CGFloat) -> Double { (v * 10).rounded() / 10 }

        let longText = (1...300).map { "line-\($0)-0123456789" }.joined(separator: "\n")
        let controller = RawOutputWindowController(text: longText, parent: nil)
        controller.showWindow(nil)
        guard let window = controller.windowForTest,
              let root = window.contentView else {
            add("raw output window assembly", false, "window or contentView missing")
            return summarize(checks)
        }
        root.layoutSubtreeIfNeeded()

        add("raw output window assembly",
            window.title == L10n.t(.cleanRawTitle) && !root.subviews.isEmpty,
            "title=\(window.title) subviews=\(root.subviews.count)")

        let close = controller.closeButtonForTest
        let closeFrame = close.convert(close.bounds, to: root)
        let rightGap = root.bounds.width - closeFrame.maxX
        let topGap = root.bounds.height - closeFrame.maxY
        let inHeader = closeFrame.minY >= root.bounds.height - 50
        add("raw output close button top-right",
            inHeader && rightGap >= 6 && rightGap <= 24 && topGap >= 6 && topGap <= 24,
            "rightGap=\(r1(rightGap)) topGap=\(r1(topGap)) size=\(r1(closeFrame.width))×\(r1(closeFrame.height))")

        add("raw output keeps full text",
            controller.textViewForTest.string == longText && longText.contains("line-300-0123456789"),
            "chars=\(controller.textViewForTest.string.count) expected=\(longText.count)")

        close.performClick(nil)
        add("raw output close button dismisses", !window.isVisible, "visible=\(window.isVisible)")

        let escController = RawOutputWindowController(text: "escape-check", parent: nil)
        escController.showWindow(nil)
        if let escWindow = escController.windowForTest,
           let esc = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                      windowNumber: escWindow.windowNumber, context: nil,
                                      characters: "\u{1B}", charactersIgnoringModifiers: "\u{1B}",
                                      isARepeat: false, keyCode: 53) {
            escController.textViewForTest.keyDown(with: esc)
            add("raw output Esc dismisses", !escWindow.isVisible, "visible=\(escWindow.isVisible)")
        } else {
            add("raw output Esc dismisses", false, "could not build Escape event")
        }

        let cmdController = RawOutputWindowController(text: "command-w-check", parent: nil)
        cmdController.showWindow(nil)
        if let cmdWindow = cmdController.windowForTest,
           let cmdW = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.command], timestamp: 0,
                                       windowNumber: cmdWindow.windowNumber, context: nil,
                                       characters: "w", charactersIgnoringModifiers: "w",
                                       isARepeat: false, keyCode: 13) {
            cmdController.textViewForTest.keyDown(with: cmdW)
            add("raw output Command-W dismisses", !cmdWindow.isVisible, "visible=\(cmdWindow.isVisible)")
        } else {
            add("raw output Command-W dismisses", false, "could not build Command-W event")
        }

        return summarize(checks)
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
