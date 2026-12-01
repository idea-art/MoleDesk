import AppKit

// MARK: - 设计系统
// Apple HIG：系统材质、SF Symbols、系统字体（仅 regular / medium / semibold）、
// 动态颜色自动适配浅色/深色、无 WebView、无第三方依赖。

enum Theme {
    static let accent: NSColor = .controlAccentColor
    static let primaryText: NSColor = .labelColor
    static let secondaryText: NSColor = .secondaryLabelColor
    static let tertiaryText: NSColor = .tertiaryLabelColor
    static let cardFill: NSColor = .controlBackgroundColor
    static let separator: NSColor = .separatorColor
    static let danger: NSColor = .systemRed
    static let caution: NSColor = .systemOrange
    static let safe: NSColor = .systemGreen
    static let info: NSColor = .systemBlue

    static func font(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
        .systemFont(ofSize: size, weight: weight)
    }
    static func mono(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
        .monospacedSystemFont(ofSize: size, weight: weight)
    }

    static func label(_ text: String,
                      size: CGFloat = 13,
                      weight: NSFont.Weight = .regular,
                      color: NSColor = primaryText,
                      mono: Bool = false,
                      alignment: NSTextAlignment = .left) -> NSTextField {
        let f = NSTextField(labelWithString: text)
        f.font = mono ? Theme.mono(size, weight) : Theme.font(size, weight)
        f.textColor = color
        f.alignment = alignment
        f.lineBreakMode = .byTruncatingTail
        f.isSelectable = false
        f.translatesAutoresizingMaskIntoConstraints = false
        return f
    }

    static func symbol(_ name: String, size: CGFloat = 16, tint: NSColor = .secondaryLabelColor) -> NSImageView {
        let v = NSImageView()
        v.image = NSImage(systemSymbolName: name, accessibilityDescription: nil)
        v.contentTintColor = tint
        v.imageScaling = .scaleProportionallyUpOrDown
        v.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            v.widthAnchor.constraint(equalToConstant: size + 2),
            v.heightAnchor.constraint(equalToConstant: size + 2),
        ])
        return v
    }

    static func button(_ title: String,
                       symbol: String? = nil,
                       primary: Bool = false,
                       target: Any? = nil,
                       action: Selector? = nil) -> NSButton {
        let b = NSButton(title: title, target: target, action: action)
        b.font = font(12, .medium)
        b.bezelStyle = .rounded
        b.isBordered = true
        b.setButtonType(.momentaryPushIn)
        b.translatesAutoresizingMaskIntoConstraints = false
        if let symbol {
            b.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            b.imagePosition = .imageLeading
            b.imageScaling = .scaleProportionallyDown
        }
        if primary {
            b.bezelColor = accent
            b.contentTintColor = .white
            b.font = font(12, .semibold)
        }
        b.heightAnchor.constraint(equalToConstant: 28).isActive = true
        return b
    }

    static func horizontalLine() -> NSView {
        let v = NSView()
        v.wantsLayer = true
        v.layer?.backgroundColor = separator.cgColor
        v.translatesAutoresizingMaskIntoConstraints = false
        v.heightAnchor.constraint(equalToConstant: 1).isActive = true
        return v
    }

    static func spacer(_ size: CGFloat) -> NSView {
        let v = NSView()
        v.translatesAutoresizingMaskIntoConstraints = false
        if size > 0 { v.widthAnchor.constraint(equalToConstant: size).isActive = true }
        return v
    }

    static func badge(_ text: String, color: NSColor) -> NSView {
        let box = NSView()
        box.wantsLayer = true
        box.layer?.backgroundColor = color.withAlphaComponent(0.12).cgColor
        box.layer?.cornerRadius = 5
        box.translatesAutoresizingMaskIntoConstraints = false
        let l = label(text, size: 10, weight: .medium, color: color)
        l.alignment = .center
        box.addSubview(l)
        NSLayoutConstraint.activate([
            l.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 7),
            l.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -7),
            l.topAnchor.constraint(equalTo: box.topAnchor, constant: 3),
            l.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -3),
        ])
        return box
    }

    static func fill(_ container: NSView, with child: NSView,
                     insets: NSEdgeInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)) {
        child.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(child)
        NSLayoutConstraint.activate([
            child.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: insets.left),
            child.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -insets.right),
            child.topAnchor.constraint(equalTo: container.topAnchor, constant: insets.top),
            child.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -insets.bottom),
        ])
    }
}

// MARK: - 卡片容器（NSBox 的动态颜色会自动跟随深浅模式）

class CardView: NSBox {
    /// NSBox.contentView 是 IUO 可选值，统一封装成非可选入口，避免各处散落强解包。
    var cardContent: NSView { contentView ?? self }

    init(padding: CGFloat = 16) {
        super.init(frame: .zero)
        boxType = .custom
        borderColor = .separatorColor
        borderWidth = 1
        cornerRadius = 12
        fillColor = .controlBackgroundColor
        contentViewMargins = NSSize(width: padding, height: padding)
        translatesAutoresizingMaskIntoConstraints = false
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
}

// MARK: - 通用进度条（单次绘制，无动画、无定时器）

final class MeterView: NSView {
    var fraction: Double = 0 { didSet { needsDisplay = true } }
    var tint: NSColor = .controlAccentColor { didSet { needsDisplay = true } }
    var track: NSColor = .separatorColor { didSet { needsDisplay = true } }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let h: CGFloat = 6
        let y = (bounds.height - h) / 2
        let full = NSRect(x: 0, y: y, width: bounds.width, height: h)
        let bg = NSBezierPath(roundedRect: full, xRadius: h / 2, yRadius: h / 2)
        track.withAlphaComponent(0.45).setFill()
        bg.fill()
        let w = max(0, min(1, fraction)) * bounds.width
        if w > 0.5 {
            let fg = NSBezierPath(roundedRect: NSRect(x: 0, y: y, width: w, height: h),
                                  xRadius: h / 2, yRadius: h / 2)
            tint.setFill()
            fg.fill()
        }
    }
}

// MARK: - 指标卡

final class StatCard: CardView {
    let titleLabel = Theme.label("", size: 11, weight: .medium, color: .secondaryLabelColor)
    let valueLabel = Theme.label("—", size: 25, weight: .semibold)
    let detailLabel = Theme.label("", size: 11, color: .tertiaryLabelColor)
    let meter = MeterView()
    private let iconView = Theme.symbol("circle", size: 14, tint: .secondaryLabelColor)

    init(title: String, icon: String, tint: NSColor) {
        super.init(padding: 16)
        let head = NSStackView(views: [iconView, titleLabel, NSView()])
        head.orientation = .horizontal
        head.spacing = 6
        head.alignment = .centerY
        iconView.image = NSImage(systemSymbolName: icon, accessibilityDescription: nil)
        iconView.contentTintColor = tint
        titleLabel.stringValue = title

        let stack = NSStackView(views: [head, valueLabel, detailLabel, meter])
        stack.orientation = .vertical
        stack.spacing = 6
        stack.alignment = .leading
        stack.translatesAutoresizingMaskIntoConstraints = false
        cardContent.addSubview(stack)
        Theme.fill(cardContent, with: stack, insets: NSEdgeInsets(top: 2, left: 2, bottom: 2, right: 2))
        NSLayoutConstraint.activate([
            meter.widthAnchor.constraint(equalTo: stack.widthAnchor),
            meter.heightAnchor.constraint(equalToConstant: 8),
            valueLabel.heightAnchor.constraint(equalToConstant: 30),
        ])
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    func set(value: String, detail: String, fraction: Double, color: NSColor? = nil) {
        valueLabel.stringValue = value
        detailLabel.stringValue = detail
        meter.fraction = fraction
        if let color { meter.tint = color; iconView.contentTintColor = color }
    }
}

// MARK: - 空状态

final class EmptyStateView: NSView {
    init(symbol: String, title: String, message: String, buttonTitle: String? = nil,
         target: Any? = nil, action: Selector? = nil) {
        super.init(frame: .zero)
        let icon = NSImageView()
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        icon.contentTintColor = .tertiaryLabelColor
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.widthAnchor.constraint(equalToConstant: 44).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 44).isActive = true

        let t = Theme.label(title, size: 15, weight: .semibold, alignment: .center)
        let m = Theme.label(message, size: 12, color: .secondaryLabelColor, alignment: .center)
        m.lineBreakMode = .byWordWrapping
        m.maximumNumberOfLines = 3
        m.preferredMaxLayoutWidth = 380

        var views: [NSView] = [icon, t, m]
        if let buttonTitle { views.append(Theme.button(buttonTitle, primary: true, target: target, action: action)) }
        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.spacing = 10
        stack.alignment = .centerX
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            m.widthAnchor.constraint(equalToConstant: 380),
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
}
