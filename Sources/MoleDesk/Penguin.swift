import AppKit

/// King Penguin 配色板：SALT CLOUD / GLACIER MIST / NECK GOLD / AMBER BEAK / SLATE PLUME。
///
/// 取自企鹅自然摄影的一组冷暖平衡色：暖白盐云、冷调冰川雾、颈部的暖金与琥珀喙、
/// 尾羽的深石板蓝灰。用于磁盘占用这类「数据分布」场景有两个好处：
///
/// 1. 冷暖双轴可编码量级——暖金/琥珀 = 占用大，冷灰青/石板 = 占用小，
///    不需要靠彩虹色相做无意义的区分；
/// 2. 饱和度整体偏低，在大量色块并置时不刺眼，符合 Apple HIG 的克制观感。
///
/// 深色模式下整组色板会整体压暗一档，避免暖白盐云在深底上形成刺眼亮斑。
enum Penguin {

    // MARK: - 基色（浅色模式）

    /// 由 0-255 的 RGB 三元组构造 sRGB 颜色。
    private static func rgb(_ r: Double, _ g: Double, _ b: Double) -> NSColor {
        NSColor(calibratedRed: CGFloat(r) / 255.0,
                green: CGFloat(g) / 255.0,
                blue: CGFloat(b) / 255.0,
                alpha: 1.0)
    }

    /// 盐云 · 暖白 #EBE6D9
    static let saltCloud = rgb(235, 230, 217)
    /// 冰川雾 · 冷灰青 #B5CBD0
    static let glacierMist = rgb(181, 203, 208)
    /// 颈金 · 暖金 #F1B850
    static let neckGold = rgb(241, 184, 80)
    /// 琥珀喙 · 橙棕 #D98236
    static let amberBeak = rgb(217, 130, 54)
    /// 石板羽 · 深蓝灰 #38454F
    static let slatePlume = rgb(56, 69, 79)

    /// 深色模式下的同族色：整体压暗、去掉暖白的刺眼感。
    static let saltCloudDark = rgb(124, 130, 136)
    static let glacierMistDark = rgb(110, 138, 146)
    static let neckGoldDark = rgb(201, 151, 63)
    static let amberBeakDark = rgb(181, 107, 42)
    static let slatePlumeDark = rgb(74, 90, 102)

    // MARK: - 语义别名（供 UI 直接引用）

    /// 路径栏 / 卡片描边等「结构色」——冷调，不与数据色抢注意力。
    static let structure = glacierMist
    /// 强调色——占用最大的一项用暖金，视觉焦点唯一。
    static let accent = neckGold
    /// 次强调——第二梯队用琥珀喙。
    static let accentSecondary = amberBeak
    /// 轨道 / 分隔——石板羽的极淡版本。
    static let track = slatePlume.withAlphaComponent(0.18)
    /// 深色模式下的正文色（色块上的文字）。
    static let onLightFill = slatePlume
    /// 浅色模式下的正文色（色块上的文字）。
    static let onDarkFill = saltCloud

    // MARK: - treemap 色阶

    /// treemap 的色阶顺序：先按色族轮转，再按明度分档。
    /// 相邻色块必定落在不同色族，避免出现两片难以区分的近似色。
    private static let lightFamilies: [NSColor] = [neckGold, slatePlume, glacierMist, amberBeak, saltCloud]
    private static let darkFamilies: [NSColor] = [neckGoldDark, slatePlumeDark, glacierMistDark, amberBeakDark, saltCloudDark]

    /// 第 index 号色块的填充色。
    /// - 三档明度：原色 → 掺暖白变淡 → 掺石板变深，保证 15 个色块内不重复。
    /// - 每 15 个色块换一次色族起点偏移，长期列表下依旧有区分度。
    static func treemapFill(at index: Int) -> NSColor {
        let families = lightFamilies
        let cycle = index / (families.count * 3)
        let tier = (index / families.count) % 3
        let family = families[(index + cycle * 2) % families.count]
        switch tier {
        case 0: return family
        case 1: return mix(family, saltCloud, 0.42)
        default: return mix(family, slatePlume, 0.30)
        }
    }

    /// 深色模式下的 treemap 填充色：整组压暗一档。
    static func treemapFill(at index: Int, dark: Bool) -> NSColor {
        guard dark else { return treemapFill(at: index) }
        let families = darkFamilies
        let cycle = index / (families.count * 3)
        let tier = (index / families.count) % 3
        let family = families[(index + cycle * 2) % families.count]
        switch tier {
        case 0: return family
        case 1: return mix(family, saltCloudDark, 0.40)
        default: return mix(family, slatePlumeDark, 0.34)
        }
    }

    // MARK: - 颜色工具

    /// 两色线性混合，t=0 取 a，t=1 取 b。
    static func mix(_ a: NSColor, _ b: NSColor, _ t: CGFloat) -> NSColor {
        let ar: NSColor = a.usingColorSpace(.sRGB) ?? a
        let br: NSColor = b.usingColorSpace(.sRGB) ?? b
        let k: CGFloat = max(0, min(1, t))
        let r: CGFloat = ar.redComponent + (br.redComponent - ar.redComponent) * k
        let g: CGFloat = ar.greenComponent + (br.greenComponent - ar.greenComponent) * k
        let bl: CGFloat = ar.blueComponent + (br.blueComponent - ar.blueComponent) * k
        let al: CGFloat = ar.alphaComponent + (br.alphaComponent - ar.alphaComponent) * k
        return NSColor(calibratedRed: r, green: g, blue: bl, alpha: al)
    }

    /// WCAG 相对亮度，用于决定色块上的文字用深色还是浅色。
    static func relativeLuminance(_ color: NSColor) -> CGFloat {
        guard let c = color.usingColorSpace(.sRGB) else { return 0.5 }
        func lin(_ v: CGFloat) -> CGFloat {
            v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * lin(c.redComponent) + 0.7152 * lin(c.greenComponent) + 0.0722 * lin(c.blueComponent)
    }

    /// 色块上的文字颜色：底色亮则用深色字，暗则用浅色字。
    /// 这是 treemap 里唯一能同时保住「浅暖白块」和「深石板块」可读性的做法。
    static func labelColor(on fill: NSColor) -> NSColor {
        relativeLuminance(fill) > 0.42 ? onLightFill : onDarkFill
    }
}
