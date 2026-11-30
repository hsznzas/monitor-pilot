// Draws the Monitor Pilot app icon ("Junction") and writes Resources/AppIcon.icns.
// Run from the repo root: swift tools/make-icon.swift
import AppKit

func color(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: a)
}

/// Everything is laid out on a 1024 grid with the origin top-left, like the SVG it came from.
func drawIcon(_ ctx: CGContext, size: CGFloat) {
    let s = size / 1024
    ctx.saveGState()
    ctx.translateBy(x: 0, y: size)
    ctx.scaleBy(x: s, y: -s)

    // Tile with a soft shadow, as macOS icons have.
    let tile = CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 185, cornerHeight: 185, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: 12), blur: 28, color: color(0x000000, 0.28))
    ctx.addPath(tile); ctx.setFillColor(color(0x2563EB)); ctx.fillPath()
    ctx.restoreGState()
    ctx.saveGState()
    ctx.addPath(tile); ctx.clip()
    let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [color(0x3B82F6), color(0x1D4ED8)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(grad, start: CGPoint(x: 512, y: 100), end: CGPoint(x: 512, y: 924), options: [])
    ctx.restoreGState()

    // Screen.
    let screen = CGPath(roundedRect: CGRect(x: 232, y: 262, width: 560, height: 380), cornerWidth: 44, cornerHeight: 44, transform: nil)
    ctx.addPath(screen); ctx.setFillColor(color(0x0F172A)); ctx.fillPath()
    ctx.addPath(screen); ctx.setStrokeColor(color(0xFFFFFF)); ctx.setLineWidth(30); ctx.strokePath()

    // Stand.
    ctx.setFillColor(color(0xFFFFFF))
    ctx.fill(CGRect(x: 472, y: 642, width: 80, height: 70))
    ctx.addPath(CGPath(roundedRect: CGRect(x: 352, y: 712, width: 320, height: 34), cornerWidth: 17, cornerHeight: 17, transform: nil))
    ctx.fillPath()

    // The junction: one track splitting two ways.
    ctx.setLineCap(.round); ctx.setLineJoin(.round); ctx.setLineWidth(34)
    // Light branch first, so the white track sits on top where they meet.
    ctx.setStrokeColor(color(0x7DD3FC))
    ctx.move(to: CGPoint(x: 512, y: 505)); ctx.addQuadCurve(to: CGPoint(x: 632, y: 365), control: CGPoint(x: 512, y: 425)); ctx.strokePath()
    ctx.setStrokeColor(color(0xFFFFFF))
    ctx.move(to: CGPoint(x: 512, y: 600)); ctx.addLine(to: CGPoint(x: 512, y: 505)); ctx.strokePath()
    ctx.move(to: CGPoint(x: 512, y: 505)); ctx.addQuadCurve(to: CGPoint(x: 392, y: 365), control: CGPoint(x: 512, y: 425)); ctx.strokePath()
    ctx.setFillColor(color(0xFFFFFF)); ctx.fillEllipse(in: CGRect(x: 352, y: 330, width: 56, height: 56))
    ctx.setFillColor(color(0x7DD3FC)); ctx.fillEllipse(in: CGRect(x: 616, y: 330, width: 56, height: 56))
    ctx.restoreGState()
}

func png(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    let g = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = g
    drawIcon(g.cgContext, size: CGFloat(px))
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let fm = FileManager.default
let set = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("AppIcon.iconset")
try? fm.removeItem(at: set)
try fm.createDirectory(at: set, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    try png(base).write(to: set.appendingPathComponent("icon_\(base)x\(base).png"))
    try png(base * 2).write(to: set.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
try png(1024).write(to: URL(fileURLWithPath: "docs/icon.png"))
let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", set.path, "-o", "Resources/AppIcon.icns"]
try p.run(); p.waitUntilExit()
print(p.terminationStatus == 0 ? "Wrote Resources/AppIcon.icns and docs/icon.png" : "iconutil failed")
