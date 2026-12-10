import AppKit
import SwiftUI

/// Debug aid: renders a page of the main window to a PNG without showing it.
/// Usage: MonitorPilot snapshot <page name> <out.png>
@MainActor
enum Snapshot {
    static func run(page name: String, to path: String) -> Int32 {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        if name.lowercased() == "warmthrow" { return panel(to: path) }
        guard let page = Page.allCases.first(where: { $0.rawValue.lowercased() == name.lowercased() }) else {
            fputs("pages: \(Page.allCases.map(\.rawValue).joined(separator: ", "))\n", stderr)
            return 2
        }
        let store = MonitorStore()
        let host = NSHostingView(rootView: MainWindow(page: page).environmentObject(store).environmentObject(store.warmth))
        let height = Double(ProcessInfo.processInfo.environment["MP_SNAPSHOT_HEIGHT"] ?? "") ?? 760
        return render(host, width: 1000, height: height, to: path)
    }

    /// The Warmth controls as they sit in the menu bar panel.
    static func panel(to path: String) -> Int32 {
        let store = MonitorStore()
        let host = NSHostingView(rootView: WarmthRow().padding(14).frame(width: 340).environmentObject(store.warmth))
        return render(host, width: 340, height: 240, to: path)
    }

    private static func render(_ host: NSView, width: Double, height: Double, to path: String) -> Int32 {
        let window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: width, height: height),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.contentView = host
        window.orderFrontRegardless()
        RunLoop.main.run(until: Date().addingTimeInterval(6))
        guard let view = window.contentView?.superview ?? window.contentView,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return 1 }
        view.cacheDisplay(in: view.bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]) else { return 1 }
        do { try png.write(to: URL(fileURLWithPath: path)) } catch { return 1 }
        return 0
    }
}
