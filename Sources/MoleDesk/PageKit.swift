import AppKit
import Foundation
import MoleCore

// MARK: - 页面路由

enum PageID: String, CaseIterable {
    case overview, clean, analyze, apps, maintenance, history, settings

    var title: String {
        switch self {
        case .overview: return L10n.t(.pageOverviewTitle)
        case .clean: return L10n.t(.pageCleanTitle)
        case .analyze: return L10n.t(.pageAnalyzeTitle)
        case .apps: return L10n.t(.pageAppsTitle)
        case .maintenance: return L10n.t(.pageMaintenanceTitle)
        case .history: return L10n.t(.pageHistoryTitle)
        case .settings: return L10n.t(.pageSettingsTitle)
        }
    }
    var symbol: String {
        switch self {
        case .overview: return "gauge.with.dots.needle.33percent"
        case .clean: return "sparkles"
        case .analyze: return "chart.pie"
        case .apps: return "square.stack.3d.up"
        case .maintenance: return "wrench.and.screwdriver"
        case .history: return "clock.arrow.circlepath"
        case .settings: return "gearshape"
        }
    }
    var group: String {
        switch self {
        case .overview, .clean, .analyze: return L10n.t(.navGroupWorkbench)
        case .apps, .maintenance, .history: return L10n.t(.navGroupManage)
        case .settings: return L10n.t(.navGroupSystem)
        }
    }
    var subtitle: String {
        switch self {
        case .overview: return L10n.t(.pageOverviewSubtitle)
        case .clean: return L10n.t(.pageCleanSubtitle)
        case .analyze: return L10n.t(.pageAnalyzeSubtitle)
        case .apps: return L10n.t(.pageAppsSubtitle)
        case .maintenance: return L10n.t(.pageMaintenanceSubtitle)
        case .history: return L10n.t(.pageHistorySubtitle)
        case .settings: return L10n.t(.pageSettingsSubtitle)
        }
    }

    func makeController() -> BasePage {
        switch self {
        case .overview: return OverviewPage()
        case .clean: return CleanPage()
        case .analyze: return AnalyzePage()
        case .apps: return AppsPage()
        case .maintenance: return MaintenancePage()
        case .history: return HistoryPage()
        case .settings: return SettingsPage()
        }
    }
}

// MARK: - 运行模式

enum AppMode {
    /// headless 自检只装配视图，不启动任何 Mole 子进程。
    static var headless = false
    /// 内存巡检只反复切换页面，不触发任何真实 mo 调用。
    static var offline = false
}

// MARK: - 后台任务调度（无常驻线程、无定时器）

enum PageTask {
    static let queue = DispatchQueue(label: "com.frank.moledesk.tasks", qos: .userInitiated, attributes: .concurrent)
    private static let registry = NSHashTable<AnyObject>.weakObjects()

    static func register(_ page: BasePage) { registry.add(page) }
    static func cancelAll() {
        let snapshot = registry.allObjects
        for obj in snapshot { (obj as? BasePage)?.cancelCurrentTask() }
    }
}

// MARK: - 页面基类：统一 header / 进度 / 错误提示 / 任务调度

class BasePage: NSViewController {
    let pageID: PageID
    let bodyView = NSView()
    let progress = NSProgressIndicator()
    let statusLabel = Theme.label("", size: 11, color: .tertiaryLabelColor)
    let bannerLabel = Theme.label("", size: 11, color: .systemRed)
    private(set) var actionButtons: [NSButton] = []
    var service: MoleService?
    private var rootStack: NSStackView?

    // MARK: - 页头动作溢出（多语言关键机制）
    //
    // 英文文案普遍比中文长（"Select All / None" vs "全选 / 取消"），
    // 按钮总宽超出内容区时 Auto Layout 会直接放弃右锚定约束，
    // 按钮跑到窗口外（实测英文版 clean 页 actions right=1034 > 应有的 879）。
    // 按 Apple HIG，超出部分收进「⋯」溢出菜单，主操作永远留在页头上。

    private var headerView: NSView?
    private var headerLeftView: NSStackView?
    private var titleLabelRef: NSTextField?
    private var subtitleLabelRef: NSTextField?
    private var overflowMenu = NSMenu()
    private var overflowedButtons: [NSButton] = []
    private lazy var overflowButton: NSButton = {
        let b = NSButton(image: NSImage(systemSymbolName: "ellipsis.circle", accessibilityDescription: nil) ?? NSImage(),
                         target: self, action: #selector(showOverflowMenu(_:)))
        b.bezelStyle = .texturedRounded
        b.font = Theme.font(12, .medium)
        b.imagePosition = .imageOnly
        b.translatesAutoresizingMaskIntoConstraints = false
        b.heightAnchor.constraint(equalToConstant: 28).isActive = true
        b.widthAnchor.constraint(equalToConstant: 30).isActive = true
        b.isHidden = true
        return b
    }()

    init(pageID: PageID) {
        self.pageID = pageID
        super.init(nibName: nil, bundle: nil)
        PageTask.register(self)
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func viewDidLayout() {
        super.viewDidLayout()
        // 布局稳定后再算动作溢出：按钮的实际排版宽度此时才准确。
        reflowActions()
    }

    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 860, height: 620))
        title = pageID.title

        let titleLabel = Theme.label(pageID.title, size: 24, weight: .semibold)
        let subtitleLabel = Theme.label(pageID.subtitle, size: 11, color: .secondaryLabelColor)
        subtitleLabel.lineBreakMode = .byTruncatingTail
        titleLabelRef = titleLabel
        subtitleLabelRef = subtitleLabel
        let left = NSStackView(views: [titleLabel, subtitleLabel])
        left.orientation = .vertical
        left.spacing = 3
        left.alignment = .leading

        progress.style = .spinning
        progress.controlSize = .small
        progress.isDisplayedWhenStopped = false
        progress.translatesAutoresizingMaskIntoConstraints = false
        progress.widthAnchor.constraint(equalToConstant: 16).isActive = true
        progress.heightAnchor.constraint(equalToConstant: 16).isActive = true

        let statusRow = NSStackView(views: [progress, statusLabel])
        statusRow.orientation = .horizontal
        statusRow.spacing = 6
        statusRow.alignment = .centerY

        let actionRow = NSStackView()
        actionRow.orientation = .horizontal
        actionRow.spacing = 8
        actionRow.alignment = .centerY
        self.actionRow = actionRow

        let right = NSStackView(views: [actionRow, statusRow])
        right.orientation = .vertical
        right.spacing = 6
        right.alignment = .trailing

        // 用显式约束而不是 NSStackView 的 fill 分布：标题固定在左上，操作区固定在右上，
        // 两者互不挤压（NSStackView 均分宽度曾把标题推到内容区中部）。
        let header = NSView()
        header.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(left)
        header.addSubview(right)
        headerView = header
        headerLeftView = left
        NSLayoutConstraint.activate([
            left.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            left.topAnchor.constraint(equalTo: header.topAnchor),
            left.trailingAnchor.constraint(lessThanOrEqualTo: right.leadingAnchor, constant: -16),
            right.trailingAnchor.constraint(equalTo: header.trailingAnchor),
            right.topAnchor.constraint(equalTo: header.topAnchor),
            left.bottomAnchor.constraint(equalTo: header.bottomAnchor),
            header.bottomAnchor.constraint(greaterThanOrEqualTo: right.bottomAnchor),
        ])
        // 溢出按钮加在 actionRow 末尾（right 是垂直 stack，加进去会掉到第二行）。
        actionRow.addView(overflowButton, in: .trailing)

        bannerLabel.isHidden = true
        bannerLabel.lineBreakMode = .byTruncatingTail
        let line = Theme.horizontalLine()

        bodyView.wantsLayer = true
        bodyView.setContentHuggingPriority(.defaultLow, for: .vertical)
        bodyView.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        bodyView.translatesAutoresizingMaskIntoConstraints = false

        let stack = NSStackView(views: [header, bannerLabel, line, bodyView])
        stack.orientation = .vertical
        stack.spacing = 12
        // 不用 .width：AppKit 里它只让子视图「等宽」，并不锚定左右边缘，
        // bodyView 会按 intrinsic 宽度缩到内容区右侧（实测 x 从 28 漂到 643）。
        stack.alignment = .leading
        stack.edgeInsets = NSEdgeInsets(top: 22, left: 0, bottom: 20, right: 0)
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 28),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -28),
            stack.topAnchor.constraint(equalTo: view.topAnchor),
            stack.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            line.heightAnchor.constraint(equalToConstant: 1),
            // 四个一级视图全部显式满宽，页面内容恒定居中于固定窗口的内容区。
            header.widthAnchor.constraint(equalTo: stack.widthAnchor),
            bannerLabel.widthAnchor.constraint(equalTo: stack.widthAnchor),
            line.widthAnchor.constraint(equalTo: stack.widthAnchor),
            bodyView.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])
        rootStack = stack
        service = MoleService()
        setupBody()
    }

    private(set) var actionRow: NSStackView?
    func setupBody() {}
    func refresh() {}

    func addAction(_ button: NSButton) {
        actionButtons.append(button)
        actionRow?.addView(button, in: .trailing)
    }

    // MARK: - 动作溢出处理

    /// 在页面布局完成后调用：把放不下的动作收进「⋯」溢出菜单。
    /// 判定依据是按钮的实际排版宽度，不是字符数——英文/中文/德文的差异只能靠实测。
    func reflowActions() {
        guard let header = headerView, let left = headerLeftView,
              let titleLabel = titleLabelRef, let subtitleLabel = subtitleLabelRef,
              let actionRow, !actionButtons.isEmpty else { return }
        header.layoutSubtreeIfNeeded()

        let spacing = actionRow.spacing
        let gap = 16.0
        // 标题区不可压缩的部分：标题本身 + 副标题的自然宽度。
        // 用 frame 会拿到被约束压缩后的值，用 fittingSize 才是「它真正需要多少」。
        let leftNeed = max(titleLabel.fittingSize.width, subtitleLabel.fittingSize.width)
        let headerWidth = header.bounds.width
        // 阶段一：假设不需要溢出按钮，看全部动作能否放下。
        let availableNoOverflow = headerWidth - leftNeed - gap
        // 阶段二：放不下就要占用溢出按钮的位置（30pt + 一个间距）。
        let availableWithOverflow = availableNoOverflow - 30.0 - spacing

        func totalWidth(_ buttons: [NSButton]) -> CGFloat {
            buttons.reduce(0) { $0 + $1.frame.width } + CGFloat(max(0, buttons.count - 1)) * spacing
        }

        var visible = actionButtons.filter { !overflowedButtons.contains($0) }
        let all = actionButtons
        let needsOverflow = totalWidth(all) > availableNoOverflow
        let available = needsOverflow ? availableWithOverflow : availableNoOverflow
        guard available > 60 else { return }

        // 从末尾往回收，把超宽的部分移进溢出菜单。
        var guard_ = 0
        while totalWidth(visible) > available, visible.count > 1, guard_ < 20 {
            guard_ += 1
            let last = visible.removeLast()
            overflowedButtons.append(last)
            actionRow.removeView(last)
        }

        // 空间足够时把之前收走的按钮放回页头（语言切换后文案变短的情况）
        guard_ = 0
        while !overflowedButtons.isEmpty, guard_ < 20 {
            let candidate = overflowedButtons.last!
            let trial = visible + [candidate]
            if totalWidth(trial) > available { break }
            overflowedButtons.removeLast()
            visible.append(candidate)
            actionRow.addView(candidate, in: .trailing)
            guard_ += 1
        }
        // 顺序修正：actionRow 里的按钮顺序应与 actionButtons 一致，
        // 溢出按钮固定在末尾，不参与重排。
        for b in actionButtons where !overflowedButtons.contains(b) {
            actionRow.removeView(b)
            actionRow.addView(b, in: .trailing)
        }
        actionRow.removeView(overflowButton)
        actionRow.addView(overflowButton, in: .trailing)
        overflowButton.isHidden = overflowedButtons.isEmpty
        rebuildOverflowMenu()
    }

    private func rebuildOverflowMenu() {
        overflowMenu.removeAllItems()
        for b in overflowedButtons {
            let item = NSMenuItem(title: b.title, action: b.action, keyEquivalent: "")
            item.target = b.target
            item.image = b.image
            item.tag = b.tag
            overflowMenu.addItem(item)
        }
    }

    @objc private func showOverflowMenu(_ sender: NSButton) {
        guard !overflowMenu.items.isEmpty else { return }
        overflowMenu.popUp(positioning: nil, at: NSPoint(x: 0, y: 0), in: sender)
    }

    func setBody(_ child: NSView) {
        for s in bodyView.subviews { s.removeFromSuperview() }
        Theme.fill(bodyView, with: child)
        // 页面内所有一级视图（卡片、表格、进度条、脚注、弹性占位）统一显式满宽 + 左对齐。
        // 只给 CardView 补约束时，NSTextField / NSScrollView 仍会按 intrinsic 宽度错位。
        // 内容超高的页面会传 NSScrollView，此时它的 documentView 才是真正要满宽的 stack。
        let stack: NSStackView
        if let s = child as? NSStackView {
            stack = s
        } else if let scroll = child as? NSScrollView, let doc = scroll.documentView as? NSStackView {
            stack = doc
        } else {
            return
        }
        stack.alignment = .leading
        for arranged in stack.arrangedSubviews {
            arranged.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
    }
    func setBusy(_ busy: Bool, status: String = "") {
        let work = {
            self.progress.isHidden = !busy
            if busy { self.progress.startAnimation(nil) } else { self.progress.stopAnimation(nil) }
            self.statusLabel.stringValue = status
            for b in self.actionButtons { b.isEnabled = !busy }
        }
        if Thread.isMainThread { work() } else { DispatchQueue.main.async(execute: work) }
    }

    func showBanner(_ text: String, color: NSColor = .systemRed) {
        DispatchQueue.main.async {
            self.bannerLabel.stringValue = text
            self.bannerLabel.textColor = color
            self.bannerLabel.isHidden = text.isEmpty
        }
    }

    func cancelCurrentTask() { service?.cancel() }

    /// 统一的异步执行：后台线程跑 Mole 子进程，结果回主线程刷新 UI。
    func runAsync<T>(_ label: String,
                     work: @escaping (MoleService) throws -> T,
                     done: @escaping (Result<T, Error>) -> Void) {
        guard !AppMode.headless, !AppMode.offline else { return }
        setBusy(true, status: label)
        showBanner("")
        guard let service else {
            setBusy(false, status: L10n.t(.shellNoBinaryStatus))
            showBanner(L10n.t(.shellNoBinaryBanner))
            done(.failure(MoleSafetyError.emptyExecutable))
            return
        }
        PageTask.queue.async {
            do {
                // GCD 工作线程没有 autorelease pool：解析大 JSON 时自动释放对象会一直堆积，
                // 直到线程被回收。显式 pool 能把峰值内存压下来。
                let value = try autoreleasepool { try work(service) }
                DispatchQueue.main.async {
                    self.setBusy(false, status: L10n.f(.shellUpdated, Self.timeNow()))
                    done(.success(value))
                }
            } catch {
                DispatchQueue.main.async {
                    self.setBusy(false, status: L10n.t(.shellFailed))
                    self.showBanner(L10n.f(.shellTaskFailed, label, error.localizedDescription))
                    done(.failure(error))
                }
            }
        }
    }

    private static func timeNow() -> String {
        let f = DateFormatter(); f.dateFormat = "HH:mm:ss"; return f.string(from: Date())
    }
}

// MARK: - 安全对话框与外部动作

enum SafetyDialogs {
    /// 破坏性动作一律「取消」为默认按钮，且明确告知会离开 App 由 Mole 自己确认。
    static func confirmTerminal(_ action: TerminalAction, window: NSWindow?) -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L10n.f(.dialogTerminalTitle, action.title)
        alert.informativeText = L10n.f(.dialogTerminalBody, action.shellLine)
        alert.addButton(withTitle: L10n.t(.commonCancel))
        alert.addButton(withTitle: L10n.t(.dialogTerminalOpen))
        if let icon = NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: nil) {
            alert.icon = icon
        }
        return alert.runModal() == .alertSecondButtonReturn
    }

    static func confirmTrash(paths: [String], window: NSWindow?) -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = L10n.f(.dialogTrashTitle, paths.count)
        let preview = paths.prefix(6).joined(separator: "\n")
        let more = paths.count > 6 ? L10n.f(.dialogTrashMore, paths.count - 6) : ""
        alert.informativeText = L10n.f(.dialogTrashBody, preview, more)
        alert.addButton(withTitle: L10n.t(.commonCancel))
        alert.addButton(withTitle: L10n.t(.dialogTrashConfirm))
        return alert.runModal() == .alertSecondButtonReturn
    }

    /// 把破坏性动作送进主窗口右侧滑出的内置终端。
    /// 只有拿不到根控制器（例如被当成独立视图使用）时才降级到系统 Terminal.app。
    /// 返回值表示「有没有把用户送到 Mole 自己的确认界面」。
    @discardableResult
    static func runTerminal(_ action: TerminalAction, presenter: NSView?) -> Bool {
        if let window = presenter?.window,
           let root = window.contentViewController as? RootViewController {
            root.presentTerminal(action: action)
            return true
        }
        return openInTerminal(action.shellLine)
    }

    /// 三级降级：Apple Events → 临时 .command 文件 → 复制到剪贴板。
    /// 现在只作为内置终端不可用时的兜底。
    @discardableResult
    static func openInTerminal(_ line: String) -> Bool {
        let escaped = line
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let source = "tell application \"Terminal\"\nactivate\ndo script \"\(escaped)\"\nend tell"
        var errorInfo: NSDictionary?
        if let script = NSAppleScript(source: source) {
            _ = script.executeAndReturnError(&errorInfo)
            if errorInfo == nil { return true }
        }

        let url = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("MoleDesk-\(UUID().uuidString.prefix(8)).command")
        do {
            try "#!/bin/zsh\n\(line)\n".write(to: url, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
            if NSWorkspace.shared.open(url) { return true }
        } catch { /* 继续降级 */ }

        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(line, forType: .string)
        return false
    }

    static func trash(paths: [String]) throws -> Int {
        var count = 0
        for p in paths {
            let url = URL(fileURLWithPath: p)
            guard FileManager.default.fileExists(atPath: p) else { continue }
            try FileManager.default.trashItem(at: url, resultingItemURL: nil)
            count += 1
        }
        return count
    }
}
