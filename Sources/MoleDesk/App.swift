import AppKit
import Foundation
import MoleCore

enum AppLaunchLog {
    static var outPath: String?
    private static let logPath = "/tmp/moledesk_launch.log"

    static func note(_ message: String) {
        let line = "\(Date()) \(message)\n"
        guard let data = line.data(using: .utf8) else { return }
        if let h = FileHandle(forWritingAtPath: logPath) {
            h.seekToEndOfFile(); h.write(data); try? h.close()
        } else {
            try? data.write(to: URL(fileURLWithPath: logPath))
        }
    }

    static func writeReport(_ json: String) {
        print(json)
        if let outPath, let data = (json + "\n").data(using: .utf8) {
            try? data.write(to: URL(fileURLWithPath: outPath))
        }
    }
}

enum AppMenu {
    static func build() -> NSMenu {
        let main = NSMenu()

        let appItem = NSMenuItem()
        main.addItem(appItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: L10n.t(.appMenuAbout), action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(withTitle: L10n.t(.appMenuHide), action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(withTitle: L10n.t(.appMenuQuit), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu

        let windowItem = NSMenuItem()
        main.addItem(windowItem)
        let windowMenu = NSMenu(title: L10n.t(.appMenuWindow))
        windowMenu.addItem(withTitle: L10n.t(.appMenuMinimize), action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: L10n.t(.appMenuClose), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowItem.submenu = windowMenu
        NSApp.windowsMenu = windowMenu

        return main
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var windowController: MainWindowController?

    /// headless 参数在 NSApplication.run() 之前处理并退出，完全不进入 GUI run loop。
    static func handleHeadless(args: [String]) {
        if args.contains("--version") {
            AppLaunchLog.writeReport("\(AppVersion.name) \(AppVersion.current) (Swift/AppKit) · \(AppVersion.tagline)")
            exit(0)
        }
        if args.contains("--selftest") {
            runSelfTest(slow: args.contains("--slow"), noIntegration: args.contains("--no-integration"))
            return
        }
        if args.contains("--uitest") {
            AppMode.headless = true
            runUITest()
            return
        }
        if args.contains("--sweep") {
            runSweep()
            return
        }
        if args.contains("--terminaltest") {
            let rep = TerminalAudit.report()
            if let data = try? JSONSerialization.data(withJSONObject: rep, options: [.prettyPrinted, .sortedKeys]),
               let json = String(data: data, encoding: .utf8) { AppLaunchLog.writeReport(json) }
            let failed = (rep["checks"] as? [[String: Any]])?.filter { !(($0["passed"] as? Bool) ?? false) } ?? []
            let summary = "MoleDesk terminal: \(rep["passed"] ?? 0)/\(rep["total"] ?? 0) passed\n"
                + failed.map { "  ✗ \($0["name"] ?? "") — \($0["detail"] ?? "")" }.joined(separator: "\n")
            FileHandle.standardError.write(Data((summary + "\n").utf8))
            exit((rep["allPassed"] as? Bool) == true ? 0 : 1)
        }
        if args.contains("--layouttest") {
            let rep = LayoutAudit.report()
            if let data = try? JSONSerialization.data(withJSONObject: rep, options: [.prettyPrinted, .sortedKeys]),
               let json = String(data: data, encoding: .utf8) { AppLaunchLog.writeReport(json) }
            let failed = (rep["checks"] as? [[String: Any]])?.filter { !(($0["passed"] as? Bool) ?? false) } ?? []
            let summary = "MoleDesk layout: \(rep["passed"] ?? 0)/\(rep["total"] ?? 0) passed\n"
                + failed.map { "  ✗ \($0["name"] ?? "") — \($0["detail"] ?? "")" }.joined(separator: "\n")
            FileHandle.standardError.write(Data((summary + "\n").utf8))
            exit((rep["allPassed"] as? Bool) == true ? 0 : 1)
        }
    }

    /// 页面往返内存巡检：反复进出 7 个页面，每步采样 RSS。
    /// 用于发现「切页后旧控制器/视图树没释放」这类泄漏——单页启动无法暴露。
    private static func runSweep() {
        let rounds = 3
        let pages = PageID.allCases
        var samples: [[String: Any]] = []
        var step = 0

        let controller = MainWindowController()
        controller.showWindow(nil)

        func finish() {
            let report: [String: Any] = ["rounds": rounds, "steps": samples.count, "samples": samples]
            if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]),
               let json = String(data: data, encoding: .utf8) { AppLaunchLog.writeReport(json) }
            exit(0)
        }

        func tick() {
            if step >= rounds * pages.count { finish(); return }
            let page = pages[step % pages.count]
            (controller.window?.contentViewController as? RootViewController)?.select(page)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                samples.append(["step": step, "page": page.rawValue, "rssKB": MemoryProbe.residentKB()])
                step += 1
                tick()
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { tick() }
    }

    func start(args: [String]) {
        // 必须在创建窗口之前置位：否则首页 refresh() 会先跑一次真实 mo 调用。
        if args.contains("--sweep") { AppMode.offline = true }
        AppLaunchLog.note("start gui args=\(args)")
        windowController = MainWindowController()
        windowController?.showWindow(nil)
        AppLaunchLog.note("window shown visible=\(windowController?.window?.isVisible ?? false) frame=\(windowController?.window.map { NSStringFromRect($0.frame) } ?? "nil")")

        // 自动化巡检：启动时直接切到指定页面。
        if let i = args.firstIndex(of: "--page"), i + 1 < args.count,
           let id = PageID(rawValue: args[i + 1]) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                (self?.windowController?.window?.contentViewController as? RootViewController)?.select(id)
                AppLaunchLog.note("switched to page \(id.rawValue)")
            }
        }
        // 自动化复现：走与「在终端卸载」按钮完全相同的路径（跳过确认弹窗）。
        if let i = args.firstIndex(of: "--uninstall-demo"), i + 1 < args.count {
            let name = args[i + 1]
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                guard let root = self?.windowController?.window?.contentViewController as? RootViewController else { return }
                AppLaunchLog.note("uninstall-demo \(name)")
                root.presentTerminal(action: .uninstall(name))
            }
        }
        // 自动化截图：打开内置终端面板，跑一段只读的演示输出（不会碰任何文件）。
        if args.contains("--terminal-demo") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in
                guard let root = self?.windowController?.window?.contentViewController as? RootViewController else { return }
                root.presentTerminalCommand(TerminalDemo.command, title: L10n.t(.actionClean))
            }
        }
        if args.contains("--smoke") {
            // 报告需要持续刷新：磁盘分析页的数据要等 Mole 扫描完才就绪，
            // 自动化巡检靠 analyzeReady 标志决定何时截图。
            // 每次写完按固定间隔再写，直到 --exit-after-smoke 让进程退出。
            self.scheduleSmokeRefresh(args: args)
        }
    }

    /// 周期性刷新 smoke 报告，直到进程退出。
    /// 首次延迟 1.5s（让首屏渲染完成），之后每 2s 刷新一次。
    private func scheduleSmokeRefresh(args: [String]) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self else { return }
            self.writeSmokeReport(args: args)
            if !args.contains("--exit-after-smoke") {
                self.scheduleSmokeRefresh(args: args)
            }
        }
    }

    private func writeSmokeReport(args: [String]) {
        let window = windowController?.window
        let root = window?.contentViewController as? RootViewController
        var report: [String: Any] = [
            "windowVisible": window?.isVisible ?? false,
            "windowFrame": window.map { NSStringFromRect($0.frame) } ?? "nil",
            "contentViewController": root != nil,
            "rootSubviews": root?.view.subviews.count ?? 0,
            "appActive": NSApp.isActive,
            "mode": "gui",
        ]
        // 磁盘分析页依赖 Mole 扫描结果才有内容。自动化截图需要知道数据是否就绪，
        // 否则会拍到空白 treemap。这里把就绪状态一并写进报告。
        if let analyze = root?.analyzePage {
            report["analyzeReady"] = analyze.hasScanResult
        }
        if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]),
           let json = String(data: data, encoding: .utf8) {
            AppLaunchLog.writeReport(json)
        }
        AppLaunchLog.note("smoke report written")
        if args.contains("--exit-after-smoke") { exit(0) }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationWillTerminate(_ notification: Notification) {
        AppLaunchLog.note("applicationWillTerminate")
        PageTask.cancelAll()
        // 内置终端的子进程组必须跟着退出，否则会留下 zsh / mo 孤儿。
        PTYSession.terminateAll()
    }

    // MARK: - Headless 自检

    private static func runSelfTest(slow: Bool, noIntegration: Bool) {
        let report = MoleSelfTest.run(includeIntegration: !noIntegration, includeSlow: slow)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(report), let json = String(data: data, encoding: .utf8) {
            AppLaunchLog.writeReport(json)
        }
        let failures = report.checks.filter { !$0.passed }
        FileHandle.standardError.write(Data(("MoleDesk selftest: \(report.passed)/\(report.total) passed, \(report.failed) failed · \(String(format: "%.2fs", report.duration)) · \(report.moleVersion)\n" + failures.map { "  ✗ \($0.name) — \($0.detail)" }.joined(separator: "\n") + "\n").utf8))
        exit(report.allPassed ? 0 : 1)
    }

    private static func runUITest() {
        var results: [[String: Any]] = []
        func add(_ name: String, _ ok: Bool, _ detail: String) {
            results.append(["name": name, "passed": ok, "detail": detail])
        }

        for page in PageID.allCases {
            let vc = page.makeController()
            let v = vc.view
            let okFrame = v.frame.width.isFinite && v.frame.height.isFinite && !v.frame.isEmpty
            add("page loads \(page.rawValue)", okFrame && !v.subviews.isEmpty,
                "frame=\(NSStringFromRect(v.frame)) subviews=\(v.subviews.count) title=\(page.title)")
        }

        let window = MainWindowController()
        window.loadWindow()
        add("main window assembly", window.window != nil && window.contentViewController != nil,
            "frame=\(window.window.map { NSStringFromRect($0.frame) } ?? "nil")")
        add("sidebar item count", PageID.allCases.count == 7, "count=\(PageID.allCases.count)")

        if let rawChecks = RawOutputAudit.report()["checks"] as? [[String: Any]] {
            results.append(contentsOf: rawChecks)
        }

        let passed = results.filter { ($0["passed"] as? Bool) == true }.count
        let report: [String: Any] = [
            "total": results.count,
            "passed": passed,
            "failed": results.count - passed,
            "allPassed": passed == results.count,
            "checks": results,
        ]
        if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]),
           let json = String(data: data, encoding: .utf8) { AppLaunchLog.writeReport(json) }
        exit(passed == results.count ? 0 : 1)
    }
}
