import AppKit
import Darwin
import Foundation
import MoleCore

final class MainWindowController: NSWindowController {
    /// 固定窗口尺寸：所有页面按同一内容宽度排版，避免拉伸后卡片被挤到一侧。
    /// minSize == maxSize == frame，且移除 .resizable 与 frame autosave（历史 frame 会造成尺寸漂移）。
    static let fixedSize = NSSize(width: 1120, height: 740)

    convenience init() {
        let size = MainWindowController.fixedSize
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: size.width, height: size.height),
            styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
            backing: .buffered, defer: false
        )
        window.title = "MoleDesk"
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.minSize = size
        window.maxSize = size
        // 只设 minSize/maxSize（frame 尺寸）不够：设置 contentViewController 后，
        // AppKit 会用视图的 fitting size 驱动窗口伸缩，英文版文案更长时窗口被撑到
        // 1277pt（实测）。锁定 content 尺寸后，超长文案只能在内容区里截断，
        // 窗口本身恒定 1120×740。
        window.contentMinSize = size
        window.contentMaxSize = size
        window.setContentSize(size)
        window.center()
        window.isReleasedWhenClosed = false
        self.init(window: window)
        let root = RootViewController()
        window.contentViewController = root
        // 视图本身也钉死尺寸，避免 intrinsic size 再次反向驱动窗口。
        root.view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            root.view.widthAnchor.constraint(equalToConstant: size.width),
            root.view.heightAnchor.constraint(equalToConstant: size.height),
        ])
    }
}

final class RootViewController: NSViewController {
    private let contentContainer = NSView()
    private var sidebarButtons: [PageID: NSButton] = [:]
    private var currentPage: BasePage?
    private let footerLabel = Theme.label(L10n.t(.shellDetecting), size: 10, color: .tertiaryLabelColor)
    private let statusDot = NSView()
    private var selected: PageID = .overview

    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 1120, height: 740))

        let sidebar = NSVisualEffectView()
        sidebar.material = .sidebar
        sidebar.blendingMode = .behindWindow
        sidebar.state = .followsWindowActiveState
        sidebar.translatesAutoresizingMaskIntoConstraints = false

        var arranged: [NSView] = []
        var lastGroup = ""
        for (i, page) in PageID.allCases.enumerated() {
            if page.group != lastGroup {
                lastGroup = page.group
                let heading = Theme.label(page.group.uppercased(), size: 10, weight: .semibold,
                                          color: .tertiaryLabelColor)
                let wrapper = NSView()
                wrapper.translatesAutoresizingMaskIntoConstraints = false
                wrapper.addSubview(heading)
                NSLayoutConstraint.activate([
                    heading.leadingAnchor.constraint(equalTo: wrapper.leadingAnchor, constant: 10),
                    heading.trailingAnchor.constraint(equalTo: wrapper.trailingAnchor),
                    heading.topAnchor.constraint(equalTo: wrapper.topAnchor, constant: i == 0 ? 44 : 8),
                    heading.bottomAnchor.constraint(equalTo: wrapper.bottomAnchor),
                    wrapper.heightAnchor.constraint(equalToConstant: i == 0 ? 62 : 26),
                ])
                arranged.append(wrapper)
            }
            let button = makeSidebarButton(page, tag: i)
            sidebarButtons[page] = button
            arranged.append(button)
        }

        arranged.append(NSView()) // 弹性留白

        statusDot.wantsLayer = true
        statusDot.layer?.backgroundColor = NSColor.systemOrange.cgColor
        statusDot.layer?.cornerRadius = 4
        statusDot.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            statusDot.widthAnchor.constraint(equalToConstant: 8),
            statusDot.heightAnchor.constraint(equalToConstant: 8),
        ])
        footerLabel.lineBreakMode = .byTruncatingTail
        let footer = NSStackView(views: [statusDot, footerLabel])
        footer.orientation = .horizontal
        footer.spacing = 6
        footer.alignment = .centerY
        footer.translatesAutoresizingMaskIntoConstraints = false
        arranged.append(footer)

        let stack = NSStackView(views: arranged)
        stack.orientation = .vertical
        stack.spacing = 2
        stack.alignment = .width
        stack.edgeInsets = NSEdgeInsets(top: 0, left: 12, bottom: 16, right: 12)
        stack.translatesAutoresizingMaskIntoConstraints = false
        sidebar.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: sidebar.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: sidebar.trailingAnchor),
            stack.topAnchor.constraint(equalTo: sidebar.topAnchor),
            stack.bottomAnchor.constraint(equalTo: sidebar.bottomAnchor),
        ])

        let divider = NSView()
        divider.wantsLayer = true
        divider.layer?.backgroundColor = NSColor.separatorColor.cgColor
        divider.translatesAutoresizingMaskIntoConstraints = false

        view.addSubview(sidebar)
        view.addSubview(divider)
        view.addSubview(contentContainer)
        contentContainer.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            sidebar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            sidebar.topAnchor.constraint(equalTo: view.topAnchor),
            sidebar.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            sidebar.widthAnchor.constraint(equalToConstant: 212),
            divider.leadingAnchor.constraint(equalTo: sidebar.trailingAnchor),
            divider.topAnchor.constraint(equalTo: view.topAnchor),
            divider.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            divider.widthAnchor.constraint(equalToConstant: 1),
            contentContainer.leadingAnchor.constraint(equalTo: divider.trailingAnchor),
            contentContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            contentContainer.topAnchor.constraint(equalTo: view.topAnchor),
            contentContainer.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    private func makeSidebarButton(_ page: PageID, tag: Int) -> NSButton {
        let b = NSButton(title: page.title, target: self, action: #selector(selectPage(_:)))
        b.tag = tag
        b.font = Theme.font(13, .medium)
        b.image = NSImage(systemSymbolName: page.symbol, accessibilityDescription: nil)
        b.imagePosition = .imageLeading
        b.imageScaling = .scaleProportionallyDown
        b.alignment = .left
        b.isBordered = false
        b.wantsLayer = true
        b.layer?.cornerRadius = 7
        b.translatesAutoresizingMaskIntoConstraints = false
        b.heightAnchor.constraint(equalToConstant: 32).isActive = true
        return b
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        let initial = PageID(rawValue: MoleSettings.shared.selectedTab) ?? .overview
        select(initial)
        detectBinary()
    }

    private func detectBinary() {
        guard !AppMode.headless else { return }
        DispatchQueue.global(qos: .utility).async {
            let path = MoleSettings.shared.resolvedBinary()
            var version = L10n.t(.shellNoBinaryShort)
            if let p = path,
               let r = try? MoleProcessRunner(executablePath: p).run(["--version"], timeout: 10),
               let line = r.stdout.split(separator: "\n").first {
                version = String(line).replacingOccurrences(of: "Mole version ", with: "Mole ")
            }
            DispatchQueue.main.async {
                self.footerLabel.stringValue = path.map { "\(version) · \($0)" } ?? L10n.t(.shellSetPathHint)
                self.statusDot.layer?.backgroundColor = (path == nil ? NSColor.systemRed : NSColor.systemGreen).cgColor
            }
        }
    }

    @objc private func selectPage(_ sender: NSButton) {
        guard let page = PageID.allCases[safe: sender.tag] else { return }
        select(page)
    }

    /// 当前显示的磁盘分析页实例（若当前不是该页则返回 nil）。
    /// 自动化巡检用它判断扫描是否完成，从而在数据就绪后再截图。
    var analyzePage: AnalyzePage? { currentPage as? AnalyzePage }

    // MARK: - 内置终端
    //
    // 「在终端执行」不再跳到 Terminal.app，而是在本窗口右侧滑出终端面板。
    // 面板挂在根视图上（而不是某个页面里），切页时不会丢任务。

    private var drawer: TerminalDrawer?

    /// 自动化巡检用：当前终端面板（不存在时为 nil）。
    var terminalDrawer: TerminalDrawer? { drawer }

    /// 破坏性动作的入口：先确认，再把命令交给内置终端里的 Mole 自己确认。
    func presentTerminal(action: TerminalAction) {
        if drawer?.isRunning == true {
            guard confirmInterruptRunning(action) else {
                drawer?.bringForward()
                return
            }
        }
        let executable = MoleSettings.shared.resolvedBinary() ?? "mo"
        let command = MoleSafety.commandLine(action.arguments, executable: executable)
        presentTerminalCommand(command, title: action.title)
    }

    /// 展示内置终端并运行给定命令。`animated: false` 供 headless 自检使用。
    func presentTerminalCommand(_ command: String, title: String, animated: Bool = true) {
        let drawer = self.drawer ?? {
            let created = TerminalDrawer()
            created.onDismiss = { [weak self] in self?.drawer = nil }
            self.drawer = created
            return created
        }()
        drawer.present(in: view, animated: animated)
        drawer.run(command: command, title: title)
    }

    private func confirmInterruptRunning(_ action: TerminalAction) -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L10n.t(.terminalReplaceTitle)
        alert.informativeText = L10n.f(.terminalReplaceBody, action.title)
        alert.addButton(withTitle: L10n.t(.commonCancel))
        alert.addButton(withTitle: L10n.t(.terminalReplaceConfirm))
        if let icon = NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: nil) {
            alert.icon = icon
        }
        return alert.runModal() == .alertSecondButtonReturn
    }

    func select(_ page: PageID) {
        selected = page
        MoleSettings.shared.selectedTab = page.rawValue
        updateSelection()

        if currentPage?.pageID == page { return }
        let vc = page.makeController()
        _ = vc.view
        // 离开页面就取消它的后台扫描：否则 60s 的 clean/analyze 会继续吃 CPU 与 IO，
        // 并让旧页面的视图树一直驻留内存。
        currentPage?.cancelCurrentTask()
        currentPage?.view.removeFromSuperview()
        currentPage?.removeFromParent()
        addChild(vc)
        Theme.fill(contentContainer, with: vc.view)
        currentPage = vc
        scheduleMemoryRelief()
    }

    /// 页面视图树释放后，malloc 会把空闲页留在自己的缓存里（实测来回切页后常驻 140MB）。
    /// 主动做一次压力回收，把不再使用的页还给系统；节流到最多 0.8s 一次，避免频繁调用。
    private var lastRelief = Date.distantPast
    private func scheduleMemoryRelief() {
        let now = Date()
        guard now.timeIntervalSince(lastRelief) > 0.8 else { return }
        lastRelief = now
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.4) {
            malloc_zone_pressure_relief(nil, 0)
        }
    }

    private func updateSelection() {
        for (id, button) in sidebarButtons {
            let active = id == selected
            button.layer?.backgroundColor = active
                ? NSColor.controlAccentColor.withAlphaComponent(0.15).cgColor
                : NSColor.clear.cgColor
            button.contentTintColor = active ? .controlAccentColor : .labelColor
            button.font = Theme.font(13, active ? .semibold : .medium)
        }
    }
}

extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
