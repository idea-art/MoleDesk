import AppKit
import MoleCore

/// 原生 treemap：只在数据变化时重绘，无动画、无定时器、无图层合成开销。
/// 采用「按面积对半递归切分 + 长短边交替」的简化 squarify，视觉稳定且计算量 O(n log n)。
final class TreemapView: NSView {
    var entries: [AnalyzeEntry] = [] {
        didSet { rects = TreemapView.layout(entries, in: bounds); needsDisplay = true }
    }
    var onSelect: ((AnalyzeEntry) -> Void)?
    var onDoubleClick: ((AnalyzeEntry) -> Void)?

    private var rects: [(NSRect, Int)] = []
    private var isDark: Bool {
        effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }

    override var isFlipped: Bool { true }

    private static let palette: [(CGFloat, CGFloat, CGFloat)] = [
        (0.57, 0.30, 0.72), // 蓝
        (0.50, 0.30, 0.63), // 青
        (0.38, 0.28, 0.58), // 绿
        (0.09, 0.32, 0.72), // 琥珀
        (0.76, 0.28, 0.66), // 紫
        (0.93, 0.28, 0.68), // 玫瑰
        (0.62, 0.22, 0.60), // 灰蓝
    ]

    static func layout(_ entries: [AnalyzeEntry], in rect: NSRect) -> [(NSRect, Int)] {
        guard rect.width > 2, rect.height > 2, !entries.isEmpty else { return [] }
        var out: [(NSRect, Int)] = []
        let indexed = entries.enumerated().map { (idx: $0.offset, value: max(Int64(1), $0.element.size)) }
        recurse(indexed, rect: rect.insetBy(dx: 1, dy: 1), horizontal: rect.width >= rect.height, depth: 0, into: &out)
        return out
    }

    private static func recurse(_ items: [(idx: Int, value: Int64)], rect: NSRect,
                                horizontal: Bool, depth: Int, into out: inout [(NSRect, Int)]) {
        guard !items.isEmpty, rect.width > 8, rect.height > 8 else {
            if let first = items.first, rect.width > 4, rect.height > 4 { out.append((rect, first.idx)) }
            return
        }
        if items.count == 1 || depth >= 8 {
            for it in items where rect.width > 4 && rect.height > 4 { out.append((rect, it.idx)) }
            return
        }
        let total = items.reduce(Int64(0)) { $0 + $1.value }
        var acc: Int64 = 0
        var split = 1
        for (i, it) in items.enumerated() where i < items.count - 1 {
            acc += it.value
            split = i + 1
            if acc * 2 >= total { break }
        }
        let left = Array(items[..<split])
        let right = Array(items[split...])
        let leftTotal = left.reduce(Int64(0)) { $0 + $1.value }
        let ratio = total > 0 ? CGFloat(leftTotal) / CGFloat(total) : 0.5
        let r = max(0.12, min(0.88, ratio))

        var a: NSRect = .zero, b: NSRect = .zero
        if horizontal {
            NSDivideRect(rect, &a, &b, rect.width * r, .minX)
        } else {
            NSDivideRect(rect, &a, &b, rect.height * r, .minY)
        }
        recurse(left, rect: a, horizontal: !horizontal, depth: depth + 1, into: &out)
        recurse(right, rect: b, horizontal: !horizontal, depth: depth + 1, into: &out)
    }

    override func layout() {
        super.layout()
        rects = TreemapView.layout(entries, in: bounds)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        NSColor.windowBackgroundColor.setFill()
        dirtyRect.fill()
        guard !rects.isEmpty else { return }

        for (i, pair) in rects.enumerated() {
            let (raw, idx) = pair
            let r = raw.insetBy(dx: 2, dy: 2)
            guard r.width > 6, r.height > 6 else { continue }
            let p = Self.palette[i % Self.palette.count]
            let saturation = isDark ? p.1 * 0.9 : p.1
            let brightness = isDark ? p.2 * 0.82 : p.2 + 0.10
            let color = NSColor(calibratedHue: p.0, saturation: saturation,
                                brightness: brightness, alpha: 1)
            let path = NSBezierPath(roundedRect: r, xRadius: 6, yRadius: 6)
            color.setFill()
            path.fill()

            guard idx < entries.count, r.width > 62, r.height > 34 else { continue }
            let e = entries[idx]
            let nameAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 11, weight: .semibold),
                .foregroundColor: NSColor.white,
            ]
            let sizeAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedSystemFont(ofSize: 10, weight: .regular),
                .foregroundColor: NSColor.white.withAlphaComponent(0.85),
            ]
            let nameRect = NSRect(x: r.minX + 9, y: r.minY + 8, width: r.width - 18, height: 16)
            (e.name as NSString).draw(in: nameRect, withAttributes: nameAttrs)
            if r.height > 52 {
                let sizeRect = NSRect(x: r.minX + 9, y: r.minY + 26, width: r.width - 18, height: 15)
                (MoleFormat.bytes(e.size) as NSString).draw(in: sizeRect, withAttributes: sizeAttrs)
            }
        }
    }

    private func hitTestEntry(_ point: NSPoint) -> AnalyzeEntry? {
        for (r, idx) in rects where r.contains(point) && idx < entries.count { return entries[idx] }
        return nil
    }

    override func mouseUp(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if let e = hitTestEntry(p) {
            if event.clickCount >= 2 { onDoubleClick?(e) } else { onSelect?(e) }
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}
