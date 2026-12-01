import Foundation

public enum MoleFormat {
    /// 人类可读字节（中文环境：B / KB / MB / GB / TB，二进制 1024 进制，与 Mole 输出一致）
    public static func bytes(_ value: Int64) -> String {
        if value <= 0 { return "0 B" }
        let units = ["B", "KB", "MB", "GB", "TB", "PB"]
        var n = Double(value)
        var i = 0
        while n >= 1024 && i < units.count - 1 { n /= 1024; i += 1 }
        if i == 0 { return "\(value) B" }
        if n >= 100 { return String(format: "%.0f %@", n, units[i]) }
        if n >= 10 { return String(format: "%.1f %@", n, units[i]) }
        return String(format: "%.2f %@", n, units[i])
    }

    /// 解析 Mole 输出里的尺寸字符串：4KB / 54.4MB / 1.06GB / 0B / 3.36GB / 263KB
    /// 未知值（"--"、"size unknown"）返回 nil。
    public static func parseBytes(_ raw: String) -> Int64? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty || s == "--" || s.lowercased().contains("unknown") { return nil }
        let pattern = #"^([0-9]+(?:\.[0-9]+)?)\s*([KMGTP]?i?B)$"#
        guard let re = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
              let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
              let numRange = Range(m.range(at: 1), in: s),
              let unitRange = Range(m.range(at: 2), in: s),
              let value = Double(String(s[numRange])) else { return nil }
        let unit = String(s[unitRange]).uppercased().replacingOccurrences(of: "I", with: "")
        let mult: Double
        switch unit {
        case "B": mult = 1
        case "KB": mult = 1024
        case "MB": mult = 1024 * 1024
        case "GB": mult = 1024 * 1024 * 1024
        case "TB": mult = pow(1024, 4)
        case "PB": mult = pow(1024, 5)
        default: return nil
        }
        return Int64(value * mult)
    }

    public static func percent(_ v: Double, digits: Int = 0) -> String {
        String(format: "%.\(digits)f%%", min(max(v, 0), 100))
    }

    public static func stripANSI(_ text: String) -> String {
        guard let esc = text.firstIndex(of: "\u{1B}") else { return text }
        _ = esc
        // CSI 颜色/光标 + OSC 窗口标题诅咒序列（`ESC ] 0 ; title BEL`）。
        // 注意：不能用 raw string，否则 \u{1B} 只是字面文本而非 ESC 控制字符。
        var out = text.replacingOccurrences(of: "\u{1B}\\[[0-9;?]*[ -/]*[@-~]",
                                           with: "", options: .regularExpression)
        out = out.replacingOccurrences(of: "\u{1B}\\][^\u{07}\u{1B}]*(?:\u{07}|\u{1B}\\\\)",
                                       with: "", options: .regularExpression)
        return out
    }

    /// 把路径缩写成 ~/... 便于表格展示
    public static func shortPath(_ path: String) -> String {
        let home = NSHomeDirectory()
        if path == home { return "~" }
        if path.hasPrefix(home + "/") { return "~" + path.dropFirst(home.count) }
        return path
    }
}
