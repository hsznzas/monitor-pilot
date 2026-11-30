import AppKit
import ApplicationServices
import Carbon.HIToolbox

/// Easy Arrange: moves the front window into a zone of the screen it is on.
/// Zones are fractions of the visible screen: x, y, width, height.
struct Zone: Identifiable, Hashable {
    let id: String
    let name: String
    let rect: CGRect
}

enum WindowArranger {
    static let zones: [Zone] = [
        .init(id: "left", name: "Left half", rect: .init(x: 0, y: 0, width: 0.5, height: 1)),
        .init(id: "right", name: "Right half", rect: .init(x: 0.5, y: 0, width: 0.5, height: 1)),
        .init(id: "full", name: "Full", rect: .init(x: 0, y: 0, width: 1, height: 1)),
        .init(id: "t1", name: "Left third", rect: .init(x: 0, y: 0, width: 1.0 / 3, height: 1)),
        .init(id: "t2", name: "Middle third", rect: .init(x: 1.0 / 3, y: 0, width: 1.0 / 3, height: 1)),
        .init(id: "t3", name: "Right third", rect: .init(x: 2.0 / 3, y: 0, width: 1.0 / 3, height: 1)),
        .init(id: "c", name: "Center (focus)", rect: .init(x: 0.2, y: 0, width: 0.6, height: 1)),
        .init(id: "l23", name: "Left two thirds", rect: .init(x: 0, y: 0, width: 2.0 / 3, height: 1)),
        .init(id: "r23", name: "Right two thirds", rect: .init(x: 1.0 / 3, y: 0, width: 2.0 / 3, height: 1)),
        .init(id: "tl", name: "Top left quarter", rect: .init(x: 0, y: 0, width: 0.5, height: 0.5)),
        .init(id: "tr", name: "Top right quarter", rect: .init(x: 0.5, y: 0, width: 0.5, height: 0.5)),
        .init(id: "bl", name: "Bottom left quarter", rect: .init(x: 0, y: 0.5, width: 0.5, height: 0.5)),
        .init(id: "br", name: "Bottom right quarter", rect: .init(x: 0.5, y: 0.5, width: 0.5, height: 0.5)),
    ]

    /// ⌃⌥⌘ + key
    static let hotkeys: [(Int, Zone)] = [
        (kVK_LeftArrow, zones[0]), (kVK_RightArrow, zones[1]), (kVK_Return, zones[2]),
        (kVK_ANSI_1, zones[3]), (kVK_ANSI_2, zones[4]), (kVK_ANSI_3, zones[5]),
        (kVK_ANSI_C, zones[6]), (kVK_ANSI_E, zones[7]), (kVK_ANSI_T, zones[8]),
        (kVK_ANSI_U, zones[9]), (kVK_ANSI_I, zones[10]), (kVK_ANSI_J, zones[11]), (kVK_ANSI_N, zones[12]),
    ]

    static let hotkeyLabels: [String: String] = [
        "left": "←", "right": "→", "full": "↩", "t1": "1", "t2": "2", "t3": "3", "c": "C",
        "l23": "E", "r23": "T", "tl": "U", "tr": "I", "bl": "J", "br": "N",
    ]

    static var trusted: Bool { AXIsProcessTrusted() }

    static func askForPermission() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    static func move(to zone: Zone) {
        guard trusted else { askForPermission(); return }
        guard let app = NSWorkspace.shared.frontmostApplication else { return }
        let axApp = AXUIElementCreateApplication(app.processIdentifier)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(axApp, kAXFocusedWindowAttribute as CFString, &value) == .success,
              let window = value else { return }
        let win = window as! AXUIElement

        let screen = screenOf(win) ?? NSScreen.main!
        let vf = screen.visibleFrame
        let primaryH = NSScreen.screens.first!.frame.height
        // AX uses top-left origin; AppKit uses bottom-left.
        let topLeftY = primaryH - vf.maxY
        var origin = CGPoint(x: vf.minX + zone.rect.minX * vf.width, y: topLeftY + zone.rect.minY * vf.height)
        var size = CGSize(width: zone.rect.width * vf.width, height: zone.rect.height * vf.height)
        if let p = AXValueCreate(.cgPoint, &origin), let s = AXValueCreate(.cgSize, &size) {
            AXUIElementSetAttributeValue(win, kAXPositionAttribute as CFString, p)
            AXUIElementSetAttributeValue(win, kAXSizeAttribute as CFString, s)
            AXUIElementSetAttributeValue(win, kAXPositionAttribute as CFString, p) // second pass after resize
        }
    }

    private static func screenOf(_ win: AXUIElement) -> NSScreen? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(win, kAXPositionAttribute as CFString, &value) == .success else { return nil }
        var pt = CGPoint.zero
        AXValueGetValue(value as! AXValue, .cgPoint, &pt)
        let primaryH = NSScreen.screens.first!.frame.height
        let appKitPoint = CGPoint(x: pt.x + 10, y: primaryH - pt.y - 10)
        return NSScreen.screens.first { $0.frame.contains(appKitPoint) }
    }
}
