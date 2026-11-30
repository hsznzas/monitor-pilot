import Foundation

/// How safe a code is to change from the UI.
enum VCPKind {
    case slider      // continuous 0...max
    case choice      // pick from listed values
    case readOnly    // info only
    case action      // one-shot command (reset etc.)
    case unknown     // vendor private, read-only in UI
}

struct VCPInfo {
    let name: String
    let kind: VCPKind
    let source: String // "MCCS 2.1" or "Dell (from DDPM)"
    var values: [Int: String] = [:]
}

/// Names for VCP codes. MCCS codes come from the VESA standard.
/// Dell codes were mapped from strings inside DDPM 2.3 and live testing.
enum VCPCatalog {
    static let inputs: [Int: String] = [
        0x01: "VGA 1", 0x03: "DVI 1", 0x0F: "DisplayPort 1", 0x10: "DisplayPort 2",
        0x11: "HDMI 1", 0x12: "HDMI 2", 0x13: "USB-C 2", 0x19: "Thunderbolt", 0x1B: "USB-C",
    ]

    static let colorTemp: [Int: String] = [
        0x01: "sRGB", 0x02: "Native", 0x03: "4000K", 0x04: "5000K", 0x05: "6500K",
        0x06: "7500K", 0x07: "8200K", 0x08: "9300K", 0x09: "10000K", 0x0A: "11500K",
        0x0B: "User 1", 0x0C: "User 2", 0x0D: "User 3",
    ]

    static let power: [Int: String] = [0x01: "On", 0x02: "Standby", 0x03: "Suspend", 0x04: "Off (soft)", 0x05: "Off"]

    static let pxp: [Int: String] = [
        0x00: "Off", 0x01: "PiP small", 0x02: "PiP large",
        0x21: "PbP 2 (side by side)", 0x22: "PbP 2 (alt)", 0x24: "PbP 2 (alt 2)",
        0x27: "PbP 3", 0x28: "PbP 3 (alt)", 0x29: "PbP 4", 0x2A: "PbP 4 (alt)",
    ]

    static let osdLanguage: [Int: String] = [
        0x02: "English", 0x0A: "Japanese", 0x03: "French", 0x04: "German", 0x08: "Spanish",
        0x09: "Italian", 0x0D: "Chinese (Simplified)", 0x06: "Russian",
    ]

    static let table: [UInt8: VCPInfo] = [
        0x02: .init(name: "New control value", kind: .readOnly, source: "MCCS"),
        0x04: .init(name: "Restore factory defaults", kind: .action, source: "MCCS"),
        0x05: .init(name: "Restore brightness/contrast", kind: .action, source: "MCCS"),
        0x08: .init(name: "Restore color defaults", kind: .action, source: "MCCS"),
        0x10: .init(name: "Brightness", kind: .slider, source: "MCCS"),
        0x12: .init(name: "Contrast", kind: .slider, source: "MCCS"),
        0x14: .init(name: "Color temperature preset", kind: .choice, source: "MCCS", values: colorTemp),
        0x16: .init(name: "Red gain", kind: .slider, source: "MCCS"),
        0x18: .init(name: "Green gain", kind: .slider, source: "MCCS"),
        0x1A: .init(name: "Blue gain", kind: .slider, source: "MCCS"),
        0x52: .init(name: "Active control", kind: .readOnly, source: "MCCS"),
        0x60: .init(name: "Input source", kind: .choice, source: "MCCS", values: inputs),
        0x62: .init(name: "Speaker volume", kind: .slider, source: "MCCS"),
        0x66: .init(name: "Ambient light sensor", kind: .unknown, source: "MCCS"),
        0x67: .init(name: "Backlight level (Dell)", kind: .unknown, source: "Dell"),
        0x68: .init(name: "Unknown 0x68 (Dell)", kind: .unknown, source: "Dell"),
        0x87: .init(name: "Sharpness", kind: .slider, source: "MCCS"),
        0xAC: .init(name: "Horizontal frequency", kind: .readOnly, source: "MCCS"),
        0xAE: .init(name: "Vertical frequency", kind: .readOnly, source: "MCCS"),
        0xB2: .init(name: "Subpixel layout", kind: .readOnly, source: "MCCS"),
        0xB6: .init(name: "Display technology", kind: .readOnly, source: "MCCS"),
        0xC0: .init(name: "Display usage time (hours)", kind: .readOnly, source: "MCCS"),
        0xC6: .init(name: "Application enable key", kind: .readOnly, source: "MCCS"),
        0xC8: .init(name: "Display controller type", kind: .readOnly, source: "MCCS"),
        0xC9: .init(name: "Firmware version", kind: .readOnly, source: "MCCS"),
        0xCA: .init(name: "OSD / button control", kind: .readOnly, source: "MCCS"),
        0xCC: .init(name: "OSD language", kind: .choice, source: "MCCS", values: osdLanguage),
        0xD6: .init(name: "Power mode", kind: .choice, source: "MCCS", values: power),
        0xDC: .init(name: "Display mode", kind: .choice, source: "MCCS",
                    values: [0x00: "Standard", 0x03: "Movie", 0x05: "Game"]),
        0xDF: .init(name: "MCCS version", kind: .readOnly, source: "MCCS"),
        0xE0: .init(name: "Dell private 0xE0", kind: .unknown, source: "Dell"),
        0xE1: .init(name: "Dell private 0xE1", kind: .unknown, source: "Dell"),
        0xE2: .init(name: "Preset mode (Dell)", kind: .choice, source: "Dell"),
        0xE4: .init(name: "Dell private 0xE4", kind: .unknown, source: "Dell"),
        0xE5: .init(name: "PxP sub input (Dell)", kind: .unknown, source: "Dell"),
        0xE7: .init(name: "USB upstream / KVM (Dell)", kind: .unknown, source: "Dell"),
        0xE8: .init(name: "PxP setting (Dell)", kind: .unknown, source: "Dell"),
        0xE9: .init(name: "PiP / PbP mode (Dell)", kind: .choice, source: "Dell", values: pxp),
        0xEA: .init(name: "Input status (Dell)", kind: .unknown, source: "Dell"),
        0xEE: .init(name: "USB port map (Dell)", kind: .unknown, source: "Dell"),
        0xEF: .init(name: "Hybrid PbP (Dell)", kind: .unknown, source: "Dell"),
        0xF0: .init(name: "Dell feature flags", kind: .unknown, source: "Dell"),
        0xF1: .init(name: "Dell private 0xF1", kind: .unknown, source: "Dell"),
        0xF2: .init(name: "Dell private 0xF2", kind: .unknown, source: "Dell"),
        0xFD: .init(name: "Dell private 0xFD", kind: .unknown, source: "Dell"),
    ]

    static func info(_ code: UInt8) -> VCPInfo {
        table[code] ?? .init(name: String(format: "Unknown 0x%02X", code), kind: .unknown, source: "?")
    }

    static func label(_ code: UInt8, value: Int) -> String {
        let low = value & 0xFF
        if let name = info(code).values[low] { return name }
        return String(format: "0x%02X", low)
    }

    /// Turns a raw reading into something a person can read.
    static func pretty(_ r: VCPReading) -> String {
        switch r.code {
        case 0xC9: return String(format: "%d.%02d", r.current >> 8, r.current & 0xFF)
        case 0xDF: return "\(r.current >> 8).\(r.current & 0xFF)"
        case 0xC0: return "\(r.current) h"
        case 0xAC: return String(format: "%.2f kHz", Double(r.max << 16 | r.current) / 1000)
        case 0xAE: return String(format: "%.2f Hz", Double(r.current) / 100)
        case 0x10, 0x12, 0x62, 0x87, 0x16, 0x18, 0x1A: return "\(r.current) / \(r.max)"
        default:
            if !info(r.code).values.isEmpty { return label(r.code, value: r.current) }
            return String(format: "%d  (0x%04X, max 0x%04X)", r.current, r.current, r.max)
        }
    }
}
