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

    /// 果冻质感：底色 → 顶部高光 → 底部暗面的三段渐变 + 顶部镜面反光 + 亮色描边。
    /// 全部用矢量绘制，不引入任何位图资源。
    private func drawJelly(in rect: NSRect, fill: NSColor) {
        let path = NSBezierPath(roundedRect: rect, xRadius: 10, yRadius: 10)

        // 1) 主体渐变：上亮下暗，模拟半透明凝胶的厚度。
        //    顶色不能太亮——否则叠加顶部高光后整块会「发白」失去体积感。
        let top = Penguin.mix(fill, Penguin.saltCloud, isDark ? 0.16 : 0.24)
        let bottom = Penguin.mix(fill, Penguin.slatePlume, isDark ? 0.36 : 0.28)
        let body = NSGradient(starting: top, ending: bottom)
        body?.draw(in: path, angle: 90)

        NSGraphicsContext.saveGraphicsState()
        path.addClip()

        // 2) 顶部镜面反光：贴合上缘的月牙形高光，模拟参考图里凝胶顶部那道弧形反光。
        //    关键：不能画成矩形色块——那会在主体上留下硬边，看着像贴了块白板。
        //    做法是用「大半径椭圆的上半部」裁出一条弧形高光，渐变必须正好在
        //    椭圆收口处归零，否则椭圆边界会切出一道生硬的横线。
        let capH = min(rect.height * 0.30, 24)
        let capInset = max(5, rect.width * 0.07)
        let capW = max(6, rect.width - capInset * 2)
        // 椭圆高度大于可见高度，露出的上半部正好是一道弧线。
        let ovalRect = NSRect(x: rect.minX + capInset, y: rect.minY - capH * 0.85,
                              width: capW, height: capH * 1.85)
        // 渐变区只覆盖「可见的高光带」，让 alpha 在椭圆收口前就降到 0。
        let gradRect = NSRect(x: ovalRect.minX, y: rect.minY, width: ovalRect.width, height: capH)
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(ovalIn: ovalRect).addClip()
        NSGradient(starting: NSColor.white.withAlphaComponent(isDark ? 0.20 : 0.44),
                   ending: NSColor.white.withAlphaComponent(0))?.draw(in: gradRect, angle: 90)
        NSGraphicsContext.restoreGraphicsState()

        // 2b) 镜面亮弧：紧贴上缘的一道细亮线，参考图里每个胶囊都有这一笔。
        let streakH: CGFloat = 3
        let streakRect = NSRect(x: rect.minX + capInset + 3, y: rect.minY + 4,
                                width: max(4, capW - 6), height: streakH)
        let streak = NSBezierPath(roundedRect: streakRect, xRadius: streakH / 2, yRadius: streakH / 2)
        NSGradient(starting: NSColor.white.withAlphaComponent(isDark ? 0.16 : 0.34),
                   ending: NSColor.white.withAlphaComponent(0))?.draw(in: streak, angle: 0)

        // 3) 底部内阴影：贴底的一道暗色，模拟凝胶的厚度衰减。
        //    用覆盖整个色块高度的渐变，避免阴影区与主体之间出现断层。
        //    flipped 视图中 angle:90 的起始色在上方，因此起始透明、结束为暗色，
        //    阴影才会落在底部。
        let shadowRect = NSRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height)
        NSGradient(starting: NSColor.black.withAlphaComponent(0),
                   ending: NSColor.black.withAlphaComponent(isDark ? 0.26 : 0.20))?
            .draw(in: shadowRect, angle: 90)

        NSGraphicsContext.restoreGraphicsState()

        // 4) 边缘：内侧暗描边 + 外侧亮描边，制造凝胶的通透边缘
        let inner = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 9.5, yRadius: 9.5)
        Penguin.mix(fill, Penguin.slatePlume, 0.35).withAlphaComponent(0.45).setStroke()
        inner.lineWidth = 1
        inner.stroke()

        let rim = NSBezierPath(roundedRect: rect.insetBy(dx: 1.5, dy: 1.5), xRadius: 8.5, yRadius: 8.5)
        NSColor.white.withAlphaComponent(isDark ? 0.18 : 0.34).setStroke()
        rim.lineWidth = 1
        rim.stroke()
    }

    /// 按背景色深浅自动挑选文字颜色：暖白/暖金块用深字，石板块用浅字。
    private func jellyLabelColor(for fill: NSColor) -> NSColor {
        Penguin.relativeLuminance(fill) > 0.45
            ? Penguin.slatePlume
            : NSColor.white.withAlphaComponent(0.95)
    }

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
        // 底板用冰川雾的低饱和版本，让整块 treemap 带上参考图的冷调氛围
        let base = isDark
            ? Penguin.mix(Penguin.slatePlumeDark, Penguin.slatePlume, 0.35)
            : Penguin.mix(Penguin.glacierMist, Penguin.saltCloud, 0.72)
        base.setFill()
        dirtyRect.fill()
        guard !rects.isEmpty else { return }

        for (i, pair) in rects.enumerated() {
            let (raw, idx) = pair
            let r = raw.insetBy(dx: 2, dy: 2)
            guard r.width > 6, r.height > 6 else { continue }
            let p = Penguin.treemapFill(at: i, dark: isDark)
            drawJelly(in: r, fill: p)

            guard idx < entries.count, r.width > 62, r.height > 34 else { continue }
            let e = entries[idx]
            let fg = jellyLabelColor(for: p)
            let nameAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 11, weight: .semibold),
                .foregroundColor: fg,
                .paragraphStyle: Self.tightParagraph,
            ]
            let sizeAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedSystemFont(ofSize: 10, weight: .regular),
                .foregroundColor: fg.withAlphaComponent(0.78),
                .paragraphStyle: Self.tightParagraph,
            ]
            let nameRect = NSRect(x: r.minX + 9, y: r.minY + 8, width: r.width - 18, height: 16)
            (e.name as NSString).draw(in: nameRect, withAttributes: nameAttrs)
            if r.height > 52 {
                let sizeRect = NSRect(x: r.minX + 9, y: r.minY + 26, width: r.width - 18, height: 15)
                (MoleFormat.bytes(e.size) as NSString).draw(in: sizeRect, withAttributes: sizeAttrs)
            }
        }
    }

    /// 文字行距压紧，避免两行标签在小色块里显得松散。
    private static let tightParagraph: NSParagraphStyle = {
        let p = NSMutableParagraphStyle()
        p.lineSpacing = 0
        p.paragraphSpacing = 0
        return p
    }()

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
