import AppKit
import Foundation
import MoleCore

extension BasePage {
    func navigate(_ id: PageID) {
        (view.window?.contentViewController as? RootViewController)?.select(id)
    }
}

// MARK: - 通用表格工厂

struct ColumnSpec {
    let title: String
    let key: String
    let width: CGFloat
}

func buildTable(_ specs: [ColumnSpec]) -> (NSScrollView, NSTableView) {
    let table = NSTableView()
    table.rowHeight = 30
    table.style = .inset
    table.usesAlternatingRowBackgroundColors = false
    table.gridStyleMask = []
    table.allowsMultipleSelection = false
    // 让最后一列吸收剩余宽度：否则列宽合计小于表格宽度时右侧留一条空白带。
    table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
    // documentView 必须保留 autoresizing mask，否则 NSScrollView 拿到 .zero frame。
    for s in specs {
        let c = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(s.key))
        c.title = s.title
        c.width = s.width
        c.minWidth = 60
        c.resizingMask = [.autoresizingMask, .userResizingMask]
        table.addTableColumn(c)
    }
    let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.setContentHuggingPriority(.defaultLow, for: .vertical)
        scroll.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
    return (scroll, table)
}

func textCell(_ text: String,
              color: NSColor = .labelColor,
              weight: NSFont.Weight = .regular,
              size: CGFloat = 12,
              mono: Bool = false,
              alignment: NSTextAlignment = .left) -> NSTableCellView {
    let cell = NSTableCellView()
    let f = NSTextField(labelWithString: text)
    f.font = mono ? Theme.mono(size, weight) : Theme.font(size, weight)
    f.textColor = color
    f.alignment = alignment
    f.lineBreakMode = .byTruncatingTail
    f.translatesAutoresizingMaskIntoConstraints = false
    cell.addSubview(f)
    cell.textField = f
    NSLayoutConstraint.activate([
        f.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 6),
        f.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -6),
        f.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
    ])
    return cell
}

func centeredEmpty(_ text: String) -> NSView {
    let v = NSView()
    let l = Theme.label(text, size: 12, color: .tertiaryLabelColor, alignment: .center)
    v.addSubview(l)
    NSLayoutConstraint.activate([
        l.centerXAnchor.constraint(equalTo: v.centerXAnchor),
        l.centerYAnchor.constraint(equalTo: v.centerYAnchor),
    ])
    return v
}

// MARK: - 概览

final class OverviewPage: BasePage {
    private let diskCard = StatCard(title: L10n.t(.overviewCardDisk), icon: "internaldrive", tint: .systemBlue)
    private let healthCard = StatCard(title: L10n.t(.overviewCardHealth), icon: "heart.text.square", tint: .systemGreen)
    private let memoryCard = StatCard(title: L10n.t(.overviewCardMemory), icon: "memorychip", tint: .systemOrange)
    private let cpuCard = StatCard(title: L10n.t(.overviewCardCpu), icon: "cpu", tint: .systemPurple)
    private let diskMeter = MeterView()
    private let diskDetail = Theme.label(L10n.t(.commonNotLoaded), size: 11, color: .secondaryLabelColor)
    private let sourceLabel = Theme.label(L10n.t(.overviewSourceIdle), size: 10, color: .tertiaryLabelColor)
    private let infoLabels: [NSTextField] = (0..<5).map { _ in Theme.label("—", size: 11, color: .secondaryLabelColor) }
    private let procLabels: [NSTextField] = (0..<5).map { _ in Theme.label("—", size: 11, color: .secondaryLabelColor) }
    private var snapshot: StatusSnapshot?

    init() { super.init(pageID: .overview) }

    override func setupBody() {
        let refreshButton = Theme.button(L10n.t(.overviewActionRefresh), symbol: "arrow.clockwise", target: self, action: #selector(refreshAction))
        addAction(refreshButton)

        let stats = NSStackView(views: [diskCard, healthCard, memoryCard, cpuCard])
        stats.orientation = .horizontal
        stats.spacing = 12
        stats.distribution = .fillEqually
        stats.translatesAutoresizingMaskIntoConstraints = false
        stats.heightAnchor.constraint(equalToConstant: 128).isActive = true

        let diskBox = CardView()
        let diskTitle = Theme.label(L10n.t(.overviewDiskTitle), size: 13, weight: .semibold)
        let diskStack = NSStackView(views: [diskTitle, diskMeter, diskDetail])
        diskStack.orientation = .vertical
        diskStack.spacing = 10
        diskStack.alignment = .leading
        diskBox.cardContent.addSubview(diskStack)
        Theme.fill(diskBox.cardContent, with: diskStack, insets: NSEdgeInsets(top: 2, left: 2, bottom: 2, right: 2))
        diskMeter.heightAnchor.constraint(equalToConstant: 8).isActive = true

        let quickBox = CardView()
        let quickTitle = Theme.label(L10n.t(.overviewQuickTitle), size: 13, weight: .semibold)
        let b1 = Theme.button(L10n.t(.overviewQuickClean), symbol: "sparkles", target: self, action: #selector(goClean))
        let b2 = Theme.button(L10n.t(.overviewQuickAnalyze), symbol: "chart.pie", target: self, action: #selector(goAnalyze))
        let b3 = Theme.button(L10n.t(.overviewQuickHistory), symbol: "clock.arrow.circlepath", target: self, action: #selector(goHistory))
        let b4 = Theme.button(L10n.t(.overviewQuickSafety), symbol: "hand.raised", target: self, action: #selector(goSettings))
        let quickRow = NSStackView(views: [b1, b2, b3, b4, NSView()])
        quickRow.orientation = .horizontal
        quickRow.spacing = 10
        quickRow.alignment = .centerY
        let quickStack = NSStackView(views: [quickTitle, quickRow])
        quickStack.orientation = .vertical
        quickStack.spacing = 12
        quickStack.alignment = .leading
        quickBox.cardContent.addSubview(quickStack)
        Theme.fill(quickBox.cardContent, with: quickStack, insets: NSEdgeInsets(top: 2, left: 2, bottom: 2, right: 2))
        NSLayoutConstraint.activate([
            quickBox.heightAnchor.constraint(equalToConstant: 92),
            diskBox.heightAnchor.constraint(equalToConstant: 104),
        ])

        let infoCard = CardView()
        let leftTitle = Theme.label(L10n.t(.overviewInfoTitle), size: 13, weight: .semibold)
        let rightTitle = Theme.label(L10n.t(.overviewProcTitle), size: 13, weight: .semibold)
        let leftCol = NSStackView(views: [leftTitle] + infoLabels)
        leftCol.orientation = .vertical; leftCol.spacing = 5; leftCol.alignment = .leading
        let rightCol = NSStackView(views: [rightTitle] + procLabels)
        rightCol.orientation = .vertical; rightCol.spacing = 5; rightCol.alignment = .leading
        let cols = NSStackView(views: [leftCol, rightCol])
        cols.orientation = .horizontal; cols.spacing = 20; cols.distribution = .fillEqually
        let infoStack = NSStackView(views: [cols])
        infoStack.orientation = .vertical; infoStack.alignment = .leading
        cols.widthAnchor.constraint(equalTo: infoStack.widthAnchor).isActive = true
        infoCard.cardContent.addSubview(infoStack)
        Theme.fill(infoCard.cardContent, with: infoStack, insets: .init(top: 0, left: 0, bottom: 0, right: 0))
        infoCard.heightAnchor.constraint(equalToConstant: 156).isActive = true

        let root = NSStackView(views: [stats, diskBox, quickBox, infoCard, NSView(), sourceLabel])
        root.orientation = .vertical
        root.spacing = 14
        root.alignment = .width
        setBody(root)
        refresh()
    }

    @objc private func refreshAction() { refresh() }
    @objc private func goClean() { navigate(.clean) }
    @objc private func goAnalyze() { navigate(.analyze) }
    @objc private func goHistory() { navigate(.history) }
    @objc private func goSettings() { navigate(.settings) }

    override func refresh() {
        runAsync(L10n.t(.overviewBusy)) { service in try service.status() } done: { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let (snapshot, cmd)):
                guard let s = snapshot else {
                    self.showBanner(L10n.f(.overviewErrorUnparsable, cmd.exitCode))
                    return
                }
                self.snapshot = s
                let disk = s.primaryDisk
                let free = max(0, (disk?.total ?? 0) - (disk?.used ?? 0))
                self.diskCard.set(value: MoleFormat.bytes(free),
                                  detail: L10n.f(.overviewStatDiskDetail,
                                                 MoleFormat.bytes(disk?.total ?? 0),
                                                 MoleFormat.percent(disk?.usedPercent ?? 0)),
                                  fraction: (disk?.usedPercent ?? 0) / 100, color: .systemBlue)
                self.healthCard.set(value: "\(s.healthScore)", detail: s.healthMessage,
                                    fraction: Double(s.healthScore) / 100,
                                    color: s.healthScore >= 80 ? .systemGreen : .systemOrange)
                self.memoryCard.set(value: MoleFormat.percent(s.memoryPercent),
                                    detail: L10n.f(.overviewStatMemDetail,
                                                   MoleFormat.bytes(s.memoryUsed),
                                                   MoleFormat.bytes(s.memoryTotal),
                                                   s.memoryPressure),
                                    fraction: s.memoryPercent / 100,
                                    color: s.memoryPercent > 85 ? .systemOrange : .systemGreen)
                self.cpuCard.set(value: MoleFormat.percent(s.cpuUsage, digits: 1),
                                 detail: L10n.f(.overviewStatCpuDetail, s.coreCount, s.cpuModel, s.uptime),
                                 fraction: s.cpuUsage / 100, color: .systemPurple)
                self.diskMeter.fraction = (disk?.usedPercent ?? 0) / 100
                self.diskMeter.tint = (disk?.usedPercent ?? 0) > 90 ? .systemRed : .controlAccentColor
                self.diskDetail.stringValue = L10n.f(.overviewDiskDetail,
                                                     disk?.mount ?? "/",
                                                     MoleFormat.bytes(disk?.used ?? 0),
                                                     MoleFormat.bytes(disk?.total ?? 0),
                                                     MoleFormat.bytes(s.trashSize))
                self.sourceLabel.stringValue = L10n.f(.overviewSourceLoaded, s.collectedAt)
                let info = [
                    L10n.f(.overviewInfoModel, s.hardwareModel),
                    L10n.f(.overviewInfoChip, s.cpuModel),
                    L10n.f(.overviewInfoOs, s.osVersion),
                    L10n.f(.overviewInfoMemory, s.totalRAM, MoleFormat.bytes(s.swapUsed)),
                    L10n.f(.overviewInfoHost, s.host, s.uptime),
                ]
                for (i, text) in info.enumerated() where i < self.infoLabels.count { self.infoLabels[i].stringValue = text }
                let procs = s.topProcesses.prefix(5)
                for (i, p) in procs.enumerated() {
                    self.procLabels[i].stringValue = L10n.f(.overviewProcRow,
                                                            p.name,
                                                            MoleFormat.percent(p.cpu, digits: 1),
                                                            MoleFormat.bytes(p.memory))
                }
                if procs.isEmpty { self.procLabels[0].stringValue = L10n.t(.overviewProcEmpty) }
                if !cmd.stderr.isEmpty { self.showBanner(L10n.f(.overviewDiag, String(cmd.stderr.prefix(120))), color: .systemOrange) }
            case .failure(let e):
                self.showBanner(L10n.f(.overviewErrorLoad, e.localizedDescription))
            }
        }
    }
}

// MARK: - 清理预览

private enum CleanRow {
    case section(String)
    case item(Int)
}

final class CleanPage: BasePage {
    private let summaryBox = CardView()
    private let potentialLabel = Theme.label("—", size: 21, weight: .semibold)
    private let itemsLabel = Theme.label("—", size: 12, color: .secondaryLabelColor)
    private let selectedLabel = Theme.label(L10n.t(.cleanSelectedNone), size: 12, weight: .medium, color: .controlAccentColor)
    private let footNote = Theme.label(L10n.t(.cleanFootnote), size: 10, color: .tertiaryLabelColor)
    private var scroll: NSScrollView?
    private var table: NSTableView?
    private var preview: CleanPreview?
    private var rows: [CleanRow] = []
    private var rawOutput = ""

    init() { super.init(pageID: .clean) }

    override func setupBody() {
        let rescan = Theme.button(L10n.t(.commonRescan), symbol: "arrow.clockwise", primary: true, target: self, action: #selector(refreshAction))
        let cancel = Theme.button(L10n.t(.cleanActionCancelScan), symbol: "xmark.circle", target: self, action: #selector(cancelScan))
        let selectAll = Theme.button(L10n.t(.cleanActionToggleAll), target: self, action: #selector(toggleAll))
        let copy = Theme.button(L10n.t(.cleanActionCopy), symbol: "doc.on.doc", target: self, action: #selector(copyCommand))
        let execute = Theme.button(L10n.t(.cleanActionExecute), symbol: "terminal", target: self, action: #selector(executeInTerminal))
        execute.contentTintColor = .systemRed
        let raw = Theme.button(L10n.t(.cleanActionRaw), symbol: "text.alignleft", target: self, action: #selector(showRaw))
        [rescan, cancel, selectAll, raw, copy, execute].forEach { addAction($0) }

        let title = Theme.label(L10n.t(.cleanTitlePotential), size: 11, weight: .medium, color: .secondaryLabelColor)
        let stack = NSStackView(views: [title, potentialLabel, itemsLabel, NSView(), selectedLabel])
        stack.orientation = .vertical
        stack.spacing = 4
        stack.alignment = .leading
        summaryBox.cardContent.addSubview(stack)
        Theme.fill(summaryBox.cardContent, with: stack, insets: NSEdgeInsets(top: 2, left: 2, bottom: 2, right: 2))
        summaryBox.heightAnchor.constraint(equalToConstant: 104).isActive = true

        let (s, t) = buildTable([ColumnSpec(title: L10n.t(.cleanColumnMain), key: "main", width: 720)])
        s.hasVerticalScroller = true
        scroll = s; table = t
        t.dataSource = self
        t.delegate = self
        t.allowsMultipleSelection = false

        let root = NSStackView(views: [summaryBox, s, footNote])
        root.orientation = .vertical
        root.spacing = 12
        root.alignment = .width
        setBody(root)
        refresh()
    }

    @objc private func refreshAction() { refresh() }

    @objc private func cancelScan() {
        cancelCurrentTask()
        setBusy(false, status: L10n.t(.shellCancelled))
        restoreFootnote()
        showBanner(L10n.t(.cleanBannerCancelled), color: .systemOrange)
    }

    private let footnoteText = L10n.t(.cleanFootnote)
    private func restoreFootnote() { footNote.stringValue = footnoteText }

    override func refresh() {
        // App caches 统计在大容量机器上可能持续数分钟，先明确告知并允许中止。
        footNote.stringValue = L10n.t(.cleanFootnoteScanning)
        runAsync(L10n.t(.cleanBusy)) { service in try service.cleanPreview() } done: { [weak self] result in
            self?.restoreFootnote()
            guard let self else { return }
            switch result {
            case .success(let (preview, cmd)):
                self.rawOutput = preview?.rawOutput ?? MoleFormat.stripANSI(cmd.stdout)
                if cmd.timedOut {
                    self.showBanner(L10n.f(.cleanBannerTimeout, Int(cmd.duration)), color: .systemOrange)
                    return
                }
                guard let p = preview else {
                    self.showBanner(L10n.f(.cleanBannerNoList, cmd.exitCode), color: .systemOrange)
                    return
                }
                self.preview = p
                self.rebuildRows()
                self.potentialLabel.stringValue = p.potentialSpaceText
                self.itemsLabel.stringValue = L10n.f(.cleanItemsFormat,
                                                     p.items.count,
                                                     p.itemCountText,
                                                     MoleFormat.shortPath(p.sourceFile))
                self.updateSelected()
                self.table?.reloadData()
                if !cmd.stderr.isEmpty {
                    self.showBanner(L10n.f(.cleanDiag, String(cmd.stderr.prefix(120))), color: .systemOrange)
                }
            case .failure(let e):
                self.showBanner(L10n.f(.cleanErrorScan, e.localizedDescription))
            }
        }
    }

    private func rebuildRows() {
        rows = []
        guard let p = preview else { return }
        for section in p.sections {
            rows.append(.section(section))
            for (i, item) in p.items.enumerated() where item.section == section {
                rows.append(.item(i))
            }
        }
    }

    private func updateSelected() {
        selectedLabel.stringValue = L10n.f(.cleanSelectedFormat,
                                           MoleFormat.bytes(preview?.selectedBytes ?? 0),
                                           MoleFormat.bytes(preview?.totalBytes ?? 0))
    }

    @objc private func toggleItem(_ sender: NSButton) {
        guard var p = preview, sender.tag < p.items.count else { return }
        p.items[sender.tag].selected.toggle()
        preview = p
        updateSelected()
    }

    @objc private func toggleAll() {
        guard var p = preview else { return }
        let target = !p.items.allSatisfy(\.selected)
        for i in p.items.indices { p.items[i].selected = target }
        preview = p
        table?.reloadData()
        updateSelected()
    }

    @objc private func copyCommand() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(TerminalAction.clean.shellLine, forType: .string)
        showBanner(L10n.f(.cleanInfoCopied, TerminalAction.clean.shellLine), color: .systemGreen)
    }

    @objc private func executeInTerminal() {
        guard SafetyDialogs.confirmTerminal(.clean, window: view.window) else { return }
        if !SafetyDialogs.openInTerminal(TerminalAction.clean.shellLine) {
            showBanner(L10n.t(.commonTerminalFailed), color: .systemOrange)
        }
    }

    @objc private func showRaw() {
        let alert = NSAlert()
        alert.messageText = L10n.t(.cleanRawTitle)
        alert.informativeText = String(rawOutput.prefix(1800))
        alert.addButton(withTitle: L10n.t(.commonOk))
        alert.runModal()
    }
}

extension CleanPage: NSTableViewDataSource, NSTableViewDelegate {
    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, isGroupRow row: Int) -> Bool {
        if let r = rows[safe: row], case .section = r { return true }
        return false
    }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        if let r = rows[safe: row], case .section = r { return 26 }
        return 30
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let r = rows[safe: row], let p = preview else { return nil }
        switch r {
        case .section(let name):
            let c = textCell(name, color: .secondaryLabelColor, weight: .semibold, size: 11)
            return c
        case .item(let i):
            guard i < p.items.count else { return nil }
            let item = p.items[i]
            let cell = NSTableCellView()
            let check = NSButton(checkboxWithTitle: "", target: self, action: #selector(toggleItem(_:)))
            check.tag = i
            check.state = item.selected ? .on : .off
            check.translatesAutoresizingMaskIntoConstraints = false
            let path = Theme.label(MoleFormat.shortPath(item.path), size: 11, mono: true)
            path.lineBreakMode = .byTruncatingMiddle
            let size = Theme.label(item.sizeKnown ? MoleFormat.bytes(item.sizeBytes) : L10n.t(.cleanSizeUnknown),
                                   size: 11, weight: .medium, color: .secondaryLabelColor, mono: true, alignment: .right)
            let badge = Theme.badge(L10n.t(.cleanBadge), color: .systemGreen)
            cell.addSubview(check); cell.addSubview(path); cell.addSubview(size); cell.addSubview(badge)
            NSLayoutConstraint.activate([
                check.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 8),
                check.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                path.leadingAnchor.constraint(equalTo: check.trailingAnchor, constant: 8),
                path.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                badge.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -10),
                badge.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                size.trailingAnchor.constraint(equalTo: badge.leadingAnchor, constant: -10),
                size.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                size.widthAnchor.constraint(equalToConstant: 84),
                path.trailingAnchor.constraint(lessThanOrEqualTo: size.leadingAnchor, constant: -8),
            ])
            return cell
        }
    }
}

// MARK: - 磁盘分析

final class AnalyzePage: BasePage {
    private let pathLabel = Theme.label("", size: 11, weight: .medium, mono: true)
    private let totalLabel = Theme.label(L10n.t(.analyzeNotScanned), size: 11, color: .secondaryLabelColor)
    private let treemap = TreemapView()
    private var table: NSTableView?
    private var result: AnalyzeResult?
    private var currentPath: String = MoleSettings.shared.defaultAnalyzePath

    init() { super.init(pageID: .analyze) }

    override func setupBody() {
        let choose = Theme.button(L10n.t(.analyzeActionChoose), symbol: "folder", target: self, action: #selector(chooseFolder))
        let up = Theme.button(L10n.t(.analyzeActionUp), symbol: "arrow.up", target: self, action: #selector(goUp))
        let rescan = Theme.button(L10n.t(.commonRescan), symbol: "arrow.clockwise", primary: true, target: self, action: #selector(refreshAction))
        let reveal = Theme.button(L10n.t(.commonReveal), symbol: "finder", target: self, action: #selector(revealSelection))
        let trash = Theme.button(L10n.t(.analyzeActionTrash), symbol: "trash", target: self, action: #selector(trashSelection))
        trash.contentTintColor = .systemRed
        [choose, up, reveal, trash, rescan].forEach { addAction($0) }

        let pathBar = CardView(padding: 10)
        let row = NSStackView(views: [pathLabel, NSView(), totalLabel])
        row.orientation = .horizontal
        row.spacing = 10
        row.alignment = .centerY
        pathBar.cardContent.addSubview(row)
        Theme.fill(pathBar.cardContent, with: row, insets: NSEdgeInsets(top: 0, left: 2, bottom: 0, right: 2))
        pathBar.heightAnchor.constraint(equalToConstant: 40).isActive = true
        // 路径栏左侧加一道冰川雾竖条，作为「当前位置」的结构性标记
        let pathMark = NSView()
        pathMark.wantsLayer = true
        pathMark.layer?.backgroundColor = Penguin.structure.cgColor
        pathMark.layer?.cornerRadius = 2
        pathMark.translatesAutoresizingMaskIntoConstraints = false
        pathBar.cardContent.addSubview(pathMark)
        NSLayoutConstraint.activate([
            pathMark.leadingAnchor.constraint(equalTo: pathBar.cardContent.leadingAnchor),
            pathMark.centerYAnchor.constraint(equalTo: pathBar.cardContent.centerYAnchor),
            pathMark.widthAnchor.constraint(equalToConstant: 3),
            pathMark.heightAnchor.constraint(equalToConstant: 16),
            row.leadingAnchor.constraint(equalTo: pathMark.trailingAnchor, constant: 10),
        ])

        treemap.translatesAutoresizingMaskIntoConstraints = false
        treemap.heightAnchor.constraint(equalToConstant: 220).isActive = true
        treemap.wantsLayer = true
        treemap.layer?.cornerRadius = 10
        treemap.onSelect = { [weak self] entry in
            guard let self, let idx = self.result?.entries.firstIndex(where: { $0.path == entry.path }) else { return }
            self.table?.selectRowIndexes(IndexSet(integer: idx), byExtendingSelection: false)
        }
        treemap.onDoubleClick = { [weak self] entry in
            guard entry.isDir else { return }
            self?.currentPath = entry.path
            self?.refresh()
        }

        let (s, t) = buildTable([
            ColumnSpec(title: L10n.t(.analyzeColumnName), key: "name", width: 300),
            ColumnSpec(title: L10n.t(.analyzeColumnSize), key: "size", width: 110),
            ColumnSpec(title: L10n.t(.analyzeColumnRatio), key: "ratio", width: 104),
            ColumnSpec(title: L10n.t(.analyzeColumnType), key: "type", width: 100),
        ])
        table = t
        t.dataSource = self
        t.delegate = self
        t.doubleAction = #selector(drillDown)
        t.target = self
        t.rowSizeStyle = .default

        let note = Theme.label(L10n.t(.analyzeNote), size: 10, color: .tertiaryLabelColor)
        let root = NSStackView(views: [pathBar, treemap, s, note])
        root.orientation = .vertical
        root.spacing = 12
        root.alignment = .width
        setBody(root)
        refresh()
    }

    @objc private func refreshAction() { refresh() }

    /// 扫描是否已有结果——供自动化巡检判断「可以截图了」。
    var hasScanResult: Bool { result != nil }

    override func refresh() {
        pathLabel.stringValue = MoleFormat.shortPath(currentPath)
        guard MoleSafety.isSafeAnalyzePath(currentPath) else {
            showBanner(L10n.t(.analyzeBannerBlocked), color: .systemOrange)
            return
        }
        let path = currentPath
        runAsync(L10n.t(.analyzeBusy)) { service in try service.analyze(path) } done: { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let (r, cmd)):
                guard let a = r else {
                    self.showBanner(L10n.f(.analyzeErrorUnparsable, cmd.exitCode), color: .systemOrange)
                    return
                }
                self.result = a
                self.treemap.entries = a.entries
                self.totalLabel.stringValue = L10n.f(.analyzeTotalFormat,
                                                     MoleFormat.bytes(a.totalSize),
                                                     a.totalFiles,
                                                     a.entries.count)
                self.table?.reloadData()
            case .failure(let e):
                self.showBanner(L10n.f(.analyzeErrorLoad, e.localizedDescription))
            }
        }
    }

    @objc private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(fileURLWithPath: currentPath)
        guard let window = view.window else { return }
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            self?.currentPath = url.path
            MoleSettings.shared.defaultAnalyzePath = url.path
            self?.refresh()
        }
    }

    @objc private func goUp() {
        let parent = (currentPath as NSString).deletingLastPathComponent
        guard parent != currentPath, MoleSafety.isSafeAnalyzePath(parent) else { return }
        currentPath = parent
        refresh()
    }

    @objc private func drillDown() {
        guard let t = table, t.selectedRow >= 0, let e = result?.entries[safe: t.selectedRow], e.isDir else { return }
        currentPath = e.path
        refresh()
    }

    private var selectedEntry: AnalyzeEntry? {
        guard let t = table, t.selectedRow >= 0,
              let entries = result?.entries, entries.indices.contains(t.selectedRow) else { return nil }
        return entries[t.selectedRow]
    }

    @objc private func revealSelection() {
        guard let e = selectedEntry else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: e.path)])
    }

    @objc private func trashSelection() {
        guard let e = selectedEntry else { return }
        guard SafetyDialogs.confirmTrash(paths: [e.path], window: view.window) else { return }
        do {
            let n = try SafetyDialogs.trash(paths: [e.path])
            showBanner(L10n.f(.analyzeBannerTrashed, n), color: .systemGreen)
            refresh()
        } catch {
            showBanner(L10n.f(.analyzeErrorTrash, error.localizedDescription))
        }
    }
}

extension AnalyzePage: NSTableViewDataSource, NSTableViewDelegate {
    func numberOfRows(in tableView: NSTableView) -> Int { result?.entries.count ?? 1 }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let e = result?.entries[safe: row], let key = tableColumn?.identifier.rawValue else { return nil }
        let total = max(Int64(1), result?.totalSize ?? 1)
        let ratio = Double(e.size) / Double(total)
        // 满量程基准取首项比例
        let maxRatio = result?.entries.first.map { Double($0.size) / Double(total) } ?? 1
        switch key {
        case "name": return textCell(e.name, weight: .medium)
        case "size": return textCell(MoleFormat.bytes(e.size), mono: true, alignment: .right)
        case "ratio": return ratioCell(ratio: ratio, rank: row, maxRatio: maxRatio)
        case "type": return textCell(e.isDir ? L10n.t(.analyzeTypeDir) : L10n.t(.analyzeTypeFile),
                                     color: .secondaryLabelColor, size: 11)
        default: return nil
        }
    }
}

/// 占比单元格：数字 + 迷你占比条。
/// 条的颜色沿用企鹅色阶——量级越大越偏暖金，越小越偏冷灰青，
/// 与 treemap 的色块语义一致，扫一眼就能看出「谁最大」。
final class RatioCellView: NSTableCellView {
    private let label = Theme.label("", size: 12, mono: true, alignment: .right)
    private let bar = RatioBarView()

    init() {
        super.init(frame: .zero)
        let stack = NSStackView(views: [bar, label])
        stack.orientation = .vertical
        stack.spacing = 3
        stack.alignment = .trailing
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            bar.widthAnchor.constraint(equalToConstant: 62),
            bar.heightAnchor.constraint(equalToConstant: 4),
        ])
        textField = label
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    /// - Parameters:
    ///   - ratio: 该项占总空间的真实比例。
    ///   - rank: 在列表中的排序位次，决定色阶。
    ///   - maxRatio: 列表首项的比例，作为条长的满量程基准。
    ///     磁盘占用是长尾分布（首项常占 20-40%，末项不到 1%），
    ///     若按绝对比例画条，所有条都挤在左侧、几乎等长，量级差异反而看不见。
    func set(ratio: Double, rank: Int, maxRatio: Double) {
        label.stringValue = MoleFormat.percent(ratio * 100, digits: 1)
        let scale = maxRatio > 0 ? ratio / maxRatio : 0
        bar.fraction = CGFloat(max(0.02, min(1, scale)))
        bar.tint = Penguin.treemapFill(at: rank)
    }
}

/// 表格的占比列单元格工厂。
func ratioCell(ratio: Double, rank: Int, maxRatio: Double) -> NSTableCellView {
    let cell = RatioCellView()
    cell.set(ratio: ratio, rank: rank, maxRatio: maxRatio)
    return cell
}

/// 迷你占比条：圆角胶囊 + 与 treemap 一致的果冻质感。
/// 轨道用石板羽的极淡版本，填充用企鹅色阶，因此「短条 + 长条」的量级差异一眼可辨。
final class RatioBarView: NSView {
    var fraction: CGFloat = 0 { didSet { needsDisplay = true } }
    var tint: NSColor = Penguin.accent { didSet { needsDisplay = true } }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let h = bounds.height
        let track = NSBezierPath(roundedRect: bounds, xRadius: h / 2, yRadius: h / 2)
        Penguin.track.setFill()
        track.fill()

        // 满量程基准：最大占比（行首）铺满整条轨道，其余按比例收窄，
        // 这样首行与末行的长度差是「满格 vs 几格」，而不是都挤在左侧看不出差别。
        let w = max(h, min(bounds.width, fraction * bounds.width))
        guard w > 0.5 else { return }
        let fillRect = NSRect(x: bounds.minX, y: bounds.minY, width: w, height: h)
        let path = NSBezierPath(roundedRect: fillRect, xRadius: h / 2, yRadius: h / 2)
        let top = Penguin.mix(tint, Penguin.saltCloud, 0.42)
        let bottom = Penguin.mix(tint, Penguin.slatePlume, 0.20)
        NSGradient(starting: top, ending: bottom)?.draw(in: path, angle: 90)
    }
}
