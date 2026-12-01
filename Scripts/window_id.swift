import CoreGraphics
import Foundation

// 列出指定 owner 的窗口 ID 与 bounds，供 screencapture -l 精确截取。
let target = CommandLine.arguments.dropFirst().first ?? "MoleDesk"
let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
guard let info = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
    print("[]"); exit(0)
}
var found: [[String: Any]] = []
for w in info {
    let owner = w[kCGWindowOwnerName as String] as? String ?? ""
    guard owner.contains(target) else { continue }
    let id = w[kCGWindowNumber as String] as? Int ?? 0
    let layer = w[kCGWindowLayer as String] as? Int ?? -1
    let bounds = w[kCGWindowBounds as String] as? [String: Any] ?? [:]
    found.append(["id": id, "layer": layer, "owner": owner, "bounds": bounds])
}
if let data = try? JSONSerialization.data(withJSONObject: found, options: [.prettyPrinted, .sortedKeys]),
   let s = String(data: data, encoding: .utf8) { print(s) } else { print("[]") }
