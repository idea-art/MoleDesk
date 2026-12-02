import AppKit
import Foundation
import MoleCore

private func outputTextView() -> (NSScrollView, NSTextView) {
    let tv = NSTextView()
    tv.isEditable = false
    tv.isSelectable = true
    tv.drawsBackground = false
    tv.font = Theme.mono(11)
    tv.textColor = .labelColor
    tv.textContainerInset = NSSize(width: 6, height: 6)
    tv.autoresizingMask = [.width, .height]
    let scroll = NSScrollView()
    scroll.documentView = tv
    scroll.hasVerticalScroller = true
    scroll.drawsBackground = false
    scroll.borderType = .noBorder
    scroll.translatesAutoresizingMaskIntoConstraints = false
    scroll.setContentHuggingPriority(.defaultLow, for: .vertical)
    return (scroll, tv)
}

// MARK: - 应用卸载

final class AppsPage: BasePage, NSSearchFieldDelegate {
    private let search = NSSearchField()
    private let countLabel = Theme.label(L10n.t(.commonNotLoaded), size: 11, color: .secondaryLabelColor)
    private var table: NSTableView?
    private var output: NSTextView?
    private var apps: [InstalledApp] = []
    private var filtered: [InstalledApp] = []
    private var chosen: String?

    init() { super.init(pageID: .apps) }

    override func setupBody() {
        let reload = Theme.button(L10n.t(.appsActionReload), symbol: "arrow.clockwise", primary: true, target: self, action: #selector(refreshAction))
        // `mo uninstall --list` 在应用多的机器上要跑一分钟（实测 64s），
        // 必须给用户一个中断手段，否则只能干等。
        let cancel = Theme.button(L10n.t(.appsActionCancel), symbol: "xmark.circle", target: self, action: #selector(cancelList))
        let preview = Theme.button(L10n.t(.appsActionPreview), symbol: "doc.text.magnifyingglass", target: self, action: #selector(previewUninstall))
        let reveal = Theme.button(L10n.t(.commonReveal), symbol: "finder", target: self, action: #selector(revealSelection))
        let execute = Theme.button(L10n.t(.appsActionExecute), symbol: "terminal", target: self, action: #selector(executeUninstall))
        execute.contentTintColor = .systemRed
        [reload, cancel, preview, reveal, execute].forEach { addAction($0) }

        search.placeholderString = L10n.t(.appsSearchPlaceholder)
        search.font = Theme.font(12)
        search.delegate = self
        search.translatesAutoresizingMaskIntoConstraints = false
        search.heightAnchor.constraint(equalToConstant: 28).isActive = true

        let bar = CardView(padding: 10)
        let row = NSStackView(views: [search, NSView(), countLabel])
        row.orientation = .horizontal
        row.spacing = 10
        row.alignment = .centerY
        search.widthAnchor.constraint(greaterThanOrEqualToConstant: 260).isActive = true
        bar.cardContent.addSubview(row)
        Theme.fill(bar.cardContent, with: row, insets: .init(top: 0, left: 2, bottom: 0, right: 2))
        bar.heightAnchor.constraint(equalToConstant: 48).isActive = true

        let (s, t) = buildTable([
            ColumnSpec(title: L10n.t(.appsColumnName), key: "name", width: 260),
            ColumnSpec(title: L10n.t(.appsColumnBundle), key: "bundle", width: 250),
            ColumnSpec(title: L10n.t(.appsColumnPath), key: "path", width: 300),
        ])
        table = t
        t.dataSource = self
        t.delegate = self

        let (os, otv) = outputTextView()
        output = otv
        otv.string = L10n.t(.appsEmptyHint)
        let outCard = CardView(padding: 8)
        outCard.cardContent.addSubview(os)
        Theme.fill(outCard.cardContent, with: os)
        outCard.heightAnchor.constraint(equalToConstant: 150).isActive = true

        let root = NSStackView(views: [bar, s, outCard])
        root.orientation = .vertical
        root.spacing = 12
        root.alignment = .width
        setBody(root)
        refresh()
    }

    func controlTextDidChange(_ obj: Notification) { applyFilter() }

    private func applyFilter() {
        let q = search.stringValue.trimmingCharacters(in: .whitespaces).lowercased()
        filtered = q.isEmpty ? apps : apps.filter {
            $0.name.lowercased().contains(q) || $0.bundleID.lowercased().contains(q) || $0.path.lowercased().contains(q)
        }
        countLabel.stringValue = L10n.f(.appsCountFormat, filtered.count, apps.count)
        table?.reloadData()
    }

    @objc private func refreshAction() { refresh() }

    @objc private func cancelList() {
        cancelCurrentTask()
        setBusy(false, status: L10n.t(.shellCancelled))
        showBanner(L10n.t(.appsBannerCancelled), color: .systemOrange)
    }

    override func refresh() {
        // 列出已安装应用可能耗时一分钟，先说明并提供取消入口。
        showBanner(L10n.t(.appsBusySlowHint), color: .secondaryLabelColor)
        runAsync(L10n.t(.appsBusy)) { service in try service.appList() } done: { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let (list, cmd)):
                self.showBanner("")
                self.apps = list
                self.applyFilter()
                if list.isEmpty { self.showBanner(L10n.f(.appsBannerEmpty, cmd.exitCode), color: .systemOrange) }
            case .failure(let e):
                self.showBanner(L10n.f(.appsErrorLoad, e.localizedDescription))
            }
        }
    }

    private var selectedApp: InstalledApp? {
        guard let t = table, t.selectedRow >= 0, filtered.indices.contains(t.selectedRow) else { return nil }
        return filtered[t.selectedRow]
    }

    @objc private func revealSelection() {
        guard let a = selectedApp else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: a.path)])
    }

    @objc private func previewUninstall() {
        guard let a = selectedApp else {
            showBanner(L10n.t(.appsBannerSelectFirst), color: .systemOrange); return
        }
        let name = a.uninstallName
        runAsync(L10n.f(.appsBusyPreview, name)) { service in
            try service.textPreview(.previewUninstall(name))
        } done: { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let p):
                self.output?.string = p.usable ? p.rawOutput : L10n.t(.appsPreviewEmpty)
            case .failure(let e): self.showBanner(L10n.f(.appsErrorPreview, e.localizedDescription))
            }
        }
    }

    @objc private func executeUninstall() {
        guard let a = selectedApp else {
            showBanner(L10n.t(.appsBannerSelectFirst), color: .systemOrange); return
        }
        let action = TerminalAction.uninstall(a.uninstallName)
        guard SafetyDialogs.confirmTerminal(action, window: view.window) else { return }
        if !SafetyDialogs.runTerminal(action, presenter: view) {
            showBanner(L10n.t(.commonTerminalFailed), color: .systemOrange)
        }
    }
}

extension AppsPage: NSTableViewDataSource, NSTableViewDelegate {
    func numberOfRows(in tableView: NSTableView) -> Int { filtered.count }
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let a = filtered[safe: row], let key = tableColumn?.identifier.rawValue else { return nil }
        switch key {
        case "name": return textCell(a.name, weight: .medium)
        case "bundle": return textCell(a.bundleID, color: .secondaryLabelColor, size: 11, mono: true)
        case "path": return textCell(MoleFormat.shortPath(a.path), color: .secondaryLabelColor, size: 11, mono: true)
        default: return nil
        }
    }
}

// MARK: - 维护工具

final class MaintenancePage: BasePage {
    private let outputBox = outputTextView()
    private let resultLabel = Theme.label(L10n.t(.maintenanceHint), size: 11, color: .secondaryLabelColor)
    private let cards: [(String, String, String, ReadOnlyCommand, TerminalAction)] = [
        (L10n.t(.maintenanceOptimizeTitle), L10n.t(.maintenanceOptimizeDesc),
         "wand.and.stars", .previewOptimize, .optimize),
        (L10n.t(.maintenancePurgeTitle), L10n.t(.maintenancePurgeDesc),
         "shippingbox", .previewPurge, .purge),
        (L10n.t(.maintenanceInstallerTitle), L10n.t(.maintenanceInstallerDesc),
         "opticaldiscdrive", .previewInstaller, .installer),
        (L10n.t(.maintenanceSlimTitle), L10n.t(.maintenanceSlimDesc),
         "scissors", .previewSlim, .slim),
    ]

    init() { super.init(pageID: .maintenance) }

    override func setupBody() {
        let refreshButton = Theme.button(L10n.t(.maintenanceActionCancel), symbol: "xmark.circle", target: self, action: #selector(cancelTask))
        addAction(refreshButton)

        var cardViews: [NSView] = []
        for (i, c) in cards.enumerated() {
            let box = CardView(padding: 14)
            let icon = Theme.symbol(c.2, size: 18, tint: .controlAccentColor)
            let title = Theme.label(c.0, size: 13, weight: .semibold)
            let desc = Theme.label(c.1, size: 11, color: .secondaryLabelColor)
            desc.lineBreakMode = .byWordWrapping
            desc.maximumNumberOfLines = 2
            let preview = Theme.button(L10n.t(.maintenanceActionPreview), symbol: "eye", target: self, action: #selector(runPreview(_:)))
            preview.tag = i
            let terminal = Theme.button(L10n.t(.maintenanceActionTerminal), symbol: "terminal", target: self, action: #selector(runTerminal(_:)))
            terminal.tag = i
            terminal.contentTintColor = .systemRed
            let buttons = NSStackView(views: [preview, terminal, NSView()])
            buttons.orientation = .horizontal
            buttons.spacing = 8
            let head = NSStackView(views: [icon, title, NSView()])
            head.orientation = .horizontal
            head.spacing = 8
            head.alignment = .centerY
            let stack = NSStackView(views: [head, desc, buttons])
            stack.orientation = .vertical
            stack.spacing = 8
            stack.alignment = .leading
            box.cardContent.addSubview(stack)
            Theme.fill(box.cardContent, with: stack, insets: .init(top: 0, left: 0, bottom: 0, right: 0))
            box.heightAnchor.constraint(equalToConstant: 118).isActive = true
            cardViews.append(box)
        }
        let grid1 = NSStackView(views: Array(cardViews.prefix(2)))
        grid1.orientation = .horizontal; grid1.spacing = 12; grid1.distribution = .fillEqually
        let grid2 = NSStackView(views: Array(cardViews.suffix(2)))
        grid2.orientation = .horizontal; grid2.spacing = 12; grid2.distribution = .fillEqually

        let outCard = CardView(padding: 8)
        outCard.cardContent.addSubview(outputBox.0)
        Theme.fill(outCard.cardContent, with: outputBox.0)
        outputBox.0.heightAnchor.constraint(greaterThanOrEqualToConstant: 160).isActive = true

        let root = NSStackView(views: [grid1, grid2, resultLabel, outCard])
        root.orientation = .vertical
        root.spacing = 12
        root.alignment = .width
        setBody(root)
    }

    @objc private func cancelTask() {
        cancelCurrentTask()
        setBusy(false, status: L10n.t(.shellCancelled))
        showBanner(L10n.t(.maintenanceBannerCancelled), color: .systemOrange)
    }

    @objc private func runPreview(_ sender: NSButton) {
        guard cards.indices.contains(sender.tag) else { return }
        let c = cards[sender.tag]
        runAsync(L10n.f(.maintenanceBusy, c.0)) { service in try service.textPreview(c.3) } done: { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let p):
                self.outputBox.1.string = p.rawOutput.isEmpty ? L10n.t(.maintenanceEmpty) : p.rawOutput
                self.resultLabel.stringValue = L10n.f(.maintenanceStatusFormat,
                                                      c.0,
                                                      L10n.t(p.usable ? .maintenanceStatusOk : .maintenanceStatusPartial))
            case .failure(let e): self.showBanner(L10n.f(.maintenanceErrorPreview, e.localizedDescription))
            }
        }
    }

    @objc private func runTerminal(_ sender: NSButton) {
        guard cards.indices.contains(sender.tag) else { return }
        let action = cards[sender.tag].4
        guard SafetyDialogs.confirmTerminal(action, window: view.window) else { return }
        if !SafetyDialogs.runTerminal(action, presenter: view) {
            showBanner(L10n.t(.commonTerminalFailed), color: .systemOrange)
        }
    }

    override func refresh() {}
}

// MARK: - 操作记录

final class HistoryPage: BasePage {
    private let segment = NSSegmentedControl(labels: [L10n.t(.historySegmentSessions), L10n.t(.historySegmentDeletions)],
                                             trackingMode: .selectOne, target: nil, action: nil)
    private let sourceLabel = Theme.label("", size: 10, color: .tertiaryLabelColor)
    private let footerLabel = Theme.label(L10n.t(.historyFooter), size: 10, color: .tertiaryLabelColor)
    private var table: NSTableView?
    private var history: HistoryResult?
    private var showDeletions = false

    init() { super.init(pageID: .history) }

    override func setupBody() {
        let reload = Theme.button(L10n.t(.historyActionReload), symbol: "arrow.clockwise", primary: true, target: self, action: #selector(refreshAction))
        addAction(reload)
        segment.target = self
        segment.action = #selector(segmentChanged)
        segment.selectedSegment = 0
        segment.segmentStyle = .texturedSquare
        segment.translatesAutoresizingMaskIntoConstraints = false
        segment.widthAnchor.constraint(equalToConstant: 200).isActive = true

        let bar = CardView(padding: 10)
        let row = NSStackView(views: [segment, NSView(), sourceLabel])
        row.orientation = .horizontal
        row.spacing = 10
        row.alignment = .centerY
        bar.cardContent.addSubview(row)
        Theme.fill(bar.cardContent, with: row, insets: .init(top: 0, left: 2, bottom: 0, right: 2))
        bar.heightAnchor.constraint(equalToConstant: 48).isActive = true

        let (s, t) = buildTable([
            ColumnSpec(title: L10n.t(.historyColumnC0), key: "c0", width: 220),
            ColumnSpec(title: L10n.t(.historyColumnC1), key: "c1", width: 90),
            ColumnSpec(title: L10n.t(.historyColumnC2), key: "c2", width: 120),
            ColumnSpec(title: L10n.t(.historyColumnC3), key: "c3", width: 100),
            ColumnSpec(title: L10n.t(.historyColumnC4), key: "c4", width: 300),
        ])
        table = t
        t.dataSource = self
        t.delegate = self

        // sourceLabel 已作为工具栏右侧的一员，不能同时放进页面底部 stack
        // （NSView 只能有一个父视图，会被自动搬走，工具栏右侧因此留空）。
        let root = NSStackView(views: [bar, s, footerLabel])
        root.orientation = .vertical
        root.spacing = 12
        root.alignment = .width
        setBody(root)
        refresh()
    }

    @objc private func segmentChanged() {
        showDeletions = segment.selectedSegment == 1
        table?.reloadData()
    }
    @objc private func refreshAction() { refresh() }

    override func refresh() {
        runAsync(L10n.t(.historyBusy)) { service in try service.history(limit: 100) } done: { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let (h, cmd)):
                guard let h else {
                    self.showBanner(L10n.f(.historyErrorUnparsable, cmd.exitCode)); return
                }
                self.history = h
                self.sourceLabel.stringValue = L10n.f(.historySourceFormat, MoleFormat.shortPath(h.operationsLog))
                self.table?.reloadData()
            case .failure(let e): self.showBanner(L10n.f(.historyErrorLoad, e.localizedDescription))
            }
        }
    }
}

extension HistoryPage: NSTableViewDataSource, NSTableViewDelegate {
    func numberOfRows(in tableView: NSTableView) -> Int {
        showDeletions ? (history?.deletions.count ?? 0) : (history?.sessions.count ?? 0)
    }
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let key = tableColumn?.identifier.rawValue ?? ""
        if showDeletions {
            guard let d = history?.deletions[safe: row] else { return nil }
            switch key {
            case "c0": return textCell(d.timestamp, size: 11, mono: true)
            case "c1": return textCell(d.mode, size: 11)
            case "c2": return textCell(MoleFormat.bytes(d.sizeKB * 1024), size: 11, mono: true, alignment: .right)
            case "c3": return textCell(d.status, color: .secondaryLabelColor, size: 11)
            case "c4": return textCell(MoleFormat.shortPath(d.path), color: .secondaryLabelColor, size: 11, mono: true)
            default: return nil
            }
        }
        guard let s = history?.sessions[safe: row] else { return nil }
        switch key {
        case "c0": return textCell("\(s.command)  ·  \(s.startedAt)", weight: .medium, size: 11)
        case "c1": return textCell("\(s.items)", size: 11, mono: true, alignment: .right)
        case "c2": return textCell(s.size, size: 11, mono: true, alignment: .right)
        case "c3": return textCell(L10n.f(.historySessionRemovedTrashed, s.removed, s.trashed), color: .secondaryLabelColor, size: 11)
        case "c4": return textCell(s.failedTasks > 0 ? L10n.f(.historySessionFailedCount, s.failedTasks) : L10n.t(.historySessionDone),
                                   color: s.failedTasks > 0 ? .systemOrange : .systemGreen, size: 11)
        default: return nil
        }
    }
}

// MARK: - 设置

final class SettingsPage: BasePage {
    private let binaryLabel = Theme.label("", size: 11, mono: true)
    private let directoryLabel = Theme.label("", size: 11, mono: true)
    private let versionLabel = Theme.label("", size: 11, color: .secondaryLabelColor)
    private let selfTestLabel = Theme.label("", size: 11, color: .secondaryLabelColor)
    private let outputBox = outputTextView()
    private var languagePopUp: NSPopUpButton?

    init() { super.init(pageID: .settings) }

    override func setupBody() {
        let chooseBinary = Theme.button(L10n.t(.settingsActionChooseBinary), symbol: "terminal", target: self, action: #selector(chooseBinary))
        let redetectButton = Theme.button(L10n.t(.settingsActionRedetect), symbol: "arrow.clockwise", target: self, action: #selector(redetect))
        let chooseDirectory = Theme.button(L10n.t(.settingsActionChooseDir), symbol: "folder", target: self, action: #selector(chooseDirectory))
        let runCheck = Theme.button(L10n.t(.settingsActionSelfTest), symbol: "checkmark.shield", primary: true, target: self, action: #selector(runContractCheck))
        [chooseBinary, redetectButton, chooseDirectory, runCheck].forEach { addAction($0) }

        let binaryCard = CardView()
        let bTitle = Theme.label(L10n.t(.settingsBinaryTitle), size: 13, weight: .semibold)
        let bDesc = Theme.label(L10n.t(.settingsBinaryDesc), size: 11, color: .secondaryLabelColor)
        let bStack = NSStackView(views: [bTitle, binaryLabel, bDesc])
        bStack.orientation = .vertical; bStack.spacing = 6; bStack.alignment = .leading
        binaryCard.cardContent.addSubview(bStack)
        Theme.fill(binaryCard.cardContent, with: bStack, insets: .init(top: 0, left: 0, bottom: 0, right: 0))
        binaryCard.heightAnchor.constraint(equalToConstant: 96).isActive = true

        let dirCard = CardView()
        let dTitle = Theme.label(L10n.t(.settingsDirTitle), size: 13, weight: .semibold)
        let dDesc = Theme.label(L10n.t(.settingsDirDesc), size: 11, color: .secondaryLabelColor)
        let dStack = NSStackView(views: [dTitle, directoryLabel, dDesc])
        dStack.orientation = .vertical; dStack.spacing = 6; dStack.alignment = .leading
        dirCard.cardContent.addSubview(dStack)
        Theme.fill(dirCard.cardContent, with: dStack, insets: .init(top: 0, left: 0, bottom: 0, right: 0))
        dirCard.heightAnchor.constraint(equalToConstant: 96).isActive = true

        let langCard = CardView()
        let lTitle = Theme.label(L10n.t(.settingsLanguageTitle), size: 13, weight: .semibold)
        let lDesc = Theme.label(L10n.t(.settingsLanguageDesc), size: 11, color: .secondaryLabelColor)
        let popUp = NSPopUpButton(frame: .zero, pullsDown: false)
        popUp.translatesAutoresizingMaskIntoConstraints = false
        popUp.target = self
        popUp.action = #selector(languageChanged(_:))
        popUp.font = Theme.font(12)
        let metas = L10n.availableLocales()
        popUp.addItem(withTitle: L10n.t(.settingsLanguageSystem))
        for m in metas { popUp.addItem(withTitle: m.displayName) }
        popUp.selectItem(at: min(MoleSettings.shared.appLanguage == "system" ? 0 : (metas.firstIndex { $0.code == MoleSettings.shared.appLanguage } ?? -1) + 1, popUp.numberOfItems - 1))
        languagePopUp = popUp
        let lStack = NSStackView(views: [lTitle, popUp, lDesc])
        lStack.orientation = .vertical; lStack.spacing = 6; lStack.alignment = .leading
        popUp.widthAnchor.constraint(equalToConstant: 260).isActive = true
        langCard.cardContent.addSubview(lStack)
        Theme.fill(langCard.cardContent, with: lStack, insets: .init(top: 0, left: 0, bottom: 0, right: 0))
        langCard.heightAnchor.constraint(equalToConstant: 96).isActive = true

        let safetyCard = CardView()
        let sTitle = Theme.label(L10n.t(.settingsSafetyTitle), size: 13, weight: .semibold)
        let s1 = Theme.label(L10n.t(.settingsSafety1), size: 11, color: .secondaryLabelColor)
        let s2 = Theme.label(L10n.t(.settingsSafety2), size: 11, color: .secondaryLabelColor)
        let s3 = Theme.label(L10n.t(.settingsSafety3), size: 11, color: .secondaryLabelColor)
        let s4 = Theme.label(L10n.t(.settingsSafety4), size: 11, color: .secondaryLabelColor)
        let sStack = NSStackView(views: [sTitle, s1, s2, s3, s4])
        sStack.orientation = .vertical; sStack.spacing = 6; sStack.alignment = .leading
        safetyCard.cardContent.addSubview(sStack)
        Theme.fill(safetyCard.cardContent, with: sStack, insets: .init(top: 0, left: 0, bottom: 0, right: 0))
        safetyCard.heightAnchor.constraint(equalToConstant: 140).isActive = true

        let checkCard = CardView(padding: 8)
        let cStack = NSStackView(views: [selfTestLabel, outputBox.0])
        cStack.orientation = .vertical; cStack.spacing = 8; cStack.alignment = .leading
        outputBox.0.widthAnchor.constraint(equalTo: cStack.widthAnchor).isActive = true
        checkCard.cardContent.addSubview(cStack)
        Theme.fill(checkCard.cardContent, with: cStack)
        checkCard.heightAnchor.constraint(equalToConstant: 190).isActive = true

        let root = NSStackView(views: [binaryCard, dirCard, langCard, safetyCard, checkCard, NSView(), versionLabel])
        root.orientation = .vertical
        root.spacing = 12
        root.alignment = .width

        // 设置页内容天然比窗口高（新增语言卡后 required=821 > available=740）。
        // 硬压卡片高度会把标题顶到压住红绿灯，正确做法是内容区可滚动：
        // 滚动视图占满剩余空间，超出部分内部滚动，页面头部永远不动。
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = root
        root.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            root.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            root.trailingAnchor.constraint(equalTo: scroll.contentView.trailingAnchor),
            root.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            root.bottomAnchor.constraint(equalTo: scroll.contentView.bottomAnchor),
            root.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
        ])
        setBody(scroll)
        redetect()
    }

    @objc private func languageChanged(_ sender: NSPopUpButton) {
        let metas = L10n.availableLocales()
        let index = sender.indexOfSelectedItem
        let code: String
        if index <= 0 {
            code = "system"
        } else if index - 1 < metas.count {
            code = metas[index - 1].code
        } else {
            code = "system"
        }
        MoleSettings.shared.appLanguage = code
        let name = code == "system" ? L10n.t(.settingsLanguageSystem) : (metas.first { $0.code == code }?.displayName ?? code)
        showBanner(L10n.f(.settingsBannerLanguageSet, name), color: .systemGreen)
    }

    @objc private func redetect() {
        let path = MoleSettings.shared.resolvedBinary()
        binaryLabel.stringValue = path.map { L10n.f(.settingsBinaryFound, $0) } ?? L10n.t(.settingsBinaryMissing)
        binaryLabel.textColor = path == nil ? .systemRed : .systemGreen
        directoryLabel.stringValue = MoleFormat.shortPath(MoleSettings.shared.defaultAnalyzePath)
        versionLabel.stringValue = L10n.f(.settingsVersionFormat, AppVersion.current)
        selfTestLabel.stringValue = L10n.t(.settingsSelfTestNever)
    }

    @objc private func chooseBinary() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(fileURLWithPath: "/opt/homebrew/bin")
        guard let window = view.window else { return }
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            MoleSettings.shared.customBinaryPath = url.path
            self?.service = MoleService(executablePath: url.path)
            self?.redetect()
            self?.showBanner(L10n.t(.settingsBannerBinarySet), color: .systemGreen)
        }
    }

    @objc private func chooseDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        guard let window = view.window else { return }
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            MoleSettings.shared.defaultAnalyzePath = url.path
            self?.directoryLabel.stringValue = MoleFormat.shortPath(url.path)
        }
    }

    @objc private func runContractCheck() {
        setBusy(true, status: L10n.t(.settingsSelfTestBusy))
        PageTask.queue.async { [weak self] in
            let report = MoleSelfTest.run(includeIntegration: true, includeSlow: false)
            DispatchQueue.main.async {
                guard let self else { return }
                self.setBusy(false, status: L10n.t(.settingsSelfTestUpdated))
                let failures = report.checks.filter { !$0.passed }
                self.selfTestLabel.stringValue = L10n.f(.settingsSelfTestSummary, report.passed, report.total,
                                                       report.failed, report.duration, report.moleVersion)
                self.selfTestLabel.textColor = report.allPassed ? .systemGreen : .systemRed
                var text = report.allPassed ? L10n.t(.settingsSelfTestPass) : L10n.t(.settingsSelfTestFail)
                text += failures.map { "✗ \($0.name) — \($0.detail)" }.joined(separator: "\n")
                if failures.isEmpty { text += report.checks.filter { $0.category == "integration" }.map { "✓ \($0.name) — \($0.detail)" }.joined(separator: "\n") }
                self.outputBox.1.string = text
            }
        }
    }

    override func refresh() {}
}
