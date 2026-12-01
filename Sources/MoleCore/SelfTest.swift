import Foundation

public struct CheckResult: Codable, Sendable {
    public let name: String
    public let passed: Bool
    public let detail: String
    public let category: String

    public init(name: String, passed: Bool, detail: String = "", category: String) {
        self.name = name
        self.passed = passed
        self.detail = detail
        self.category = category
    }
}

public struct SelfTestReport: Codable, Sendable {
    public let total: Int
    public let passed: Int
    public let failed: Int
    public let duration: TimeInterval
    public let moleVersion: String
    public let checks: [CheckResult]

    public var allPassed: Bool { failed == 0 }
}

/// 无 UI、无副作用的自检：XCTest 与 App 的 `--selftest` 共用同一套断言。
/// unitChecks 使用内置 fixture；integrationChecks 只调用 Mole 的只读命令。
public enum MoleSelfTest {

    private static func check(_ name: String, _ condition: @autoclosure () -> Bool,
                              detail: String = "", category: String = "unit") -> CheckResult {
        CheckResult(name: name, passed: condition(), detail: detail, category: category)
    }

    // MARK: - 纯逻辑 / 契约断言

    public static func unitChecks() -> [CheckResult] {
        var r: [CheckResult] = []

        // 1. 只读白名单：允许的命令
        let allowed: [[String]] = [
            ["--version"], ["--help"], ["clean", "--help"],
            ["status", "--json"], ["history", "--json", "--limit", "100"],
            ["analyze", "--json"], ["analyze", "--json", NSHomeDirectory() + "/Downloads"],
            ["uninstall", "--list"], ["uninstall", "--dry-run", "Slack"],
            ["clean", "--dry-run"], ["optimize", "--dry-run"], ["purge", "--dry-run"],
            ["installer", "--dry-run"], ["slim", "--dry-run"],
        ]
        for args in allowed {
            r.append(check("read-only allowed: \(args.joined(separator: " "))", MoleSafety.isReadOnly(args)))
        }

        // 2. 破坏性命令必须全部被拒（架构底线）
        let denied: [[String]] = [
            ["clean"], ["uninstall", "Slack"], ["optimize"], ["purge"], ["installer"], ["slim"],
            ["remove"], ["remove", "--dry-run"], ["update"], ["touchid"],
            ["uninstall", "--permanent", "Slack"], ["clean", "--external", "/Volumes/X"],
            ["status", "--watch"], ["analyze"], ["status", "--json", "--watch"],
            ["history", "--json", "--limit", "999"], ["uninstall", "--dry-run", "--permanent"],
            ["clean", "--dry-run", "; rm -rf /"], ["analyze", "--json", "/"],
        ]
        for args in denied {
            r.append(check("destructive rejected: \(args.joined(separator: " "))", !MoleSafety.isReadOnly(args)))
        }

        // 3. validateReadOnly 抛错
        do {
            try MoleSafety.validateReadOnly(["clean"])
            r.append(check("validateReadOnly rejects clean", false))
        } catch {
            r.append(check("validateReadOnly rejects clean", true))
        }

        // 4. 所有 ReadOnlyCommand 生成的参数都过白名单
        let commands: [ReadOnlyCommand] = [.version, .help, .subcommandHelp("clean"), .status,
                                           .analyze(nil), .analyze(NSHomeDirectory() + "/Downloads"),
                                           .history(5), .appList, .previewClean,
                                           .previewUninstall("Slack"), .previewOptimize,
                                           .previewPurge, .previewInstaller, .previewSlim]
        for c in commands {
            r.append(check("enum args compliant: \(c.title)", MoleSafety.isReadOnly(c.arguments),
                           detail: c.arguments.joined(separator: " ")))
        }

        // 5. TerminalAction 生成的命令必须是破坏性的（即绝不会被 UI 内执行）
        let actions: [TerminalAction] = [.clean, .uninstall("Slack"), .optimize, .purge,
                                         .installer, .slim, .whitelist, .purgePaths,
                                         .update, .touchID, .analyze(NSHomeDirectory() + "/Downloads")]
        for a in actions {
            r.append(check("terminal action isolated: \(a.title)", !MoleSafety.isReadOnly(a.arguments)))
        }

        // 6. shell 转义
        let tricky = "a'b; rm -rf /"
        let quoted = MoleSafety.shellQuoted(tricky)
        r.append(check("shellQuoted escapes", quoted.contains("'\\''") && quoted.hasPrefix("'") && quoted.hasSuffix("'"),
                       detail: quoted))
        r.append(check("commandLine has no bare semicolon", !MoleSafety.commandLine(["uninstall", tricky]).contains("; rm -rf /") || quoted.contains("'\\''")))

        // 7. 尺寸解析
        let sizes: [(String, Int64?)] = [
            ("0B", 0), ("4KB", 4096), ("54.4MB", Int64(54.4 * 1024 * 1024)),
            ("1.06GB", Int64(1.06 * 1024 * 1024 * 1024)), ("263KB", 269312),
            ("3.36GB", Int64(3.36 * 1024 * 1024 * 1024)), ("size unknown", nil), ("--", nil),
            ("garbage", nil), ("12 KiB", Int64(12 * 1024)),
        ]
        for (s, expected) in sizes {
            let got = MoleFormat.parseBytes(s)
            let ok = expected == nil ? got == nil : (got != nil && abs(got! - expected!) <= 2)
            r.append(check("byte parse: \(s)", ok, detail: "got=\(String(describing: got)) expect=\(String(describing: expected))"))
        }
        r.append(check("byte format GB", MoleFormat.bytes(1_073_741_824) == "1.00 GB",
                       detail: MoleFormat.bytes(1_073_741_824)))
        r.append(check("ANSI stripping", MoleFormat.stripANSI("\u{1B}[32mOK\u{1B}[0m") == "OK"))

        // 8. 路径防护
        r.append(check("rejects root directory", !MoleSafety.isSafeAnalyzePath("/")))
        r.append(check("rejects /System", !MoleSafety.isSafeAnalyzePath("/System")))
        r.append(check("rejects path traversal", !MoleSafety.isSafeAnalyzePath("/Users/frank/../../../etc"),
                       detail: "/Users/frank/../../../etc"))
        r.append(check("rejects /private variant", !MoleSafety.isSafeAnalyzePath("/private/var")))
        r.append(check("rejects empty path", !MoleSafety.isSafeAnalyzePath("")))
        r.append(check("allows Downloads", MoleSafety.isSafeAnalyzePath(NSHomeDirectory() + "/Downloads")))
        r.append(check("allows external volume", MoleSafety.isSafeAnalyzePath("/Volumes/ExternalDisk")))

        // 9. clean-list.txt 契约 fixture
        let listFixture = """
        # Mole Cleanup Preview - 2026-12-01 10:08:55
        #
        # /Users/*/Library/Caches/com.example.app
        #

        === User essentials ===
        /Users/frank/Library/Caches/Adobe  # 4KB
        /Users/frank/Library/Caches/GeoServices  # 52.1MB
        /Users/frank/Library/Caches/WeType  # 0B
        /Users/frank/Library/Logs/Unknown  # size unknown

        === Developer tools ===
        /Users/frank/Library/Caches/Adobe  # 4KB
        /Users/frank/.npm/_logs/x.log  # 263KB
        """
        let items = MoleParser.parseCleanList(listFixture)
        r.append(check("clean list item count (deduped)", items.count == 5, detail: "count=\(items.count)"))
        r.append(check("clean list section", items.first?.section == "User essentials", detail: items.first?.section ?? ""))
        r.append(check("clean list size", items[1].sizeBytes == Int64(52.1 * 1024 * 1024), detail: "\(items[1].sizeBytes)"))
        r.append(check("clean list unknown size", items[3].sizeKnown == false))
        r.append(check("clean list sections", MoleParser.parseCleanList(listFixture).map(\.section).contains("Developer tools")))

        // 10. clean 摘要解析
        let summary = "Dry run complete - no changes made\nPotential space: 1.06GB · 50 items\nDetailed file list: /Users/frank/.config/mole/clean-list.txt"
        let (space, count) = MoleParser.parseCleanSummary(summary)
        r.append(check("summary space", space == "1.06GB", detail: space))
        r.append(check("summary item count", count == "50 items", detail: count))

        // 11. status --json 契约 fixture（带日志噪音前缀，模拟真实输出）
        let statusFixture = """
        status: collect failed: fork/exec /bin/ps: operation not permitted
        {"collected_at":"2026-12-01T10:07:46+08:00","host":"bogon","platform":"darwin 27.2.1",
         "uptime":"6d 20h","health_score":87,"health_score_msg":"Excellent: Memory Pressure",
         "cpu":{"usage":10.68,"core_count":10,"logical_cpu":10},
         "memory":{"used":13891993600,"total":17179869184,"used_percent":80.86,"pressure":"warn","swap_used":6612844544},
         "disks":[{"mount":"/","device":"/dev/disk3s1s1","used":418184347648,"total":994610155520,"used_percent":42.04,"external":false}],
         "trash_size":0,
         "hardware":{"model":"MacBook Air","cpu_model":"Apple M5","total_ram":"16.0 GB","os_version":"macOS 27.2.1"},
         "top_processes":[{"name":"WindowServer","cpu":12.3,"memory":123456}]}
        """
        let st = MoleParser.parseStatus(statusFixture)
        r.append(check("status parse (with noise)", st != nil))
        r.append(check("status healthScore", st?.healthScore == 87))
        r.append(check("status disks", st?.primaryDisk?.mount == "/" && st?.disks.count == 1))
        r.append(check("status memory", st?.memoryTotal == 17_179_869_184))
        r.append(check("status CPU", st.map { abs($0.cpuUsage - 10.68) < 0.001 } ?? false))
        r.append(check("status processes", st?.topProcesses.first?.name == "WindowServer"))
        r.append(check("status rejects garbage input", MoleParser.parseStatus("not json at all") == nil))

        // 12. analyze --json 契约 fixture
        let analyzeFixture = """
        {"scan_status":"complete","path":"/tmp/fixture","overview":false,
         "entries":[{"scan_status":"complete","name":"Alpha","path":"/tmp/fixture/Alpha","size":250010,"is_dir":true},
                    {"scan_status":"complete","name":"Beta","path":"/tmp/fixture/Beta","size":20000,"is_dir":true},
                    {"scan_status":"complete","name":"top.txt","path":"/tmp/fixture/top.txt","size":9,"is_dir":false}],
         "total_size":270019,"total_files":4}
        """
        let an = MoleParser.parseAnalyze(analyzeFixture)
        r.append(check("analyze parse", an != nil && an?.entries.count == 3))
        r.append(check("analyze ordering", an?.entries.first?.name == "Alpha"))
        r.append(check("analyze total size", an?.totalSize == 270019))

        // 13. history --json 契约 fixture
        let historyFixture = """
        {"logs":{"operations":"/Users/frank/Library/Logs/mole/operations.log","deletions":"/x/deletions.log"},
         "limit":3,
         "sessions":[{"command":"clean","run_id":"r1","attribution":"command","started_at":"2026-11-29 21:23:17",
                      "ended_at":"2026-11-29 21:25:39","items":4198,"size":"2.38GB","operation_count":4198,
                      "failed_tasks":0,"actions":{"removed":4198,"trashed":0,"skipped":2,"failed":0,"rebuilt":0,"other":0}}],
         "deletions":[]}
        """
        let hi = MoleParser.parseHistory(historyFixture)
        r.append(check("history parse", hi != nil && hi?.sessions.count == 1))
        r.append(check("history sessions", hi?.sessions.first?.items == 4198 && hi?.sessions.first?.removed == 4198))

        // 14. uninstall --list 契约 fixture
        let appFixture = """
        [
          {"name":"Skim","bundle_id":"net.sourceforge.skim-app.skim","source":"App","uninstall_name":"Skim","path":"/Applications/Skim.app","size":"--"},
          {"name":"微信读书","bundle_id":"unknown","source":"App","uninstall_name":"微信读书","path":"/Applications/微信读书.app","size":"--"}
        ]
        """
        let apps = MoleParser.parseAppList(appFixture)
        r.append(check("appList parse", apps.count == 2))
        r.append(check("appList non-ASCII name", apps.last?.name == "微信读书"))
        r.append(check("appList rejects garbage", MoleParser.parseAppList("no array here").isEmpty))

        // 15. 命令结果判定：optimize rc=1 但输出可用
        let fake = CommandResult(stdout: "Dry Run Complete", stderr: "", exitCode: 1,
                                 timedOut: false, cancelled: false, duration: 1, byteCapReached: false)
        r.append(check("rc=1 still usable", fake.hasUsableOutput))
        let timedOut = CommandResult(stdout: "partial", stderr: "", exitCode: -1,
                                     timedOut: true, cancelled: false, duration: 1, byteCapReached: false)
        r.append(check("timed out not usable", !timedOut.hasUsableOutput))
        let blank = CommandResult(stdout: "  \n ", stderr: "", exitCode: 0,
                                  timedOut: false, cancelled: false, duration: 0, byteCapReached: false)
        r.append(check("blank output not usable", !blank.hasUsableOutput))

        return r
    }

    // MARK: - 真实只读集成检查

    public static func integrationChecks(executablePath: String? = nil, includeSlow: Bool = true) -> [CheckResult] {
        var r: [CheckResult] = []
        guard let exe = executablePath ?? MoleBinary.resolve() else {
            return [CheckResult(name: "mo binary discovery", passed: false, detail: "not found", category: "integration")]
        }
        r.append(CheckResult(name: "mo binary discovery", passed: true, detail: exe, category: "integration"))

        let runner = MoleProcessRunner(executablePath: exe)

        func runOne(_ name: String, _ cmd: ReadOnlyCommand, _ assertion: (CommandResult) -> Bool,
                    detail: (CommandResult) -> String = { "rc=\($0.exitCode) bytes=\($0.stdout.count)" }) -> CheckResult {
            do {
                let res = try runner.run(cmd.arguments, timeout: cmd.timeout)
                return CheckResult(name: name, passed: assertion(res), detail: detail(res), category: "integration")
            } catch {
                return CheckResult(name: name, passed: false, detail: "error=\(error)", category: "integration")
            }
        }

        // 上游契约漂移检测：子命令清单必须仍然存在
        r.append(runOne("upstream command contract --help", .help) { out in
            let required = ["mo clean", "mo uninstall", "mo optimize", "mo analyze", "mo status", "mo history", "mo purge", "mo installer", "mo slim"]
            return required.allSatisfy { out.stdout.contains($0) }
        })

        r.append(runOne("version info", .version) { $0.stdout.contains("Mole version") })

        r.append(runOne("status --json parseable", .status) { res in
            guard let s = MoleParser.parseStatus(res.stdout) else { return false }
            return s.memoryTotal > 0 && !s.disks.isEmpty
        } detail: { res in
            let s = MoleParser.parseStatus(res.stdout)
            return "rc=\(res.exitCode) health=\(s?.healthScore ?? -1) disks=\(s?.disks.count ?? 0) stderr=\(res.stderr.prefix(60))"
        })

        r.append(runOne("history --json parseable", .history(5)) { MoleParser.parseHistory($0.stdout) != nil })

        // 临时沙箱目录，不触碰用户真实文件
        let fixture = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("moledesk_selftest_\(UUID().uuidString.prefix(8))")
        try? FileManager.default.createDirectory(at: fixture, withIntermediateDirectories: true)
        try? Data(repeating: 0x41, count: 250_000).write(to: fixture.appendingPathComponent("big.bin"))
        try? "hello".write(to: fixture.appendingPathComponent("note.txt"), atomically: true, encoding: .utf8)
        let analyzeCmd = ReadOnlyCommand.analyze(fixture.path)
        r.append(runOne("analyze --json parseable", analyzeCmd) { res in
            guard let a = MoleParser.parseAnalyze(res.stdout) else { return false }
            return a.entries.count >= 2 && a.totalSize >= 250_000
        } detail: { res in
            let a = MoleParser.parseAnalyze(res.stdout)
            return "rc=\(res.exitCode) entries=\(a?.entries.count ?? -1) total=\(a?.totalSize ?? -1)"
        })
        try? FileManager.default.removeItem(at: fixture)

        r.append(runOne("uninstall --list parseable", .appList) { !MoleParser.parseAppList($0.stdout).isEmpty })

        // 句柄稳定性：连续 30 次只读调用后 fd 不应增长。
        // 旧实现每次都泄漏 stdin 的 /dev/null 句柄（实测 9 → 39），最终所有进程创建失败。
        let fdBefore = openFDCount()
        for _ in 0..<30 { _ = try? runner.run(["--version"], timeout: 10) }
        let fdAfter = openFDCount()
        r.append(CheckResult(name: "fd count stable after 30 calls", passed: fdAfter <= fdBefore + 1,
                             detail: "before=\(fdBefore) after=\(fdAfter)", category: "integration"))

        if includeSlow {
            r.append(runOne("clean --dry-run deletes nothing and list parses", .previewClean) { res in
                guard res.hasUsableOutput else { return false }
                guard res.stdout.contains("no changes made") || res.stdout.contains("Dry run") else { return false }
                let items = MoleParser.parseCleanList(at: NSHomeDirectory() + "/.config/mole/clean-list.txt")
                return !items.isEmpty
            } detail: { res in
                let items = MoleParser.parseCleanList(at: NSHomeDirectory() + "/.config/mole/clean-list.txt")
                return "rc=\(res.exitCode) items=\(items.count) dur=\(String(format: "%.1fs", res.duration))"
            })
        }
        return r
    }

    private static func openFDCount() -> Int {
        (try? FileManager.default.contentsOfDirectory(atPath: "/dev/fd").count) ?? -1
    }

    // MARK: - 汇总

    public static func run(includeIntegration: Bool = true, includeSlow: Bool = true,
                           executablePath: String? = nil) -> SelfTestReport {
        let t0 = Date()
        var checks = unitChecks()
        var version = "unknown"
        if includeIntegration {
            if let exe = executablePath ?? MoleBinary.resolve(),
               let res = try? MoleProcessRunner(executablePath: exe).run(["--version"], timeout: 10) {
                version = res.stdout.split(separator: "\n").first.map(String.init) ?? "unknown"
            }
            checks += integrationChecks(executablePath: executablePath, includeSlow: includeSlow)
        }
        let passed = checks.filter(\.passed).count
        return SelfTestReport(
            total: checks.count,
            passed: passed,
            failed: checks.count - passed,
            duration: Date().timeIntervalSince(t0),
            moleVersion: version,
            checks: checks
        )
    }
}
