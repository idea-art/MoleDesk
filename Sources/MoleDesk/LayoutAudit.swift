import AppKit
import Foundation

/// Headless 布局几何审计：把每个页面装配到固定的内容区尺寸，强制一次布局，
/// 再把所有一级子视图的 frame 换算到页面坐标系，验证「左对齐 + 满宽」。
/// 这是回归门禁：任何页面新增卡片/表格若破坏对齐，会立刻以数值形式报出来。
enum LayoutAudit {
    /// 主窗口固定 1120×740；侧边栏 212 + 分隔线 1。
    static let contentSize = NSSize(width: 907, height: 740)
    static let sideMargin: CGFloat = 28

    static func report() -> [String: Any] {
        AppMode.headless = true
        var checks: [[String: Any]] = []
        var pages: [[String: Any]] = []

        func add(_ name: String, _ ok: Bool, _ detail: String) {
            checks.append(["name": name, "passed": ok, "detail": detail])
        }
        func r1(_ x: CGFloat) -> Double { (x * 10).rounded() / 10 }

        for page in PageID.allCases {
            let vc = page.makeController()
            let v = vc.view
            v.frame = NSRect(origin: .zero, size: contentSize)
            v.needsLayout = true
            v.layoutSubtreeIfNeeded()

            let body = vc.bodyView
            let bodyFrame = body.convert(body.bounds, to: v)
            var rows: [[String: Any]] = []
            var misaligned: [String] = []

            // 页面根 stack：绝大多数页面直接挂在 bodyView 下；
            // 内容超高的页面（如设置页）会包一层 NSScrollView，此时取它的 documentView。
            var root: NSStackView?
            if let s = body.subviews.first(where: { $0 is NSStackView }) as? NSStackView {
                root = s
            } else if let scroll = body.subviews.first(where: { $0 is NSScrollView }) as? NSScrollView,
                      let doc = scroll.documentView as? NSStackView {
                root = doc
            }

            guard let root else {
                add("page content full-width left-aligned · \(page.rawValue)", false, "no root stack in bodyView")
                pages.append(["page": page.rawValue, "rows": rows])
                continue
            }
            for (i, sub) in root.arrangedSubviews.enumerated() {
                let frame = sub.convert(sub.bounds, to: v)
                // NSTextField 的 alignmentRectInsets 左右各 2pt：Auto Layout 锚定的是
                // alignment rect，frame 会外扩 4pt。比较时用 alignment rect，避免假阳性。
                let ai = sub.alignmentRectInsets
                let r = NSRect(x: frame.minX + ai.left, y: frame.minY,
                               width: frame.width - ai.left - ai.right, height: frame.height)
                // 基准宽度：滚动页面的内容宽度是 scrollView 的 contentView 宽度，
                // 不是 bodyView 宽度——两者差一条滚动条槽位，用错基准会误报。
                let baselineWidth = (root.superview as? NSClipView)?.bounds.width ?? bodyFrame.width
                let dx = r.minX - bodyFrame.minX
                let dw = r.width - baselineWidth
                let cls = String(describing: type(of: sub))
                // 弹性占位 NSView 宽度为 0 时不影响视觉，但仍记录。
                let spacer = cls == "NSView" && r.width <= 2
                let ok = abs(dx) <= 1.5 && (spacer || abs(dw) <= 1.5)
                if !ok { misaligned.append("#\(i) \(cls) dx=\(r1(dx)) dw=\(r1(dw))") }
                rows.append([
                    "index": i, "class": cls,
                    "x": r1(r.minX), "width": r1(r.width),
                    "dx": r1(dx), "dw": r1(dw), "aligned": ok,
                ])
            }
            add("page content full-width left-aligned · \(page.rawValue)", misaligned.isEmpty,
                "body x=\(r1(bodyFrame.minX)) w=\(r1(bodyFrame.width)) rows=\(rows.count) · "
                    + (misaligned.isEmpty ? "all aligned" : misaligned.joined(separator: "; ")))

            // 垂直溢出：内容所需高度超过可用高度时，Auto Layout 会把顶部的
            // edgeInsets 吃掉，标题被顶到压住窗口红绿灯（实测：设置页加语言卡后
            // 标题被推到 y=0，与红绿灯同一行）。
            // 用「页面外层 stack 的 fitting 高度」对比「窗口内容高度」——bodyView
            // 的 bounds 高度此时已被压缩，读它反而看不出问题。
            // 页面若用 NSScrollView 承载内容，超出部分内部滚动，视为合规。
            let isScrollable = body.subviews.contains { $0 is NSScrollView }
            var outerRequired = 0.0
            var outerAvailable = contentSize.height
            if let outer = v.subviews.first(where: { $0 is NSStackView }) as? NSStackView {
                outerRequired = outer.fittingSize.height
            } else {
                outerRequired = root.fittingSize.height + 200
            }
            let overflow = outerRequired - outerAvailable
            add("page content fits vertically · \(page.rawValue)",
                overflow <= 1.0 || isScrollable,
                "required=\(r1(outerRequired)) available=\(r1(outerAvailable)) overflow=\(r1(overflow))"
                    + (isScrollable ? " (scrollable)" : ""))

            // 页头：标题左边缘 = 28，操作按钮右边缘 = 内容区右边缘 - 28。
            var headerDetail = "header not found"
            var headerOK = false
            if let outer = v.subviews.first(where: { $0 is NSStackView }) as? NSStackView,
               let header = outer.arrangedSubviews.first {
                let left = header.subviews.compactMap { $0 as? NSStackView }.first
                let titleFrame = left?.arrangedSubviews.first?.convert(
                    left?.arrangedSubviews.first?.bounds ?? .zero, to: v) ?? .zero
                let actions = header.subviews.compactMap { $0 as? NSStackView }.last
                let actionFrame = actions?.convert(actions?.bounds ?? .zero, to: v) ?? .zero
                // NSTextField 的 alignmentRectInsets 左右各 2pt，frame 会比约束锚点左移 2pt。
                let titleOK = abs(titleFrame.minX - sideMargin) <= 3.0
                let actionOK = abs(actionFrame.maxX - (contentSize.width - sideMargin)) <= 1.5
                headerOK = titleOK && actionOK
                headerDetail = "title x=\(r1(titleFrame.minX)) (expected \(sideMargin)), actions right=\(r1(actionFrame.maxX)) (expected \(r1(contentSize.width - sideMargin)))"
            }
            add("page header left/right anchored · \(page.rawValue)", headerOK, headerDetail)

            // 页头标题区与操作按钮区不得横向相撞：
            // 英文版文案比中文长得多（"Run Contract Check" vs "运行契约自检"），
            // 一旦总宽超过内容区，标题会被压到按钮底下或按钮溢出右边界。
            var collideDetail = "header not found"
            var collideOK = false
            if let outer = v.subviews.first(where: { $0 is NSStackView }) as? NSStackView,
               let header = outer.arrangedSubviews.first {
                let left = header.subviews.compactMap { $0 as? NSStackView }.first
                let actions = header.subviews.compactMap { $0 as? NSStackView }.last
                let leftFrame = left?.convert(left?.bounds ?? .zero, to: v) ?? .zero
                let rightFrame = actions?.convert(actions?.bounds ?? .zero, to: v) ?? .zero
                let gap = rightFrame.minX - leftFrame.maxX
                collideOK = gap >= 8
                collideDetail = "title right=\(r1(leftFrame.maxX)) actions left=\(r1(rightFrame.minX)) gap=\(r1(gap)) (need >= 8)"
            }
            add("page header title/actions no collision · \(page.rawValue)", collideOK, collideDetail)

            pages.append([
                "page": page.rawValue,
                "body": ["x": r1(bodyFrame.minX), "width": r1(bodyFrame.width),
                         "height": r1(bodyFrame.height)],
                "rows": rows,
            ])
        }

        // 窗口：固定尺寸、不可拉伸、无全屏主按钮。
        let wc = MainWindowController()
        wc.loadWindow()
        if let w = wc.window {
            let expected = NSSize(width: 1120, height: 740)
            let fixed = !w.styleMask.contains(.resizable)
                && abs(w.minSize.width - w.maxSize.width) < 0.5
                && abs(w.maxSize.width - expected.width) < 0.5
                && abs(w.maxSize.height - expected.height) < 0.5
                && abs(w.frame.size.width - expected.width) < 0.5
                && abs(w.frame.size.height - expected.height) < 0.5
            add("main window fixed at 1120x740", fixed,
                "frame=\(r1(w.frame.width))×\(r1(w.frame.height)) min=\(r1(w.minSize.width))×\(r1(w.minSize.height)) max=\(r1(w.maxSize.width))×\(r1(w.maxSize.height)) resizable=\(w.styleMask.contains(.resizable))")
        } else {
            add("main window fixed at 1120x740", false, "window not created")
        }

        let passed = checks.filter { ($0["passed"] as? Bool) == true }.count
        return [
            "total": checks.count,
            "passed": passed,
            "failed": checks.count - passed,
            "allPassed": passed == checks.count,
            "contentSize": ["width": contentSize.width, "height": contentSize.height],
            "checks": checks,
            "pages": pages,
        ]
    }
}
