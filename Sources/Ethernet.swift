import Foundation
import IOKit
import SystemConfiguration

/// One wired network port this Mac can see.
struct WiredPort: Identifiable {
    let id: String              // BSD name, e.g. en11
    let name: String            // friendly name from macOS, e.g. "USB 10/100/1G/2.5G LAN"
    let mac: String
    let linkUp: Bool
    let linkSpeed: Int64?       // bits per second, when the driver reports it
    let ipv4: [String]
    let fromMonitor: Bool       // the adapter sits inside the Dell's USB hub
    let usbSpeed: Int?          // USB link the adapter runs at (USBNode speed scale), nil if not USB
    let usbName: String?

    var hasRealAddress: Bool { ipv4.contains { !$0.hasPrefix("169.254.") } }
    var selfAssigned: Bool { !ipv4.isEmpty && !hasRealAddress }

    var speedText: String {
        guard linkUp else { return "No link" }
        guard let s = linkSpeed, s > 0 else { return "Connected" }
        if s >= 1_000_000_000 {
            let g = Double(s) / 1_000_000_000
            return g == g.rounded() ? "\(Int(g)) Gb/s" : String(format: "%.1f Gb/s", g)
        }
        return "\(s / 1_000_000) Mb/s"
    }

    /// The USB link caps how fast a USB network adapter can really go.
    var usbCapText: String? {
        switch usbSpeed {
        case 2?: return "USB 2 (about 300 Mb/s real speed at most)"
        case 3?: return "USB 5 Gb/s"
        case 4?: return "USB 10 Gb/s"
        case 0?, 1?: return "USB 1 (very slow)"
        default: return nil
        }
    }
}

/// How much of the monitor's USB reaches this Mac.
enum MonitorUSBLink {
    case fast       // the fast (5–10 Gb/s) half is here; the Ethernet chip lives on it
    case slowOnly   // only the USB 2 half is here
    case none

    var text: String {
        switch self {
        case .fast: return "Fast USB (5–10 Gb/s)"
        case .slowOnly: return "Slow USB only (USB 2)"
        case .none: return "Not on this Mac"
        }
    }
}

/// Facts about wired networking, read fresh each call. Nothing here changes any setting.
struct EthernetReport {
    let ports: [WiredPort]
    let primaryInterface: String?   // what macOS uses for the internet right now
    let router: String?
    let deskUSBHere: Bool           // the monitor's keyboard/mouse hub (with its control chip) is on this Mac
    let monitorUSB: MonitorUSBLink
    let thunderboltToMonitor: Bool  // a Dell shows up on this Mac's Thunderbolt / USB4 bus

    var monitorPort: WiredPort? { ports.first { $0.fromMonitor } }

    func name(of bsd: String?) -> String {
        guard let bsd else { return "nothing" }
        if let p = ports.first(where: { $0.id == bsd }) { return p.fromMonitor ? "the monitor's Ethernet (\(bsd))" : "\(p.name) (\(bsd))" }
        return Ethernet.serviceName(bsd) ?? bsd
    }

    /// Plain-language findings, most useful first.
    var findings: [String] {
        var out: [String] = []
        guard let m = monitorPort else {
            out.append(contentsOf: missingReasons)
            return out
        }
        if !m.linkUp {
            out.append("The monitor's Ethernet port is on this Mac, but no cable signal. Check the cable from the monitor to the router.")
        } else if m.selfAssigned || m.ipv4.isEmpty {
            out.append("A cable is plugged in and the link is up, but this Mac got no address from the router on it. It is not being used for the internet.")
        } else if primaryInterface == m.id {
            out.append("This Mac is using the monitor's Ethernet for the internet right now.")
        } else {
            out.append("The monitor's Ethernet works here, but macOS prefers \(name(of: primaryInterface)) for the internet.")
        }
        if !deskUSBHere {
            out.append("The keyboard and mouse hub is on the other computer, but the Ethernet stayed here. That means the monitor most likely has its Ethernet locked to this Mac.")
        }
        if m.usbSpeed == 2 {
            out.append("The monitor's network adapter runs over a USB 2 link here, so it tops out near 300 Mb/s even on a 2.5 Gb/s port.")
        }
        return out
    }

    /// Why the monitor's port is not here, from what this Mac can see.
    private var missingReasons: [String] {
        switch monitorUSB {
        case .fast:
            return ["This Mac has the monitor's fast USB, but the monitor is sending its Ethernet to another computer. Check the Ethernet option in the monitor's menu under USB."]
        case .slowOnly where thunderboltToMonitor:
            return ["This Mac is linked to the monitor by Thunderbolt, but only the slow half of the monitor's USB came up (USB 2). The monitor's Ethernet sits on the fast half, so it can't reach this Mac.",
                    "To fix: unplug the Thunderbolt cable from this Mac, wait 10 seconds, and plug it back in. If that doesn't help, turn the monitor off at the wall for 60 seconds."]
        case .slowOnly:
            return ["This Mac's link to the monitor only carries USB 2. The monitor's Ethernet needs fast USB, so it can't reach this Mac.",
                    "To fix: use a Thunderbolt 4 or USB 3 (10 Gb/s) cable straight into this Mac, not through an adapter or hub."]
        case .none:
            return ["The monitor's USB, and its Ethernet with it, is on the other computer right now. Switch the monitor to this Mac, unless the Ethernet is locked to the other one in the monitor's menu."]
        }
    }
}

enum Ethernet {
    static func report() -> EthernetReport {
        let nodes = USBMap.flatten(USBMap.scan())
        let monitorLocations = Set(nodes.filter(\.inMonitor).map(\.location))
        let deskHere = nodes.contains(where: \.isMonitorControl)
        let fastHere = nodes.contains { $0.isHub && $0.speed >= 3 && (USBMap.isMonitorFamily($0) || USBMap.isMonitorBridge($0)) }
        let link: MonitorUSBLink = fastHere ? .fast : (deskHere || !monitorLocations.isEmpty) ? .slowOnly : .none
        let tb = thunderboltToMonitor()
        let addrs = ipv4Addresses()
        var ports: [WiredPort] = []
        var iter: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOEthernetInterface"), &iter) == KERN_SUCCESS else {
            return EthernetReport(ports: [], primaryInterface: nil, router: nil, deskUSBHere: deskHere, monitorUSB: link, thunderboltToMonitor: tb)
        }
        defer { IOObjectRelease(iter) }
        while case let iface = IOIteratorNext(iter), iface != 0 {
            defer { IOObjectRelease(iface) }
            guard let bsd = prop(iface, "BSD Name") as? String, bsd.hasPrefix("en") else { continue }
            let controller = parent(of: iface)
            defer { if controller != 0 { IOObjectRelease(controller) } }
            // Wi-Fi and Apple's internal bridges are not wired ports.
            if controller != 0, IOObjectConformsTo(controller, "IO80211Controller") != 0 { continue }
            if prop(iface, "IOBuiltin") as? Bool == true, isWiFi(bsd) { continue }
            let usb = usbDevice(above: iface)
            let isUSB = usb != nil
            let name = serviceName(bsd)
            // Skip ports that are not real Ethernet: networking over Thunderbolt cables, and the
            // Mac's own USB device-mode links (AppleUSBDeviceNCM), which macOS names "Ethernet Adapter".
            guard name != nil || isUSB else { continue }
            if name?.hasPrefix("Thunderbolt") == true || hasAncestor(iface, conformingTo: "IOUSBDeviceInterface") { continue }
            let status = controller != 0 ? (prop(controller, "IOLinkStatus") as? Int ?? 0) : 0
            let speed = controller != 0 ? (prop(controller, "IOLinkSpeed") as? NSNumber)?.int64Value : nil
            let macData = controller != 0 ? prop(controller, "IOMACAddress") as? Data : nil
            ports.append(WiredPort(
                id: bsd,
                name: name ?? usb?.name ?? bsd,
                mac: macData.map { $0.map { String(format: "%02x", $0) }.joined(separator: ":") } ?? "—",
                linkUp: status & 0b11 == 0b11,
                linkSpeed: speed,
                ipv4: addrs[bsd] ?? [],
                fromMonitor: usb.map { monitorLocations.contains($0.location) || $0.looksLikeMonitorLAN } ?? false,
                usbSpeed: usb?.speed,
                usbName: usb?.name
            ))
        }
        ports.sort { ($0.fromMonitor ? 0 : 1, $0.id) < ($1.fromMonitor ? 0 : 1, $1.id) }
        let global = SCDynamicStoreCopyValue(nil, "State:/Network/Global/IPv4" as CFString) as? [String: Any]
        return EthernetReport(
            ports: ports,
            primaryInterface: global?["PrimaryInterface"] as? String,
            router: global?["Router"] as? String,
            deskUSBHere: deskHere,
            monitorUSB: ports.contains(where: \.fromMonitor) ? .fast : link,
            thunderboltToMonitor: tb
        )
    }

    /// True when a Dell device sits on this Mac's Thunderbolt / USB4 bus (Depth 0 is the Mac's own port).
    static func thunderboltToMonitor() -> Bool {
        var iter: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOThunderboltSwitch"), &iter) == KERN_SUCCESS else { return false }
        defer { IOObjectRelease(iter) }
        var found = false
        while case let sw = IOIteratorNext(iter), sw != 0 {
            defer { IOObjectRelease(sw) }
            let depth = (prop(sw, "Depth") as? NSNumber)?.intValue ?? 0
            let label = ((prop(sw, "Device Vendor Name") as? String ?? "") + " " + (prop(sw, "Device Model Name") as? String ?? "")).lowercased()
            if depth > 0 && (label.contains("dell") || label.contains("u4025")) { found = true }
        }
        return found
    }

    /// macOS's own name for an interface ("Ethernet", "USB 10/100/1G/2.5G LAN"), nil if it has no network service.
    static func serviceName(_ bsd: String) -> String? {
        guard let all = SCNetworkInterfaceCopyAll() as? [SCNetworkInterface] else { return nil }
        for i in all where SCNetworkInterfaceGetBSDName(i) as String? == bsd {
            return SCNetworkInterfaceGetLocalizedDisplayName(i) as String?
        }
        return nil
    }

    private static func isWiFi(_ bsd: String) -> Bool {
        guard let all = SCNetworkInterfaceCopyAll() as? [SCNetworkInterface] else { return false }
        return all.contains {
            SCNetworkInterfaceGetBSDName($0) as String? == bsd
                && SCNetworkInterfaceGetInterfaceType($0) as String? == kSCNetworkInterfaceTypeIEEE80211 as String
        }
    }

    private static func ipv4Addresses() -> [String: [String]] {
        var out: [String: [String]] = [:]
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return out }
        defer { freeifaddrs(head) }
        var p: UnsafeMutablePointer<ifaddrs>? = first
        while let a = p {
            defer { p = a.pointee.ifa_next }
            guard let sa = a.pointee.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET) else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(sa, socklen_t(sa.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                out[String(cString: a.pointee.ifa_name), default: []].append(String(cString: host))
            }
        }
        return out
    }

    private struct USBInfo {
        let location: UInt32
        let speed: Int
        let name: String
        let vid: Int
        let portType: Int
        let hubVid: Int?
        let hubPid: Int?

        /// The Dell's 2.5G port is a Realtek adapter wired to a built-in port (type 1) of the
        /// monitor's own Realtek USB 3 hub (0BDA:x483). It keeps that hub even when the KVM moves
        /// the keyboard and mouse away, so the control chip is not there to recognise the monitor by.
        var looksLikeMonitorLAN: Bool {
            let vendors: Set<Int> = [0x0BDA, 0x413C]
            guard vendors.contains(vid), portType == 1, let hv = hubVid, let hp = hubPid else { return false }
            return vendors.contains(hv) && (hp & 0x0FFF) == 0x483
        }
    }

    /// Walks up from the network interface to the USB device that carries it.
    private static func usbDevice(above entry: io_registry_entry_t) -> USBInfo? {
        var current = entry
        IOObjectRetain(current)
        for _ in 0..<12 {
            let up = parent(of: current)
            IOObjectRelease(current)
            guard up != 0 else { return nil }
            if IOObjectConformsTo(up, "IOUSBHostDevice") != 0 {
                defer { IOObjectRelease(up) }
                let hub = nearestUSBDevice(above: up)
                defer { if hub != 0 { IOObjectRelease(hub) } }
                return USBInfo(
                    location: (prop(up, "locationID") as? NSNumber)?.uint32Value ?? 0,
                    speed: prop(up, "Device Speed") as? Int ?? -1,
                    name: prop(up, "USB Product Name") as? String ?? "USB network adapter",
                    vid: prop(up, "idVendor") as? Int ?? 0,
                    portType: prop(up, "USBPortType") as? Int ?? 0,
                    hubVid: hub != 0 ? prop(hub, "idVendor") as? Int : nil,
                    hubPid: hub != 0 ? prop(hub, "idProduct") as? Int : nil
                )
            }
            current = up
        }
        IOObjectRelease(current)
        return nil
    }

    /// The first USB device above `entry` (its hub), retained, or 0.
    private static func nearestUSBDevice(above entry: io_registry_entry_t) -> io_registry_entry_t {
        var current = parent(of: entry)
        for _ in 0..<12 where current != 0 {
            if IOObjectConformsTo(current, "IOUSBHostDevice") != 0 { return current }
            let up = parent(of: current)
            IOObjectRelease(current)
            current = up
        }
        if current != 0 { IOObjectRelease(current) }
        return 0
    }

    private static func hasAncestor(_ entry: io_registry_entry_t, conformingTo cls: String) -> Bool {
        var current = parent(of: entry)
        for _ in 0..<12 where current != 0 {
            if IOObjectConformsTo(current, cls) != 0 { IOObjectRelease(current); return true }
            let up = parent(of: current)
            IOObjectRelease(current)
            current = up
        }
        if current != 0 { IOObjectRelease(current) }
        return false
    }

    private static func parent(of e: io_registry_entry_t) -> io_registry_entry_t {
        var p: io_registry_entry_t = 0
        return IORegistryEntryGetParentEntry(e, kIOServicePlane, &p) == KERN_SUCCESS ? p : 0
    }

    private static func prop(_ e: io_registry_entry_t, _ key: String) -> Any? {
        IORegistryEntryCreateCFProperty(e, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }
}
