import SwiftUI

@main
struct Entry {
    static func main() {
        let args = Array(CommandLine.arguments.dropFirst())
        if args.first == "snapshot", args.count == 3 {
            exit(MainActor.assumeIsolated { Snapshot.run(page: args[1], to: args[2]) })
        }
        if let first = args.first, !first.hasPrefix("-") {
            exit(CLI.run(args))
        }
        MonitorPilotApp.main()
    }
}

/// Owns the store so it starts at launch (shortcuts, Auto Mode, hotplug watching),
/// not when a SwiftUI scene first happens to draw.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let store = MonitorStore()

    func applicationWillTerminate(_ notification: Notification) {
        store.sleepTimer?.wakeBeforeQuit()
        store.warmth.stop()
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        USBWatch.shared.start()
        Updater.shared.start()
        store.warmth.start()
        NSAppleEventManager.shared().setEventHandler(
            self, andSelector: #selector(handleURL(_:reply:)),
            forEventClass: AEEventClass(kInternetEventClass), andEventID: AEEventID(kAEGetURL))
    }

    /// monitorpilot://switch | toggle | home | window | whitepoint/on|off|toggle|<n> | warmth/... | input/<hex>  (for Raycast, Shortcuts, Stream Deck)
    @objc func handleURL(_ event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
        guard let text = event.paramDescriptor(forKeyword: keyDirectObject)?.stringValue,
              let url = URL(string: text), url.scheme == "monitorpilot" else { return }
        store.note("Link: \(text)")
        switch url.host {
        case "switch": store.switchToOtherComputer()
        case "toggle": store.toggleComputer()
        case "home": store.switchToThisMac()
        case "window":
            // On a cold launch the link can arrive before the menu bar label subscribes,
            // so leave a flag it picks up when it appears.
            MenuBarLabel.windowWanted = true
            NotificationCenter.default.post(name: .mpOpenMainWindow, object: nil)
        case "whitepoint":
            // monitorpilot://whitepoint/on | off | toggle | <percent>
            let arg = url.pathComponents.dropFirst().first ?? "toggle"
            switch arg {
            case "on": store.setWhitePoint(on: true)
            case "off": store.setWhitePoint(on: false)
            case "toggle": store.setWhitePoint(on: !store.whitePoint.on)
            default:
                if let n = Int(arg) { store.setWhitePoint(on: true, level: n) } else { store.note("Unknown link \(text)") }
            }
        case "warmth":
            // monitorpilot://warmth/on | off | toggle | darkroom | darkest | movie | hour | sunrise | resume
            //                      | warmer | cooler | schedule | dim/<percent> | <kelvin>
            let parts = Array(url.pathComponents.dropFirst())
            let w = store.warmth
            switch parts.first ?? "toggle" {
            case "on": w.setOn(true)
            case "off": w.setOn(false)
            case "toggle": w.setOn(!w.settings.on)
            case "darkroom": w.toggleDarkroom()
            case "darkest": w.darkest()
            case "movie": w.toggleMovie()
            case "hour": w.toggleHour()
            case "sunrise": w.disableUntilSunrise()
            case "resume": w.resume()
            case "schedule": w.resumeSchedule()
            case "warmer": w.nudge(warmer: true)
            case "cooler": w.nudge(warmer: false)
            case "dim":
                if parts.count > 1, let n = Double(parts[1]) {
                    w.settings.on = true
                    w.settings.dim = WarmthRules.clampDim(n / 100)
                } else { store.note("Unknown link \(text)") }
            case let arg:
                if let k = Double(arg), WarmthRules.kelvinRange.contains(k) { w.hold(kelvin: k) } else { store.note("Unknown link \(text)") }
            }
        case "update":
            // monitorpilot://update  checks GitHub and installs a newer version if there is one
            Task { await Updater.shared.check(); await Updater.shared.install() }
        case "input":
            if let v = Int(url.lastPathComponent, radix: 16) { store.switchInput(to: v, label: url.lastPathComponent) }
        default: store.note("Unknown link \(text)")
        }
    }
}

extension Notification.Name {
    /// Posted by monitorpilot://window so the menu bar label can open the main window.
    static let mpOpenMainWindow = Notification.Name("mpOpenMainWindow")
}

/// The menu bar icon. Always alive, so it can carry SwiftUI's openWindow action.
struct MenuBarLabel: View {
    /// Set by a monitorpilot://window link that arrived before this view existed.
    static var windowWanted = false

    @Environment(\.openWindow) var openWindow

    private func show() {
        MenuBarLabel.windowWanted = false
        openWindow(id: "main")
        NSApp.activate(ignoringOtherApps: true)
    }

    var body: some View {
        Image(nsImage: MenuBarIcon.image)
            .onReceive(NotificationCenter.default.publisher(for: .mpOpenMainWindow)) { _ in show() }
            .onAppear { if MenuBarLabel.windowWanted { show() } }
    }
}

struct MonitorPilotApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate

    var body: some SwiftUI.Scene {
        MenuBarExtra {
            QuickPanel().environmentObject(delegate.store).environmentObject(delegate.store.warmth)
        } label: {
            MenuBarLabel()
        }
        .menuBarExtraStyle(.window)

        Window("Monitor Pilot", id: "main") {
            MainWindow().environmentObject(delegate.store).environmentObject(delegate.store.warmth)
        }
    }
}

/// Command line: MonitorPilot caps | dump | devices | cables | ports | watch <seconds> | get <hex> | set <hex> <value>
enum CLI {
    static func run(_ args: [String]) -> Int32 {
        if args[0] == "cables" {
            for l in CableInsight.usbLinks() {
                print((l.ok ? "OK   " : "WARN ") + l.name + " | supports " + l.deviceSupports + " | linked " + l.linkedAt + " | " + l.verdict)
            }
            return 0
        }
        if args[0] == "watch", args.count == 2, let secs = Double(args[1]) {
            let w = HotplugWatcher()
            w.onEvent = { plugged, name in print("\(Date().formatted(date: .omitted, time: .standard)) \(plugged ? "PLUGGED  " : "UNPLUGGED") \(name)"); fflush(stdout) }
            w.start()
            RunLoop.main.run(until: Date().addingTimeInterval(secs))
            return 0
        }
        if args[0] == "usb-map" {
            print(USBMap.report())
            return 0
        }
        if args[0] == "refresh" || args[0] == "refresh-check" {
            let label = args.count > 1 ? args[1] : "cli"
            let signal = RefreshCheck.readSignal(nil)
            let base = RefreshCheck.gather(port: signal.port, monitorHz: signal.hz,
                                           monitorKHz: signal.khz, label: label)
            var done = false
            var final = RefreshCheck.judge(base, measured: 0)
            if let (id, _) = RefreshCheck.externalDisplay() {
                RefreshCheck.measureHz(id) { m in final = RefreshCheck.judge(base, measured: m); done = true }
                let deadline = Date().addingTimeInterval(6)
                while !done && Date() < deadline { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.1)) }
            }
            let r = final.record
            print(final.headline)
            print(final.detail)
            print(String(format: "port               %@", r.port))
            print(String(format: "picture            %@", r.resolution))
            print(String(format: "macOS sending      %.2f Hz", r.macHz))
            print(String(format: "mac frame clock    %@", r.measuredHz > 0 ? String(format: "%.1f Hz", r.measuredHz) : "could not measure"))
            print(String(format: "monitor receiving  %@", final.monitorAnswered ? String(format: "%.2f Hz, %.1f kHz", r.monitorHz, r.monitorKHz) : "no answer"))
            print(String(format: "best at this size  %.0f Hz", r.bestHzHere))
            print(String(format: "best at any size   %.0f Hz at %@", r.bestHzAny, r.bestHzAnyMode))
            print("rates on offer     " + final.ratesOffered.map { String(format: "%.0f", $0) }.joined(separator: ", ") + " Hz")
            if !final.bandwidthNote.isEmpty { print(final.bandwidthNote) }
            return final.verdict.ok ? 0 : 1
        }
        if args[0] == "ports" {
            let problems = Connections.portProblems()
            if problems.isEmpty { print("No port problems") }
            for p in problems { print("PROBLEM @\(p.id): \(p.title) — \(p.explanation) Neighbors: \(p.neighbors.joined(separator: ", "))") }
            return 0
        }
        if args[0] == "warmth" {
            print(Warmth.report())
            return 0
        }
        if args[0] == "version" {
            print(UpdateEngine.currentVersion)
            return 0
        }
        if args[0] == "update" {
            return runUpdate(install: args.count > 1 && args[1] == "install")
        }
        if args[0] == "ethernet" {
            let r = Ethernet.report()
            for f in r.findings { print("- " + f) }
            print("Thunderbolt link to the Dell: \(r.thunderboltToMonitor ? "yes" : "no")")
            print("Monitor's USB here: \(r.monitorUSB.text)")
            print("Keyboard and mouse hub here: \(r.deskUSBHere ? "yes" : "no")")
            print("Internet uses: \(r.name(of: r.primaryInterface)), router \(r.router ?? "none")")
            for p in r.ports {
                print("\(p.fromMonitor ? "[monitor]" : "[mac]    ") \(p.id)  \(p.name)  \(p.speedText)  \(p.ipv4.joined(separator: ", "))  \(p.usbCapText ?? "")")
            }
            return 0
        }
        if args[0] == "devices" {
            for d in Connections.usbDevices() {
                print((d.viaMonitor ? "[monitor] " : "[mac]     ") + d.name + "  —  " + d.detail)
            }
            return 0
        }
        if args[0] == "usb-get" || args[0] == "usb-set" || args[0] == "usb-raw" || args[0] == "dell-usb" {
            return runUSB(args)
        }
        guard let d = DDCDisplay.all().first else { fputs("No external DDC monitor found\n", stderr); return 1 }
        func hex(_ s: String) -> UInt8? { UInt8(s.replacingOccurrences(of: "0x", with: ""), radix: 16) }
        do {
            switch args[0] {
            case "caps":
                print(try d.capabilities())
            case "dump":
                let caps = Capabilities(try d.capabilities())
                for c in caps.codes where VCPCatalog.info(c).kind != .action {
                    let name = VCPCatalog.info(c).name
                    if let r = try? d.read(c) {
                        print(String(format: "0x%02X  %-32@ %@", c, name as NSString, VCPCatalog.pretty(r) as NSString))
                    } else {
                        print(String(format: "0x%02X  %-32@ (no answer)", c, name as NSString))
                    }
                }
            case "raw" where args.count >= 3:
                // raw <replyLen> <hex byte> <hex byte> ...
                guard let n = Int(args[1]) else { return usage() }
                let bytes = args.dropFirst(2).compactMap { UInt8($0.replacingOccurrences(of: "0x", with: ""), radix: 16) }
                let r = try d.transact(bytes, replyLength: n)
                print(r.map { String(format: "%02X", $0) }.joined(separator: " "))
            case "get" where args.count == 2:
                guard let c = hex(args[1]) else { return usage() }
                let r = try d.read(c)
                print("\(r.current) \(r.max)  \(VCPCatalog.pretty(r))")
            case "set" where args.count == 3:
                guard let c = hex(args[1]), let v = Int(args[2]) ?? Int(args[2].replacingOccurrences(of: "0x", with: ""), radix: 16) else {
                    return usage()
                }
                try d.write(c, v)
                print("ok")
            default:
                return usage()
            }
        } catch {
            fputs("error: \(error)\n", stderr)
            return 1
        }
        return 0
    }

    /// Commands that go through the monitor's USB control chip instead of the video cable.
    static func runUSB(_ args: [String]) -> Int32 {
        func hex(_ s: String) -> UInt8? { UInt8(s.replacingOccurrences(of: "0x", with: ""), radix: 16) }
        func show(_ r: [UInt8]) -> String { r.map { String(format: "%02X", $0) }.joined(separator: " ") }
        do {
            let pid = ProcessInfo.processInfo.environment["MP_PID"].flatMap { Int($0, radix: 16) } ?? RealtekBridge.product
            let bridge = try RealtekBridge.open(product: pid)
            switch args[0] {
            case "usb-get" where args.count == 2:
                guard let c = hex(args[1]) else { return usage() }
                let r = try bridge.transact([0x01, c], replyLength: 11)
                print(show(r))
            case "usb-set" where args.count == 3:
                guard let c = hex(args[1]), let v = Int(args[2]) ?? Int(args[2].replacingOccurrences(of: "0x", with: ""), radix: 16) else { return usage() }
                let r = try bridge.transact([0x03, c, UInt8((v >> 8) & 0xFF), UInt8(v & 0xFF)], replyLength: 8)
                print("sent, ack: " + show(r))
            case "usb-raw" where args.count >= 3:
                guard let n = Int(args[1]) else { return usage() }
                print(show(try bridge.transact(args.dropFirst(2).compactMap(hex), replyLength: n)))
            case "dell-usb":
                // Starts a Dell session (monitor may ask for approval), then reads the USB pairing.
                let token = UInt16.random(in: 0x1000...0xEFFF)
                let session = DellSession(transport: bridge)
                print(String(format: "Asking the monitor for a session (token %04X). Approve on the monitor if a prompt appears…", token))
                try session.start(token: token) { s in print("  waiting for approval… \(s)s"); fflush(stdout) }
                print("Session approved.")
                for up: UInt8 in 0...3 {
                    do {
                        let a = try session.usbAssociation(upstream: up)
                        print(String(format: "upstream %d -> upstream %d, inputs 0x%08X, flag 0x%02X", up, a.upstream, a.inputs, a.flag))
                    } catch { print("upstream \(up): \(error)") }
                }
            default:
                return usage()
            }
        } catch {
            fputs("error: \(error)\n", stderr)
            return 1
        }
        return 0
    }

    /// update: says whether GitHub has a newer version. update install: installs it in place.
    static func runUpdate(install: Bool) -> Int32 {
        final class Box: @unchecked Sendable { var code: Int32 = 0 }
        let done = DispatchSemaphore(value: 0)
        let box = Box()
        Task.detached {
            do {
                let r = try await UpdateEngine.latestRelease()
                let current = UpdateEngine.currentVersion
                guard UpdateEngine.isNewer(r.version, than: current) else {
                    print("Up to date (\(current); latest on GitHub is \(r.version))")
                    done.signal(); return
                }
                print("Version \(r.version) is available (you have \(current))")
                if install {
                    let v = try await UpdateEngine.install(r) { print($0) }
                    print("Installed \(v) at \(Bundle.main.bundlePath). Quit and reopen Monitor Pilot to use it.")
                }
            } catch {
                fputs("error: \(error.localizedDescription)\n", stderr)
                box.code = 1
            }
            done.signal()
        }
        done.wait()
        return box.code
    }

    static func usage() -> Int32 {
        fputs("usage: MonitorPilot caps | dump | devices | cables | ports | refresh [label] | usb-map | ethernet | warmth | version | update [install] | watch <seconds> | get <hex code> | set <hex code> <value>\n", stderr)
        return 2
    }
}
