import Foundation
import IOKit

/// "What Cable"-style facts about one USB link.
struct LinkInsight: Identifiable {
    let id = UUID()
    let name: String
    let depth: Int            // hubs between the Mac and the device
    let deviceSupports: String
    let linkedAt: String
    let power: String
    let verdict: String
    let ok: Bool
}

struct VideoInsight {
    let cable: String
    let mode: String
    let bandwidth: String
    let needs: String
}

enum CableInsight {
    /// Walks the USB tree and explains each link in plain words.
    static func usbLinks() -> [LinkInsight] {
        var out: [LinkInsight] = []
        var iter: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOUSBHostDevice"), &iter) == KERN_SUCCESS else { return out }
        defer { IOObjectRelease(iter) }
        var monitorHubSeenUSB3 = false
        var monitorHub: (name: String, depth: Int)?
        while case let dev = IOIteratorNext(iter), dev != 0 {
            defer { IOObjectRelease(dev) }
            let name = prop(dev, "USB Product Name") as? String ?? "USB device"
            let vendor = prop(dev, "idVendor") as? Int ?? 0
            let bcd = prop(dev, "bcdUSB") as? Int ?? 0
            let speed = prop(dev, "Device Speed") as? Int ?? -1
            let isHub = (prop(dev, "bDeviceClass") as? Int) == 9
            let depth = hubDepth(dev)
            if vendor == 0x05AC && isHub { continue }
            if Connections.monitorHubVendors.contains(vendor) && isHub {
                if speed >= 3 { monitorHubSeenUSB3 = true }
                if monitorHub == nil || depth < monitorHub!.depth { monitorHub = (name, depth) }
                continue
            }
            if Connections.monitorHubVendors.contains(vendor) && name.contains("HID") { continue }
            let supports = bcd >= 0x0320 ? "USB 3.2 (10 Gb/s+)" : bcd >= 0x0310 ? "USB 3.1 (10 Gb/s)" : bcd >= 0x0300 ? "USB 3.0 (5 Gb/s)" : bcd >= 0x0200 ? "USB 2.0" : "USB 1.1"
            let linked = speedName(speed)
            let capable3 = bcd >= 0x0300
            let slowed = capable3 && speed < 3
            let alloc = prop(dev, "UsbPowerSinkAllocation") as? Int
            out.append(LinkInsight(
                name: name, depth: depth, deviceSupports: supports, linkedAt: linked,
                power: alloc.map { "\($0) mA" } ?? "—",
                verdict: slowed ? "Running slower than it can. A cable or hub on the way is USB 2 only." :
                    "Running at full speed for this device.",
                ok: !slowed
            ))
        }
        if let hub = monitorHub {
            out.insert(LinkInsight(
                name: "Monitor upstream cable", depth: hub.depth,
                deviceSupports: "USB 3.2 Gen 2 (10 Gb/s)", linkedAt: monitorHubSeenUSB3 ? "USB 3 (5–10 Gb/s)" : "USB 2.0 (480 Mb/s)",
                power: "—",
                verdict: monitorHubSeenUSB3 ? "Good. The cable carries fast USB." :
                    "The link between the monitor and this Mac only carries USB 2. Fine for keyboard, mouse, mic and webcam, but the monitor's Ethernet can't work over it at all, and drives run slowly. On a Thunderbolt cable this usually means the fast part didn't start: unplug the cable from this Mac for 10 seconds and plug it back in. Otherwise use a Thunderbolt 4 or USB 3 (10 Gb/s) cable.",
                ok: monitorHubSeenUSB3
            ), at: 0)
        }
        return out.sorted { ($0.ok ? 1 : 0, $0.depth) < ($1.ok ? 1 : 0, $1.depth) }
    }

    /// Works out how much bandwidth the video signal needs, and what cable that takes.
    static func video(inputName: String, width: Int, height: Int, hz: Double) -> VideoInsight {
        let gbps = Double(width * height) * hz * 30 * 1.1 / 1e9 // 10-bit color, ~10% blanking
        let needs: String
        if inputName.contains("HDMI") {
            needs = gbps > 14.4 ? "HDMI 2.1 with an Ultra High Speed (48 Gb/s) cable. The monitor likely uses compression (DSC) here." : "HDMI 2.0 Premium High Speed cable is enough."
        } else if inputName.contains("Thunderbolt") || inputName.contains("USB-C") {
            needs = "Thunderbolt 4 / USB4 cable (40 Gb/s). Also carries USB and charging in one cable."
        } else {
            needs = gbps > 25.9 ? "DisplayPort 2.1 (UHBR) or DSC over DP 1.4." : "DisplayPort 1.4 cable."
        }
        return VideoInsight(
            cable: inputName,
            mode: "\(width) × \(height) at \(Int(hz.rounded())) Hz",
            bandwidth: String(format: "about %.0f Gb/s uncompressed", gbps),
            needs: needs
        )
    }

    private static func prop(_ e: io_registry_entry_t, _ key: String) -> Any? {
        IORegistryEntryCreateCFProperty(e, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }

    private static func hubDepth(_ dev: io_registry_entry_t) -> Int {
        var depth = 0
        var current = dev
        IOObjectRetain(current)
        defer { IOObjectRelease(current) }
        for _ in 0..<12 {
            var parent: io_registry_entry_t = 0
            guard IORegistryEntryGetParentEntry(current, kIOServicePlane, &parent) == KERN_SUCCESS else { break }
            IOObjectRelease(current)
            current = parent
            // Only count real hub devices, not the driver and port objects stacked under them.
            if IOObjectConformsTo(current, "IOUSBHostDevice") != 0,
               (prop(current, "bDeviceClass") as? Int) == 9, (prop(current, "idVendor") as? Int) != 0x05AC { depth += 1 }
        }
        return depth
    }

    private static func speedName(_ s: Int) -> String {
        switch s {
        case 0: return "1.5 Mb/s (USB 1 low)"
        case 1: return "12 Mb/s (USB 1)"
        case 2: return "480 Mb/s (USB 2)"
        case 3: return "5 Gb/s (USB 3)"
        case 4: return "10 Gb/s (USB 3.2)"
        case 5: return "20 Gb/s"
        default: return "?"
        }
    }
}

/// Watches USB plug and unplug events so drops show up in the log.
final class HotplugWatcher {
    private var port: IONotificationPortRef?
    private var added: io_iterator_t = 0
    private var removed: io_iterator_t = 0
    var onEvent: ((Bool, String) -> Void)?

    func start() {
        port = IONotificationPortCreate(kIOMainPortDefault)
        guard let port else { return }
        CFRunLoopAddSource(CFRunLoopGetMain(), IONotificationPortGetRunLoopSource(port).takeUnretainedValue(), .commonModes)
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        IOServiceAddMatchingNotification(port, kIOFirstMatchNotification, IOServiceMatching("IOUSBHostDevice"), { ctx, it in
            Unmanaged<HotplugWatcher>.fromOpaque(ctx!).takeUnretainedValue().drain(it, true)
        }, ctx, &added)
        IOServiceAddMatchingNotification(port, kIOTerminatedNotification, IOServiceMatching("IOUSBHostDevice"), { ctx, it in
            Unmanaged<HotplugWatcher>.fromOpaque(ctx!).takeUnretainedValue().drain(it, false)
        }, ctx, &removed)
        // Arm both iterators without reporting devices that were already there.
        drain(added, nil)
        drain(removed, nil)
    }

    private func drain(_ it: io_iterator_t, _ plugged: Bool?) {
        while case let dev = IOIteratorNext(it), dev != 0 {
            defer { IOObjectRelease(dev) }
            guard let plugged else { continue }
            let name = IORegistryEntryCreateCFProperty(dev, "USB Product Name" as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? String ?? "USB device"
            if name.contains("Hub") || name.contains("HID") { continue }
            onEvent?(plugged, name)
        }
    }
}
