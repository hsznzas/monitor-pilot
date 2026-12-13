import AppKit
import SwiftUI

/// Debug aid: renders a page of the main window, or the menu bar panel, to a PNG without showing it.
/// Usage: MonitorPilot snapshot <page name | Panel> <out.png>
/// With MP_SNAPSHOT_DEMO=1 the store is filled with a pretend Dell monitor, so pages can be
/// judged on a machine with no monitor attached (the CI runner).
@MainActor
enum Snapshot {
    static func run(page name: String, to path: String) -> Int32 {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let env = ProcessInfo.processInfo.environment
        let isPanel = name.lowercased() == "panel"
        let page = Page.allCases.first(where: { $0.rawValue.lowercased() == name.lowercased() })
        guard isPanel || page != nil else {
            fputs("pages: Panel, \(Page.allCases.map(\.rawValue).joined(separator: ", "))\n", stderr)
            return 2
        }
        let store = MonitorStore()
        if env["MP_SNAPSHOT_DEMO"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { Demo.fill(store) }
        }
        let root: AnyView = isPanel
            ? AnyView(QuickPanel().environmentObject(store).environmentObject(store.warmth))
            : AnyView(MainWindow(page: page).environmentObject(store).environmentObject(store.warmth))
        let host = NSHostingView(rootView: root)
        let height = Double(env["MP_SNAPSHOT_HEIGHT"] ?? "") ?? 760
        let width = isPanel ? 380.0 : (Double(env["MP_SNAPSHOT_WIDTH"] ?? "") ?? 1000)
        let window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: width, height: height),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        // Borderless, so macOS doesn't shrink a tall window to fit the runner's small screen.
        window.contentView = host
        window.orderFrontRegardless()
        RunLoop.main.run(until: Date().addingTimeInterval(isPanel ? 4 : 6))
        if isPanel {
            // The panel is as tall as its content, the way the menu bar shows it.
            let fit = host.fittingSize
            window.setContentSize(NSSize(width: width, height: fit.height))
            RunLoop.main.run(until: Date().addingTimeInterval(1))
        }
        guard let view = window.contentView?.superview ?? window.contentView,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return 1 }
        view.cacheDisplay(in: view.bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]) else { return 1 }
        do { try png.write(to: URL(fileURLWithPath: path)) } catch { return 1 }
        return 0
    }
}

/// A pretend Dell U4025QW for snapshots. Never used by the running app.
@MainActor
enum Demo {
    static let caps = "(prot(monitor)type(LCD)model(U4025QW)cmds(01 02 03 07 0C E3 F3)vcp(02 04 05 08 10 12 14(01 04 05 06 08 09 0B 0C) 16 18 1A 52 60(0F 11 12 19 1B) 62 87 AA(01 02 04) AC AE B2 B6 C0 C6 C8 C9 CC(02 03 04 06 09 0A 0D 0E) D6(01 04 05) DF E2(00 02 03 04 0E 12 14 23 24) E9(00 02 21 24 22))mccs_ver(2.1))"

    static func fill(_ store: MonitorStore) {
        let c = Capabilities(caps)
        store.caps = c
        store.status = "Connected: U4025QW"
        let values: [UInt8: (Int, Int)] = [
            0x10: (42, 100), 0x12: (75, 100), 0x87: (50, 100), 0x62: (30, 100),
            0x14: (0x0B, 0x0C), 0x16: (100, 100), 0x18: (100, 100), 0x1A: (100, 100),
            0x60: (0x1B, 0x1B), 0xE2: (0x00, 0x24), 0xE9: (0x00, 0x24), 0xCC: (0x02, 0x0E),
            0xD6: (0x01, 0x05), 0xC0: (1834, 0xFFFF), 0xC9: (0x0102, 0xFFFF), 0xDF: (0x0201, 0xFFFF),
            0xAC: (0x3A98, 0xFFFF), 0xAE: (0x2EE0, 0xFFFF),
        ]
        for (code, v) in values { store.readings[code] = VCPReading(code: code, current: v.0, max: v.1) }
        store.lastRefresh = Date()
        store.busy = false
        if store.settings.thisMacInput == nil { store.settings.thisMacInput = 0x1B }
        if store.settings.otherMacInput == nil { store.settings.otherMacInput = 0x19 }
        store.nicknames = ["60:1B": "Mac mini", "60:19": "MacBook Pro", "60:11": "Apple TV"]
        if store.scenes.isEmpty {
            store.scenes = [Scene(name: "Day work", values: ["10": 70, "12": 75]),
                            Scene(name: "Movie", values: ["10": 35, "12": 80]),
                            Scene(name: "Night", values: ["10": 15, "12": 60])]
        }
    }
}
