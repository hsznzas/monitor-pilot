import Foundation
import IOKit
import CoreAudio

/// One USB device as macOS sees it, with the hubs above it already resolved.
struct USBNode: Identifiable {
    let id: UInt64              // registry entry id; a reconnect gets a new one
    let name: String
    let maker: String
    let vid: Int
    let pid: Int
    let location: UInt32
    let speed: Int              // 0 low, 1 full (12 Mb/s), 2 high (480), 3 5 Gb/s, 4 10 Gb/s+, -1 unknown
    let portType: Int           // 1 = built-in port inside a hub (not a socket you can plug into)
    let isHub: Bool
    let singleLaneHub: Bool     // hub with one shared translator (bDeviceProtocol 1)
    let interfaceClasses: Set<Int>
    var children: [USBNode]
    var depth = 0               // how many hubs sit between this and the Mac
    var inMonitor = false

    var isAudio: Bool { interfaceClasses.contains(1) }
    var isCamera: Bool { interfaceClasses.contains(14) }
    var isSlow: Bool { speed == 0 || speed == 1 }
    var isReceiver: Bool {
        // Names only: a guess. Kept narrow so wired mics and Bluetooth adapters don't match.
        let n = " " + (name + " " + maker).lowercased() + " "
        let words = ["receiver", "wireless", " rx ", "unifying", "2.4g", "boya mini", "dji mic", "lark", "hollyland"]
        return words.contains { n.contains($0) }
    }
    var isMonitorControl: Bool { vid == 0x0bda && (pid == 0x1100 || pid == 0x1101) }

    var speedText: String {
        switch speed {
        case 0: return "1.5 Mb/s"
        case 1: return "12 Mb/s"
        case 2: return "480 Mb/s"
        case 3: return "5 Gb/s"
        case 4...: return "10 Gb/s"
        default: return "speed unknown"
        }
    }

    var kind: String {
        if isHub { return inMonitor ? "hub inside your monitor" : (singleLaneHub ? "hub (one shared lane)" : "hub") }
        if isMonitorControl { return "monitor's own control chip" }
        if isReceiver && isAudio { return "wireless mic receiver" }
        if isReceiver { return "wireless receiver" }
        if isCamera { return "camera" }
        if isAudio { return "sound device" }
        if name.lowercased().contains("keyboard") { return "keyboard" }
        if interfaceClasses.contains(3) { return "input device" }
        if interfaceClasses.contains(8) { return "storage" }
        return "device"
    }

    /// Every device below this one, hubs left out.
    var devices: [USBNode] { children.flatMap { $0.isHub ? $0.devices : [$0] } }
    var hasDevices: Bool { !devices.isEmpty }
    var key: String { "\(name) @ \(String(format: "%08x", location))" }
}

struct USBFinding: Identifiable {
    var id: String { title }
    let title: String
    let detail: String
    let measured: Bool          // true: read straight from macOS. false: a likely cause, not proven
    let warn: Bool
}

struct USBEvent: Codable, Identifiable {
    var id = UUID()
    let at: Date
    let arrived: Bool
    let name: String
    let location: UInt32
}

enum USBMap {
    // MARK: Reading the tree

    static func scan() -> [USBNode] {
        let root = IORegistryGetRootEntry(kIOMainPortDefault)
        defer { IOObjectRelease(root) }
        var roots: [USBNode] = []
        // Top level of the USB plane is the Mac's own controllers; their children are the ports.
        for controller in children(of: root, plane: kIOUSBPlane) {
            for dev in children(of: controller, plane: kIOUSBPlane) {
                if let n = node(dev) { roots.append(n) }
                IOObjectRelease(dev)
            }
            IOObjectRelease(controller)
        }
        // The Dell's built-in hub is a Realtek 0bda:x483 pair (a fast and a slow half) on one
        // Mac port, with the monitor's control chip on the slow half.
        // Over Thunderbolt the Dell adds a Fresco Logic hub (1d5c) above that pair.
        let monitorBuses = Set(roots.filter { isMonitorTop($0) && containsMonitorChip($0) }.map { $0.location >> 24 })
        return roots.map { finish($0, depth: 0, monitor: isMonitorTop($0) && monitorBuses.contains($0.location >> 24)) }
            .sorted { $0.location < $1.location }
    }

    private static func isMonitorTop(_ n: USBNode) -> Bool {
        isMonitorFamily(n) || (isMonitorBridge(n) && n.children.contains { isMonitorFamily($0) })
    }

    /// The Fresco Logic hub the Dell puts on its Thunderbolt side.
    static func isMonitorBridge(_ n: USBNode) -> Bool { n.isHub && n.vid == 0x1d5c }

    private static func containsMonitorChip(_ n: USBNode) -> Bool {
        n.isMonitorControl || n.children.contains { containsMonitorChip($0) }
    }

    static func isMonitorFamily(_ n: USBNode) -> Bool {
        n.isHub && n.vid == 0x0bda && (n.pid & 0x0fff) == 0x0483
    }

    /// Below the top, only built-in (non-socket) Realtek hubs count as part of the monitor, so
    /// an extra hub plugged into the monitor is never mistaken for it.
    private static func finish(_ n: USBNode, depth: Int, monitor: Bool) -> USBNode {
        var out = n
        out.depth = depth
        out.inMonitor = monitor
        out.children = n.children.map {
            finish($0, depth: n.isHub ? depth + 1 : depth,
                   monitor: monitor && isMonitorFamily($0) && ($0.portType == 1 || isMonitorBridge(n)))
        }.sorted { $0.location < $1.location }
        return out
    }

    private static func node(_ e: io_registry_entry_t) -> USBNode? {
        func num(_ k: String) -> Int { (prop(e, k) as? NSNumber)?.intValue ?? -1 }
        let cls = num("bDeviceClass")
        var id: UInt64 = 0
        IORegistryEntryGetRegistryEntryID(e, &id)
        let kids = children(of: e, plane: kIOUSBPlane).compactMap { c -> USBNode? in
            defer { IOObjectRelease(c) }
            return node(c)
        }
        return USBNode(
            id: id,
            name: prop(e, "USB Product Name") as? String ?? prop(e, "kUSBProductString") as? String ?? "USB device",
            maker: prop(e, "USB Vendor Name") as? String ?? "",
            vid: num("idVendor"), pid: num("idProduct"),
            location: UInt32(truncatingIfNeeded: num("locationID")),
            speed: num("Device Speed"),
            portType: num("USBPortType"),
            isHub: cls == 9,
            singleLaneHub: cls == 9 && num("bDeviceProtocol") == 1,
            interfaceClasses: interfaceClasses(e),
            children: kids)
    }

    private static func interfaceClasses(_ e: io_registry_entry_t) -> Set<Int> {
        var out = Set<Int>()
        func walk(_ x: io_registry_entry_t, _ level: Int) {
            for c in children(of: x, plane: kIOServicePlane) {
                if let v = prop(c, "bInterfaceClass") as? NSNumber { out.insert(v.intValue) }
                if level < 2 { walk(c, level + 1) }
                IOObjectRelease(c)
            }
        }
        walk(e, 0)
        return out
    }

    private static func children(of e: io_registry_entry_t, plane: String) -> [io_registry_entry_t] {
        var it: io_iterator_t = 0
        guard IORegistryEntryGetChildIterator(e, plane, &it) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(it) }
        var out: [io_registry_entry_t] = []
        while case let c = IOIteratorNext(it), c != 0 { out.append(c) }
        return out
    }

    private static func prop(_ e: io_registry_entry_t, _ key: String) -> Any? {
        IORegistryEntryCreateCFProperty(e, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }

    // MARK: Bluetooth input devices

    /// Keyboards and mice that are connected over Bluetooth right now, read from the HID
    /// registry (no Bluetooth permission needed).
    static func bluetoothInputs() -> [String] {
        var it: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOHIDDevice"), &it) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(it) }
        var names = Set<String>()
        while case let s = IOIteratorNext(it), s != 0 {
            defer { IOObjectRelease(s) }
            guard let t = prop(s, "Transport") as? String, t.lowercased().contains("bluetooth"),
                  let p = prop(s, "Product") as? String, !p.isEmpty else { continue }
            names.insert(p)
        }
        return names.sorted()
    }

    // MARK: Microphone

    struct Mic: Identifiable, Equatable { let id: AudioDeviceID; let name: String }

    static func defaultMic() -> Mic? {
        var dev = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &dev) == noErr,
              dev != 0 else { return nil }
        return Mic(id: dev, name: deviceName(dev))
    }

    static func mics() -> [Mic] {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        let sys = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(sys, &addr, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(sys, &addr, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.filter(hasInput).map { Mic(id: $0, name: deviceName($0)) }
    }

    /// Makes this the Mac's microphone. Only called when the user presses the button.
    @discardableResult
    static func setDefaultMic(_ id: AudioDeviceID) -> Bool {
        var dev = id
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        return AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil,
                                          UInt32(MemoryLayout<AudioDeviceID>.size), &dev) == noErr
    }

    private static func hasInput(_ id: AudioDeviceID) -> Bool {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreamConfiguration,
                                              mScope: kAudioDevicePropertyScopeInput,
                                              mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &addr, 0, nil, &size) == noErr, size > 0 else { return false }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, raw) == noErr else { return false }
        let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return list.contains { $0.mNumberChannels > 0 }
    }

    private static func deviceName(_ id: AudioDeviceID) -> String {
        var name: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        var addr = AudioObjectPropertyAddress(mSelector: kAudioObjectPropertyName,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &name) == noErr, let n = name else { return "Unknown" }
        return n.takeRetainedValue() as String
    }

    // MARK: What it means

    static func findings(tree: [USBNode], bluetooth: [String], mic: Mic?, events: [USBEvent]) -> [USBFinding] {
        var out: [USBFinding] = []
        let all = flatten(tree)
        let devices = all.filter { !$0.isHub && !$0.isMonitorControl }

        // 1. Small hubs where several slow devices share one translator.
        for hub in all where hub.isHub && hub.singleLaneHub && !hub.inMonitor {
            let slow = hub.children.filter { !$0.isHub && $0.isSlow }
            let audio = slow.filter(\.isAudio)
            guard audio.count >= 2 || slow.count >= 3 else { continue }
            let names = slow.map(\.name).joined(separator: ", ")
            var detail = "\(slow.count) devices share one 12 Mb/s lane inside this hub: \(names). This kind of hub has only one translator for slow devices, so they take turns."
            if audio.count >= 2 {
                detail += " \(audio.count) of them carry sound (\(audio.map(\.name).joined(separator: ", "))). Sound has to arrive on time, so it is the first thing to break up when the lane is busy."
            }
            out.append(USBFinding(title: "Likely cause: crowded hub (devices sit behind \(hub.depth + 1) hubs)", detail: detail, measured: false, warn: true))
        }

        // 2. Radios sitting next to each other.
        let receivers = devices.filter(\.isReceiver)
        let crowdedHubs = Dictionary(grouping: receivers.filter { parent(of: $0, in: tree) != nil }) {
            parent(of: $0, in: tree)?.id ?? 0
        }.filter { $0.value.count >= 2 }
        for (_, group) in crowdedHubs {
            out.append(USBFinding(
                title: "Likely cause: wireless receivers side by side",
                detail: "\(group.map(\.name).joined(separator: " and ")) are plugged in next to each other. They share the same 2.4 GHz air, and USB 3 ports and the monitor give off noise in that same band. A short USB extension that puts each receiver out in the open, near where you sit, usually fixes dropouts.",
                measured: false, warn: true))
        }

        // 3. Logitech receiver plugged in, Logitech device on Bluetooth instead.
        let logiReceiver = devices.contains { $0.vid == 0x046d && $0.isReceiver }
        let btLogi = bluetooth.filter { $0.lowercased().hasPrefix("mx ") || $0.lowercased().contains("logi") }
        if logiReceiver, !btLogi.isEmpty {
            out.append(USBFinding(
                title: "On Bluetooth, not the receiver: \(btLogi.joined(separator: ", "))",
                detail: "macOS shows \(btLogi.joined(separator: ", ")) connected over Bluetooth right now, even though a Logitech receiver is plugged in. If you meant it to use the receiver, press the channel button underneath to switch to the receiver's channel. Bluetooth from across the desk lags more easily.",
                measured: true, warn: true))
        }

        // 4. Which microphone macOS is actually using.
        if let mic {
            func same(_ a: String, _ b: String) -> Bool {
                let x = a.lowercased(), y = b.lowercased()
                return x.contains(y) || y.contains(x)
            }
            let micReceivers = devices.filter { $0.isReceiver && $0.isAudio }
            // Only speak up when we can find the receiver in the Mac's mic list by name,
            // so a naming difference never reads as "wrong mic".
            let usable = micReceivers.filter { r in mics().contains { same($0.name, r.name) } }
            if !usable.isEmpty, !usable.contains(where: { same(mic.name, $0.name) }), let r = usable.first {
                out.append(USBFinding(
                    title: "macOS is using \(mic.name) as your mic",
                    detail: "Your \(r.name) receiver is plugged in, but macOS picked \(mic.name) as the microphone. This often changes by itself after everything is unplugged and plugged back in.",
                    measured: true, warn: true))
            } else {
                out.append(USBFinding(title: "Mic in use: \(mic.name)", detail: "This is the microphone macOS gives to apps right now.", measured: true, warn: false))
            }
        }

        // 5. Real USB drops seen while the app was running. Many devices leaving together is
        //    the monitor switching computers (or the Mac sleeping), not a fault.
        let recent = events.filter { $0.at > Date().addingTimeInterval(-86_400) }
        let lone = recent.filter { !$0.arrived && !isGroupEvent($0, in: recent) }
        let switches = switchCount(recent)
        if switches > 0 {
            out.append(USBFinding(
                title: "Monitor switched away and back: \(switches) time\(switches == 1 ? "" : "s") today",
                detail: "Each time the Dell switches to the other computer, every device on its hub leaves this Mac and comes back later. These are normal and are not counted as drops.",
                measured: true, warn: false))
        }
        if !lone.isEmpty {
            let names = Set(lone.map(\.name)).sorted().joined(separator: ", ")
            out.append(USBFinding(
                title: "Devices that dropped on their own today: \(lone.count)",
                detail: "These left USB by themselves, not as part of a switch: \(names). Unplugging something by hand also counts. A drop at the exact moment the mic cut out points at the hub, its power, or a loose cable, not the radio.",
                measured: true, warn: true))
        }
        return out
    }

    /// True when at least three devices left (or arrived) within 3 seconds of this one.
    static func isGroupEvent(_ e: USBEvent, in all: [USBEvent]) -> Bool {
        all.filter { $0.arrived == e.arrived && abs($0.at.timeIntervalSince(e.at)) <= 3 }.count >= 3
    }

    /// Bursts of three or more devices leaving together, counted once each.
    static func switchCount(_ all: [USBEvent]) -> Int {
        let leaves = all.filter { !$0.arrived && isGroupEvent($0, in: all) }.map(\.at).sorted()
        var count = 0
        var last: Date?
        for t in leaves where last == nil || t.timeIntervalSince(last!) > 3 { count += 1; last = t }
        return count
    }

    static func flatten(_ nodes: [USBNode]) -> [USBNode] { nodes.flatMap { [$0] + flatten($0.children) } }

    static func parent(of n: USBNode, in nodes: [USBNode]) -> USBNode? {
        for x in nodes {
            if x.children.contains(where: { $0.id == n.id }) { return x }
            if let p = parent(of: n, in: x.children) { return p }
        }
        return nil
    }

    // MARK: Remembered layout

    private static let layoutKey = "usbLayout"
    private static let layoutDateKey = "usbLayoutDate"

    static func savedLayout() -> (keys: [String], at: Date)? {
        guard let k = UserDefaults.standard.stringArray(forKey: layoutKey),
              let d = UserDefaults.standard.object(forKey: layoutDateKey) as? Date else { return nil }
        return (k, d)
    }

    static func saveLayout(_ tree: [USBNode]) {
        let keys = flatten(tree).filter { !$0.isHub }.map(\.key)
        UserDefaults.standard.set(keys, forKey: layoutKey)
        UserDefaults.standard.set(Date(), forKey: layoutDateKey)
    }

    /// Devices that appeared, vanished or moved to another port since the layout was saved.
    static func changes(_ tree: [USBNode]) -> [String] {
        guard let saved = savedLayout() else { return [] }
        let now = flatten(tree).filter { !$0.isHub }.map(\.key)
        func name(_ k: String) -> String { k.components(separatedBy: " @ ").first ?? k }
        let added = Set(now).subtracting(saved.keys)
        let gone = Set(saved.keys).subtracting(now)
        var out: [String] = []
        var handled = Set<String>()
        // A name that left one port and arrived at another, once each, has moved.
        for k in added.sorted() {
            let n = name(k)
            let fromGone = gone.filter { name($0) == n }
            if fromGone.count == 1, added.filter({ name($0) == n }).count == 1 {
                out.append("\(n) moved to a different port")
                handled.insert(k); handled.formUnion(fromGone)
            }
        }
        for k in added.sorted() where !handled.contains(k) { out.append("\(name(k)) is new on a port") }
        for k in gone.sorted() where !handled.contains(k) { out.append("\(name(k)) is gone from a port") }
        return out
    }

    // MARK: Report for the command line

    static func report() -> String {
        let tree = scan()
        var lines: [String] = []
        func walk(_ n: USBNode, _ indent: Int) {
            guard !n.isHub || n.hasDevices else { return }
            let pad = String(repeating: "  ", count: indent)
            lines.append("\(pad)\(n.isHub ? "▸ " : "• ")\(n.name)  [\(n.kind), \(n.speedText)]")
            n.children.forEach { walk($0, indent + 1) }
        }
        lines.append("USB map")
        tree.forEach { walk($0, 1) }
        let bt = bluetoothInputs()
        lines.append("Bluetooth input: " + (bt.isEmpty ? "none" : bt.joined(separator: ", ")))
        let mic = defaultMic()
        lines.append("Mic in use: " + (mic?.name ?? "unknown"))
        lines.append("")
        let ev = USBWatch.shared.history()
        if !ev.isEmpty {
            lines.append("Recent USB events:")
            for e in ev.prefix(15) {
                let tag = isGroupEvent(e, in: ev) ? "  (monitor switch)" : ""
                lines.append("  \(e.at.formatted(date: .omitted, time: .standard))  \(e.arrived ? "came back" : "left     ")  \(e.name)\(tag)")
            }
            lines.append("")
        }
        for f in findings(tree: tree, bluetooth: bt, mic: mic, events: ev) {
            lines.append("\(f.warn ? "!" : "-") \(f.title)  (\(f.measured ? "measured" : "likely, not proven"))")
            lines.append("  \(f.detail)")
        }
        let ch = changes(tree)
        if !ch.isEmpty { lines.append(""); lines.append("Since the saved layout:"); ch.forEach { lines.append("  \($0)") } }
        return lines.joined(separator: "\n")
    }
}

/// Records every USB device that arrives or leaves while Monitor Pilot runs, so a mid-call
/// mic dropout can be matched to a real USB disconnect (or shown to be the radio instead).
final class USBWatch {
    static let shared = USBWatch()
    private static let key = "usbEvents"
    private var port: IONotificationPortRef?
    private var added: io_iterator_t = 0
    private var removed: io_iterator_t = 0
    private(set) var started = false
    static let changed = Notification.Name("mpUSBChanged")

    func start() {
        guard !started else { return }
        started = true
        port = IONotificationPortCreate(kIOMainPortDefault)
        guard let port else { return }
        // Common modes, so events are stamped on time even while a menu is open.
        CFRunLoopAddSource(CFRunLoopGetMain(), IONotificationPortGetRunLoopSource(port).takeUnretainedValue(), .commonModes)
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        IOServiceAddMatchingNotification(port, kIOFirstMatchNotification, IOServiceMatching("IOUSBHostDevice"), { ctx, it in
            Unmanaged<USBWatch>.fromOpaque(ctx!).takeUnretainedValue().drain(it, true)
        }, ctx, &added)
        IOServiceAddMatchingNotification(port, kIOTerminatedNotification, IOServiceMatching("IOUSBHostDevice"), { ctx, it in
            Unmanaged<USBWatch>.fromOpaque(ctx!).takeUnretainedValue().drain(it, false)
        }, ctx, &removed)
        drain(added, nil)       // arm without logging what was already plugged in
        drain(removed, nil)
    }

    private func drain(_ it: io_iterator_t, _ arrived: Bool?) {
        var changed = false
        while case let dev = IOIteratorNext(it), dev != 0 {
            defer { IOObjectRelease(dev) }
            guard let arrived else { continue }
            let cls = (IORegistryEntryCreateCFProperty(dev, "bDeviceClass" as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? NSNumber)?.intValue
            if cls == 9 { continue }    // hubs come and go with the devices under them
            let name = IORegistryEntryCreateCFProperty(dev, "USB Product Name" as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? String ?? "USB device"
            let loc = (IORegistryEntryCreateCFProperty(dev, "locationID" as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? NSNumber)?.uint32Value ?? 0
            record(USBEvent(at: Date(), arrived: arrived, name: name, location: loc))
            changed = true
        }
        // Wait for drivers and sound devices to settle before anyone re-reads the tree.
        if changed {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                NotificationCenter.default.post(name: USBWatch.changed, object: nil)
            }
        }
    }

    private func record(_ e: USBEvent) {
        var all = history()
        all.insert(e, at: 0)
        if all.count > 200 { all = Array(all.prefix(200)) }
        if let data = try? JSONEncoder().encode(all) { UserDefaults.standard.set(data, forKey: Self.key) }
    }

    func history() -> [USBEvent] {
        guard let data = UserDefaults.standard.data(forKey: Self.key),
              let all = try? JSONDecoder().decode([USBEvent].self, from: data) else { return [] }
        return all
    }

    func clear() { UserDefaults.standard.removeObject(forKey: Self.key) }
}
