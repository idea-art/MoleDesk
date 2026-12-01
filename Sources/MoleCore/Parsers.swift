import Foundation

public enum MoleParser {

    // MARK: - 通用 JSON 提取
    // Mole 由 Bash + Go 拼装输出，偶尔带日志前缀/ANSI；先剥 ANSI，再截取最大括号区间。

    private static func decodeJSON(_ slice: String) -> Any? {
        guard let data = slice.data(using: .utf8) else { return nil }
        return try? JSONSerialization.jsonObject(with: data)
    }

    /// 先整体解码；失败再尝试「括号片段」组合。
    /// 旧实现固定取 first bracket → last bracket，只要输出尾部带一行 `[INFO]` 之类
    /// 的日志就会把片段截坏，整份数据被判为不可解析。
    private static func extractJSON(_ text: String, opener: Character, closer: Character) -> Any? {
        let clean = MoleFormat.stripANSI(text)
        if let obj = decodeJSON(clean.trimmingCharacters(in: .whitespacesAndNewlines)) { return obj }
        let chars = Array(clean)
        guard chars.count < 2_000_000 else { return nil }   // 避免在超大输出上做组合解码
        var starts: [Int] = [], ends: [Int] = []
        for (i, c) in chars.enumerated() {
            if c == opener, starts.count < 8 { starts.append(i) }
            if c == closer { ends.append(i); if ends.count > 8 { ends.removeFirst() } }
        }
        // 从最早的 opener 起、按「最大跨度优先」尝试：
        // 反过来取最后一个 opener 会命中嵌套的小对象（实测把 top_processes 里的单个进程
        // 当成了整个 status 结果，后续字段全部为 0）。
        for s in starts {
            for e in ends.reversed() where e > s {
                if let obj = decodeJSON(String(chars[s...e])) { return obj }
            }
        }
        return nil
    }

    public static func extractJSONObject(_ text: String) -> JSONDict? {
        extractJSON(text, opener: "{", closer: "}") as? JSONDict
    }

    public static func extractJSONArray(_ text: String) -> [JSONDict]? {
        extractJSON(text, opener: "[", closer: "]") as? [JSONDict]
    }

    // MARK: - status --json

    public static func parseStatus(_ text: String) -> StatusSnapshot? {
        guard let d = extractJSONObject(text), d["collected_at"] != nil || d["cpu"] != nil else { return nil }
        let hw = d.object("hardware") ?? [:]
        let cpu = d.object("cpu") ?? [:]
        let mem = d.object("memory") ?? [:]

        var disks: [DiskInfo] = []
        for item in d.objects("disks") ?? [] {
            disks.append(DiskInfo(
                mount: item.string("mount") ?? "?",
                device: item.string("device") ?? "",
                used: item.integer("used") ?? 0,
                total: item.integer("total") ?? 0,
                usedPercent: item.number("used_percent") ?? 0,
                external: item.boolean("external") ?? false
            ))
        }

        var procs: [TopProcess] = []
        for p in d.objects("top_processes") ?? [] {
            let name = p.string("name") ?? p.string("process") ?? p.string("command") ?? "—"
            let cpuV = p.number("cpu") ?? p.number("cpu_percent") ?? p.number("cpu_usage") ?? 0
            let memV = p.integer("memory") ?? p.integer("rss") ?? p.integer("mem") ?? 0
            procs.append(TopProcess(name: name, cpu: cpuV, memory: memV))
        }

        return StatusSnapshot(
            collectedAt: d.string("collected_at") ?? "",
            healthScore: Int(d.integer("health_score") ?? 0),
            healthMessage: d.string("health_score_msg") ?? "",
            cpuUsage: cpu.number("usage") ?? 0,
            coreCount: Int(cpu.integer("core_count") ?? cpu.integer("logical_cpu") ?? 0),
            memoryUsed: mem.integer("used") ?? 0,
            memoryTotal: mem.integer("total") ?? 0,
            memoryPercent: mem.number("used_percent") ?? 0,
            memoryPressure: mem.string("pressure") ?? "",
            swapUsed: mem.integer("swap_used") ?? 0,
            disks: disks,
            trashSize: d.integer("trash_size") ?? 0,
            uptime: d.string("uptime") ?? "",
            host: d.string("host") ?? "",
            hardwareModel: hw.string("model") ?? "Mac",
            cpuModel: hw.string("cpu_model") ?? "",
            totalRAM: hw.string("total_ram") ?? "",
            osVersion: hw.string("os_version") ?? d.string("platform") ?? "",
            topProcesses: procs
        )
    }

    // MARK: - analyze --json

    public static func parseAnalyze(_ text: String) -> AnalyzeResult? {
        guard let d = extractJSONObject(text), d["path"] != nil else { return nil }
        var entries: [AnalyzeEntry] = []
        for e in d.objects("entries") ?? [] {
            entries.append(AnalyzeEntry(
                name: e.string("name") ?? "—",
                path: e.string("path") ?? "",
                size: e.integer("size") ?? 0,
                isDir: e.boolean("is_dir") ?? false,
                scanStatus: e.string("scan_status") ?? ""
            ))
        }
        entries.sort { $0.size > $1.size }
        return AnalyzeResult(
            path: d.string("path") ?? "",
            entries: entries,
            totalSize: d.integer("total_size") ?? entries.reduce(0) { $0 + $1.size },
            totalFiles: Int(d.integer("total_files") ?? 0),
            scanStatus: d.string("scan_status") ?? "",
            overview: d.boolean("overview") ?? false
        )
    }

    // MARK: - history --json

    public static func parseHistory(_ text: String) -> HistoryResult? {
        guard let d = extractJSONObject(text), d["sessions"] != nil || d["logs"] != nil else { return nil }
        var sessions: [HistorySession] = []
        for s in d.objects("sessions") ?? [] {
            let a = s.object("actions") ?? [:]
            sessions.append(HistorySession(
                command: s.string("command") ?? "—",
                runId: s.string("run_id") ?? "",
                startedAt: s.string("started_at") ?? "",
                endedAt: s.string("ended_at") ?? "",
                items: Int(s.integer("items") ?? 0),
                size: s.string("size") ?? "0 B",
                operationCount: Int(s.integer("operation_count") ?? 0),
                failedTasks: Int(s.integer("failed_tasks") ?? 0),
                removed: Int(a.integer("removed") ?? 0),
                trashed: Int(a.integer("trashed") ?? 0)
            ))
        }
        var deletions: [HistoryDeletion] = []
        for x in d.objects("deletions") ?? [] {
            deletions.append(HistoryDeletion(
                timestamp: x.string("timestamp") ?? "",
                mode: x.string("mode") ?? "",
                status: x.string("status") ?? "",
                sizeKB: x.integer("size_kb") ?? 0,
                path: x.string("path") ?? ""
            ))
        }
        let logs = d.object("logs") ?? [:]
        return HistoryResult(
            sessions: sessions,
            deletions: deletions,
            operationsLog: logs.string("operations") ?? "",
            deletionsLog: logs.string("deletions") ?? ""
        )
    }

    // MARK: - uninstall --list

    public static func parseAppList(_ text: String) -> [InstalledApp] {
        guard let arr = extractJSONArray(text) else { return [] }
        return arr.compactMap { a in
            guard let path = a.string("path"), !path.isEmpty else { return nil }
            return InstalledApp(
                name: a.string("name") ?? (path as NSString).lastPathComponent,
                bundleID: a.string("bundle_id") ?? "",
                source: a.string("source") ?? "",
                uninstallName: a.string("uninstall_name") ?? a.string("name") ?? "",
                path: path,
                size: a.string("size") ?? "--"
            )
        }
    }

    // MARK: - clean --dry-run 清单

    /// 解析 ~/.config/mole/clean-list.txt：
    /// `=== 分类 ===` 分组，`/path  # 54.4MB` 条目。按路径去重（同一路径可能跨分类重复出现）。
    public static func parseCleanList(_ content: String) -> [CleanItem] {
        var section = L10n.t(.cleanSectionOther)
        var items: [CleanItem] = []
        var seen = Set<String>()
        for rawLine in content.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(rawLine).trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            if line.hasPrefix("===") && line.hasSuffix("===") {
                let name = line.replacingOccurrences(of: "=", with: "").trimmingCharacters(in: .whitespaces)
                if !name.isEmpty { section = name }
                continue
            }
            guard line.hasPrefix("/") else { continue }
            var path = line
            var sizeText = ""
            // 只把「结尾且形如尺寸」的 `# 54.4MB` 当分隔符：
            // 旧实现从尾部找 "  # "，路径里含 `#` 时也不会误伤，但空格数不同就匹配不到。
            if let r = line.range(of: #"\s+#\s*[0-9.]+\s*[KMGTP]?i?B\s*$"#, options: .regularExpression) {
                path = String(line[..<r.lowerBound]).trimmingCharacters(in: .whitespaces)
                sizeText = String(line[r.lowerBound...])
                    .trimmingCharacters(in: CharacterSet(charactersIn: " #\t"))
            }
            guard !path.isEmpty, !seen.contains(path) else { continue }
            seen.insert(path)
            let bytes = MoleFormat.parseBytes(sizeText)
            items.append(CleanItem(section: section, path: path,
                                   sizeBytes: bytes ?? 0, sizeKnown: bytes != nil))
        }
        return items
    }

    public static func parseCleanList(at path: String) -> [CleanItem] {
        guard let s = try? String(contentsOfFile: path, encoding: .utf8) else { return [] }
        return parseCleanList(s)
    }

    /// 从 dry-run 文本里抽取 `Potential space: 1.06GB · 50 items`
    public static func parseCleanSummary(_ text: String) -> (String, String) {
        let clean = MoleFormat.stripANSI(text)
        var space = "—"
        var count = "—"
        if let r = clean.range(of: #"Potential space:\s*([^\s·\n]+)"#, options: .regularExpression) {
            let m = String(clean[r])
            space = m.replacingOccurrences(of: "Potential space:", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        // 先认 `· 50 items` 这种摘要行，避免正文里偶然出现的 "8 items" 抢先命中。
        if let r = clean.range(of: #"·\s*([0-9]+)\s*items"#, options: .regularExpression) {
            count = String(clean[r]).trimmingCharacters(in: CharacterSet(" ·\t".unicodeScalars))
        } else if let r = clean.range(of: #"([0-9]+)\s*items"#, options: .regularExpression) {
            count = String(clean[r]).trimmingCharacters(in: .whitespaces)
        }
        return (space, count)
    }

    /// 把 TUI 风格的 dry-run 文本（installer/purge/optimize）压成可展示的行。
    public static func previewLines(_ text: String) -> [String] {
        let clean = MoleFormat.stripANSI(text)
        return clean.split(separator: "\n").map(String.init)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("↑↓") && !$0.hasPrefix("=") }
    }
}
