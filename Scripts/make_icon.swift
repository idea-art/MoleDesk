import AppKit
import Foundation

// 生成 MoleDesk 图标：圆角方形渐变底 + 白色同心环（磁盘/靶心意象）+ 小指示点。
// 纯 AppKit 绘制，无外部资源、无第三方依赖。

let args = CommandLine.arguments
guard args.count >= 2 else {
    FileHandle.standardError.write("usage: make_icon.swift <output-iconset-dir>\n".data(using: .utf8)!)
    exit(1)
}
let dir = URL(fileURLWithPath: args[1])
try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

let size: CGFloat = 1024
let image = NSImage(size: NSSize(width: size, height: size))
image.lockFocus()
guard let ctx = NSGraphicsContext.current?.cgContext else { exit(2) }

let rect = NSRect(x: 0, y: 0, width: size, height: size)
let rounded = NSBezierPath(roundedRect: rect.insetBy(dx: 32, dy: 32), xRadius: 224, yRadius: 224)
ctx.saveGState()
rounded.addClip()
let colors = [
    NSColor(calibratedRed: 0.20, green: 0.48, blue: 0.94, alpha: 1).cgColor,
    NSColor(calibratedRed: 0.10, green: 0.29, blue: 0.68, alpha: 1).cgColor,
] as CFArray
let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1])!
ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: size), end: CGPoint(x: size, y: 0), options: [])
ctx.restoreGState()

// 同心环
let center = CGPoint(x: size / 2, y: size / 2 + 18)
NSColor.white.withAlphaComponent(0.96).setStroke()
let outer = NSBezierPath(ovalIn: NSRect(x: center.x - 300, y: center.y - 300, width: 600, height: 600))
outer.lineWidth = 74
outer.stroke()

NSColor.white.withAlphaComponent(0.55).setFill()
let inner = NSBezierPath(ovalIn: NSRect(x: center.x - 126, y: center.y - 126, width: 252, height: 252))
inner.fill()

NSColor(calibratedRed: 0.99, green: 0.72, blue: 0.28, alpha: 1).setFill()
let dot = NSBezierPath(ovalIn: NSRect(x: center.x + 210, y: center.y + 210, width: 96, height: 96))
dot.fill()

// 底部一条细微的轨道线
NSColor.white.withAlphaComponent(0.35).setStroke()
let track = NSBezierPath()
track.move(to: NSPoint(x: 250, y: 190))
track.line(to: NSPoint(x: 774, y: 190))
track.lineWidth = 26
track.lineCapStyle = .round
track.stroke()

image.unlockFocus()

guard let tiff = image.tiffRepresentation,
      let rep = NSBitmapImageRep(data: tiff),
      let png = rep.representation(using: .png, properties: [:]) else { exit(3) }
try png.write(to: dir.appendingPathComponent("icon_512x512@2x.png"))
print("icon written: \(dir.path)/icon_512x512@2x.png")
