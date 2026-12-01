import AVFoundation
import CoreAudio
import Foundation
import IOKit

/// A device the Mac can see, and whether it sits behind the monitor's USB hub.
struct ConnectedDevice: Identifiable {
    let id: String        // stable key: vendor:product:serial (or location)
    let kind: String      // USB, Hub, Audio, Camera
    let name: String
    let maker: String
    let vidpid: String
    let linked: String    // speed it is running at
    let supports: String  // best speed the device can do
    let fullSpeed: Bool   // false when a cable or hub slows it down
    let viaMonitor: Bool

    var detail: String { "\(maker) · \(vidpid) · \(linked)" }
}

/// A port where something is wrong even though no device shows up.
struct PortProblem: Identifiable {
    let id: String
    let title: String
    let explanation: String
    let neighbors: [String]  // working devices on the same hub, to help find the port
}

enum Connections {
    static let dellVendor = 0x413C
    /// Dell monitors use Realtek hub chips (0BDA:5483) with Realtek HID control endpoints.
    /// Over Thunderbolt the U4025QW adds a Fresco Logic hub (1D5C) in front of them.
    static let monitorHubVendors: Set<Int> = [0x413C, 0x0BDA, 0x1D5C]

    /// Every USB device except the monitor's own internal hubs and control chips.
    static func usbDevices() -> [ConnectedDevice] {
        var out: [ConnectedDevice] = []
        var iter: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOUSBHostDevice"), &iter) == KERN_SUCCESS else {
            return out
        }
        defer { IOObjectRelease(iter) }
        while case let dev = IOIteratorNext(iter), dev != 0 {
            defer { IOObjectRelease(dev) }
            let name = prop(dev, "USB Product Name") as? String ?? "USB device"
            let vendor = prop(dev, "idVendor") as? Int ?? 0
            let product = prop(dev, "idProduct") as? Int ?? 0
            let isHub = (prop(dev, "bDeviceClass") as? Int) == 9
            if vendor == 0x05AC && isHub { continue } // Mac's own root hubs
            if monitorHubVendors.contains(vendor) && (isHub || name.contains("HID")) { continue } // monitor internals
            let maker = prop(dev, "USB Vendor Name") as? String ?? String(format: "vendor 0x%04X", vendor)
            let serial = prop(dev, "kUSBSerialNumberString") as? String
            let location = prop(dev, "locationID") as? Int ?? 0
            let bcd = prop(dev, "bcdUSB") as? Int ?? 0
            let speedCode = prop(dev, "Device Speed") as? Int ?? -1
            out.append(ConnectedDevice(
                id: String(format: "%04X:%04X:", vendor, product) + (serial ?? String(format: "loc%08X", location)),
                kind: isHub ? "Hub" : "USB", name: name, maker: maker,
                vidpid: String(format: "%04X:%04X", vendor, product),
                linked: speed(speedCode), supports: supportsName(bcd),
                fullSpeed: !(bcd >= 0x0300 && speedCode < 3),
                viaMonitor: hasMonitorParent(dev)
            ))
        }
        return mergeHubHalves(out).sorted { $0.name < $1.name }
    }

    /// A USB 3 hub shows up twice (its USB 2 and USB 3 halves). Keep only the faster half.
    private static func mergeHubHalves(_ list: [ConnectedDevice]) -> [ConnectedDevice] {
        let hubs = list.filter { $0.kind == "Hub" }
        let drop = Set(hubs.filter { h in
            hubs.contains { $0.id != h.id && $0.maker == h.maker && $0.viaMonitor == h.viaMonitor && $0.name > h.name }
        }.map(\.id))
        return list.filter { !drop.contains($0.id) }
    }

    /// Ports under the monitor where a device is attached but macOS could not start it,
    /// or where the port shut off for drawing too much power.
    /// Bits from IOUSBHostFamilyDefinitions.h: speed 8-10, enabled 12, overcurrent 14.
    static func portProblems() -> [PortProblem] {
        var out: [PortProblem] = []
        var iter: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleUSBHostPort"), &iter) == KERN_SUCCESS else { return out }
        defer { IOObjectRelease(iter) }
        while case let port = IOIteratorNext(iter), port != 0 {
            defer { IOObjectRelease(port) }
            guard let status = prop(port, "port-status") as? Int, hasMonitorParent(port) else { continue }
            let attached = (status >> 8) & 0x7
            let enabled = status & (1 << 12) != 0
            let overcurrent = status & (1 << 14) != 0
            let resetting = status & (1 << 11) != 0
            var loc = [CChar](repeating: 0, count: 128)
            IORegistryEntryGetLocationInPlane(port, kIOServicePlane, &loc)
            let id = String(cString: loc)
            if overcurrent {
                out.append(PortProblem(id: id, title: "A monitor port shut off its power",
                                       explanation: "A device on this port drew more power than the port can give. Unplug it, then use a powered hub or plug it straight into the Mac.",
                                       neighbors: neighbors(of: port)))
            } else if attached != 0 && !enabled && !resetting {
                out.append(PortProblem(id: id, title: "A device is plugged in but not working",
                                       explanation: "macOS can tell a \(attachedName(attached)) device is plugged in, but it never finished starting, so it can't be used.",
                                       neighbors: neighbors(of: port)))
            }
        }
        return out
    }

    /// Names of working devices plugged into the same hub as this port.
    private static func neighbors(of port: io_registry_entry_t) -> [String] {
        var hub: io_registry_entry_t = 0
        guard IORegistryEntryGetParentEntry(port, kIOServicePlane, &hub) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(hub) }
        var names: [String] = []
        var ports: io_iterator_t = 0
        guard IORegistryEntryGetChildIterator(hub, kIOServicePlane, &ports) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(ports) }
        while case let p = IOIteratorNext(ports), p != 0 {
            defer { IOObjectRelease(p) }
            var kids: io_iterator_t = 0
            guard IORegistryEntryGetChildIterator(p, kIOServicePlane, &kids) == KERN_SUCCESS else { continue }
            while case let k = IOIteratorNext(kids), k != 0 {
                defer { IOObjectRelease(k) }
                let vendor = prop(k, "idVendor") as? Int ?? 0
                if IOObjectConformsTo(k, "IOUSBHostDevice") != 0, !monitorHubVendors.contains(vendor),
                   let n = prop(k, "USB Product Name") as? String { names.append(n) }
            }
            IOObjectRelease(kids)
        }
        return names
    }

    private static func attachedName(_ s: Int) -> String {
        switch s {
        case 1: return "12 Mb/s (keyboard- or mic-class)"
        case 2: return "1.5 Mb/s (basic)"
        case 3: return "USB 2 (480 Mb/s)"
        case 4, 5, 6: return "USB 3"
        default: return "USB"
        }
    }

    private static func supportsName(_ bcd: Int) -> String {
        bcd >= 0x0320 ? "USB 3.2" : bcd >= 0x0310 ? "USB 3.1" : bcd >= 0x0300 ? "USB 3.0" : bcd >= 0x0200 ? "USB 2.0" : "USB 1.1"
    }

    /// Audio outputs and cameras that belong to the monitor (matched by model name).
    static func monitorAV(model: String?) -> [ConnectedDevice] {
        guard let model, !model.isEmpty else { return [] }
        var out: [ConnectedDevice] = []
        for name in audioDeviceNames() where name.localizedCaseInsensitiveContains(model) || name.localizedCaseInsensitiveContains("DELL") {
            out.append(ConnectedDevice(id: "audio:" + name, kind: "Audio", name: name, maker: "Sound over the video cable",
                                       vidpid: "", linked: "", supports: "", fullSpeed: true, viaMonitor: true))
        }
        let cams = AVCaptureDevice.DiscoverySession(deviceTypes: [.external, .builtInWideAngleCamera], mediaType: .video, position: .unspecified).devices
        for c in cams where c.manufacturer.localizedCaseInsensitiveContains("Dell") || c.localizedName.localizedCaseInsensitiveContains("Dell") {
            out.append(ConnectedDevice(id: "cam:" + c.uniqueID, kind: "Camera", name: c.localizedName, maker: c.manufacturer,
                                       vidpid: "", linked: "", supports: "", fullSpeed: true, viaMonitor: true))
        }
        return out
    }

    private static func prop(_ e: io_registry_entry_t, _ key: String) -> Any? {
        IORegistryEntryCreateCFProperty(e, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }

    static func hasMonitorParent(_ dev: io_registry_entry_t) -> Bool {
        var current = dev
        IOObjectRetain(current)
        defer { IOObjectRelease(current) }
        for _ in 0..<12 {
            var parent: io_registry_entry_t = 0
            guard IORegistryEntryGetParentEntry(current, kIOServicePlane, &parent) == KERN_SUCCESS else { return false }
            IOObjectRelease(current)
            current = parent
            if let v = prop(current, "idVendor") as? Int, monitorHubVendors.contains(v) { return true }
        }
        return false
    }

    private static func speed(_ s: Int?) -> String {
        switch s {
        case 0: return "1.5 Mb/s"
        case 1: return "12 Mb/s"
        case 2: return "480 Mb/s"
        case 3: return "5 Gb/s"
        case 4: return "10 Gb/s"
        case 5: return "20 Gb/s"
        default: return "speed ?"
        }
    }

    private static func audioDeviceNames() -> [String] {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.compactMap { id in
            var nameAddr = AudioObjectPropertyAddress(mSelector: kAudioObjectPropertyName, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
            var name: Unmanaged<CFString>?
            var sz = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
            guard AudioObjectGetPropertyData(id, &nameAddr, 0, nil, &sz, &name) == noErr else { return nil }
            return name?.takeRetainedValue() as String?
        }
    }
}
