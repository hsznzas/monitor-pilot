import AppKit

/// The menu bar version of the Junction icon: a monitor with a track splitting two ways.
/// Drawn as a template image, so macOS paints it black or white to match the menu bar.
enum MenuBarIcon {
    static let image: NSImage = {
        let img = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
            NSColor.black.set()
            let screen = NSBezierPath(roundedRect: NSRect(x: 1.5, y: 2, width: 15, height: 10.5), xRadius: 2.2, yRadius: 2.2)
            screen.lineWidth = 1.6
            screen.stroke()

            let stand = NSBezierPath()
            stand.move(to: NSPoint(x: 9, y: 12.5)); stand.line(to: NSPoint(x: 9, y: 15.2))
            stand.move(to: NSPoint(x: 5.8, y: 15.8)); stand.line(to: NSPoint(x: 12.2, y: 15.8))
            stand.lineWidth = 1.6
            stand.lineCapStyle = .round
            stand.stroke()

            let fork = NSBezierPath()
            fork.move(to: NSPoint(x: 9, y: 10.6)); fork.line(to: NSPoint(x: 9, y: 8.6))
            fork.curve(to: NSPoint(x: 6, y: 5.4), controlPoint1: NSPoint(x: 9, y: 7.2), controlPoint2: NSPoint(x: 8, y: 6.2))
            fork.move(to: NSPoint(x: 9, y: 8.6))
            fork.curve(to: NSPoint(x: 12, y: 5.4), controlPoint1: NSPoint(x: 9, y: 7.2), controlPoint2: NSPoint(x: 10, y: 6.2))
            fork.lineWidth = 1.5
            fork.lineCapStyle = .round
            fork.lineJoinStyle = .round
            fork.stroke()
            NSBezierPath(ovalIn: NSRect(x: 4.8, y: 4.2, width: 2.4, height: 2.4)).fill()
            NSBezierPath(ovalIn: NSRect(x: 10.8, y: 4.2, width: 2.4, height: 2.4)).fill()
            return true
        }
        img.isTemplate = true
        img.accessibilityDescription = "Monitor Pilot"
        return img
    }()
}
