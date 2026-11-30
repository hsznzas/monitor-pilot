import Foundation
import IOKit.hid

/// Anything that can carry a DDC/CI packet to the monitor.
protocol DDCTransport: AnyObject {
    func transact(_ payload: [UInt8], replyLength: Int, delay: useconds_t) throws -> [UInt8]
}

extension DDCDisplay: DDCTransport {}

enum BridgeError: Error, CustomStringConvertible {
    case notFound
    case openFailed(IOReturn)
    case writeFailed(IOReturn)
    case readTimeout
    case authFailed

    var description: String {
        switch self {
        case .notFound: return "the monitor's USB control chip was not found (is the USB upstream cable connected?)"
        case .openFailed(let r): return String(format: "could not open the USB control chip (0x%08X)", r)
        case .writeFailed(let r): return String(format: "USB control write failed (0x%08X)", r)
        case .readTimeout: return "the USB control chip did not answer"
        case .authFailed: return "the USB control chip refused every Dell key"
        }
    }
}

/// The Realtek USB-to-I2C bridge inside Dell monitors (USB 0BDA:1100, "USB2.0 HID").
/// It carries the same DDC/CI packets as the video cable, but the monitor also accepts
/// Dell's private commands (USB pairing, sessions) on this path.
///
/// Report layout, from DDPM's WriteI2C_RT / ReadI2C_RT (192-byte output/input reports, no report ID):
///   write: [40 C6 00 00 00 00 len 00 6E 00 80 ...] with the packet at offset 64
///   read:  send [40 D6 00 00 00 00 len 00 6E 00 80 ...], then GET_REPORT(input) returns the reply at offset 0
final class RealtekBridge: DDCTransport {
    static let vendor = 0x0BDA
    static let product = 0x1100
    private static let reportSize = 192
    private static let dataOffset = 64

    private let device: IOHIDDevice
    private let lock = NSLock()

    private init(device: IOHIDDevice) { self.device = device }

    deinit { IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone)) }

    /// Finds and opens the bridge. Returns nil when the monitor's USB isn't connected to this Mac.
    static func open(product: Int = RealtekBridge.product) throws -> RealtekBridge {
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDManagerSetDeviceMatching(manager, [kIOHIDVendorIDKey: vendor, kIOHIDProductIDKey: product] as CFDictionary)
        guard let set = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice>, let dev = set.first else {
            throw BridgeError.notFound
        }
        let r = IOHIDDeviceOpen(dev, IOOptionBits(kIOHIDOptionsTypeNone))
        guard r == kIOReturnSuccess else { throw BridgeError.openFailed(r) }
        let bridge = RealtekBridge(device: dev)
        try bridge.setBusSpeed100k()
        try bridge.authenticate()
        return bridge
    }

    // MARK: - Login (DDPM's RTK_HID_handshakeauthforce2)
    //
    // The chip refuses I2C traffic until the host answers a challenge:
    //   send [40 E1 01] -> chip returns 16 random bytes
    //   pick 8 of them (by parity of first and last byte), mix one byte, XOR with a Dell key
    //   send [40 E1 03] with the 8-byte answer at offset 64
    // DDPM ships ten obfuscated keys and tries them in order.

    private static let obfuscatedKeys: [[UInt8]] = [
        [0xad, 0x1c, 0xc4, 0xe9, 0x4d, 0x31, 0xe7, 0x5b, 0x63, 0xf5, 0x1f, 0xa3, 0x0a, 0xa4, 0xd4, 0x1b],
        [0x7b, 0xe5, 0x3b, 0xb0, 0x43, 0x18, 0xe4, 0xf8, 0x05, 0x7a, 0xf0, 0x41, 0xcf, 0xfa, 0x27],
        [0xb9, 0xa3, 0xf5, 0xa2, 0x07, 0x57, 0x69, 0xf8, 0xc1, 0x51, 0xb6, 0x43, 0x8c, 0xd7, 0x0c, 0xa8],
        [0x59, 0xf7, 0x3d, 0xf2, 0x31, 0x58, 0x53, 0x47, 0x49, 0x07, 0x0a, 0x50, 0x34, 0x4a, 0x8b, 0xac],
        [0x18, 0x18, 0x49, 0x49, 0x1b, 0x1b, 0x6b, 0x26, 0x73, 0x00, 0x1b, 0x70, 0x35, 0x3d, 0x3d, 0xa1],
        [0x20, 0xd8, 0xd8, 0x2b, 0x2b, 0xac, 0xeb, 0xeb, 0x5c, 0x5c, 0x2c, 0x42, 0x9c, 0x9c, 0x27, 0x6f, 0x6c, 0xdc, 0x99, 0x01, 0x01],
        [0x18, 0x18, 0xc7, 0xc7, 0x98, 0x98, 0x78, 0x78, 0x0f, 0x0f, 0x1c, 0x58, 0x2e, 0x3a, 0x7f, 0x7d, 0x7d, 0xd3],
        [0x68, 0x55, 0x55, 0x55, 0x22, 0x31, 0x31, 0x31, 0x10, 0x10, 0x01, 0x56, 0x75, 0x30, 0x30],
        [0xc2, 0x8e, 0xc4, 0x02, 0x99, 0x99, 0x99, 0x0d, 0x0d, 0x75, 0x05, 0x76, 0xa1, 0xb6, 0xe7, 0xa2, 0xe6, 0xe3, 0xe3],
        [0x4a, 0x33, 0x69, 0x40, 0xae, 0x0c, 0x32, 0x1c, 0xf0, 0x39, 0x56, 0xb2, 0xae, 0xbb, 0x56, 0xa4, 0x4b, 0xd5],
    ]

    /// DDPM's RTK_RevertDellSynKey2: each control byte says (bits 0 and 4) how many
    /// following bytes to emit, each XORed with the byte before it.
    static func revealKey(_ enc: [UInt8]) -> [UInt8] {
        let local = enc + [UInt8](repeating: 0, count: 8)
        var out: [UInt8] = []
        var i = 0
        while i < enc.count {
            var prev = local[i]
            let count = Int((prev >> 4) & 1) + Int(prev & 1)
            for j in 0..<count {
                let raw = local[i + 1 + j]
                out.append(raw ^ prev)
                prev = raw
            }
            i += count + 1
        }
        return out
    }

    static func answer(challenge ch: [UInt8], key: [UInt8]) -> [UInt8] {
        let mix = UInt16(ch[0]) << 8 | UInt16(ch[15])
        // Odd parity: first half, mixed with the matching byte of the second half.
        // Even parity: second half, mixed with the matching byte of the first half.
        var block: [UInt8]
        if mix.nonzeroBitCount & 1 == 1 {
            block = Array(ch[0..<8])
            let idx = Int(ch[14] & 7)
            block[idx] ^= ch[idx | 8]
        } else {
            block = Array(ch[8..<16])
            let idx = Int(ch[6] & 7)
            block[idx] ^= ch[idx]
        }
        let k = key + [UInt8](repeating: 0, count: 8)
        return (0..<8).map { block[$0] ^ k[$0] }
    }

    private func authenticate() throws {
        for enc in Self.obfuscatedKeys {
            let key = Self.revealKey(enc)
            for _ in 0..<3 where try login(key: key) { return }
        }
        throw BridgeError.authFailed
    }

    /// One challenge/answer round. Returns true when the chip accepted the answer.
    private func login(key: [UInt8]) throws -> Bool {
        drainInput()
        var req = [UInt8](repeating: 0, count: Self.reportSize)
        req[0] = 0x40; req[1] = 0xE1; req[2] = 0x01
        try setOutput(req)
        usleep(10_000)
        let challenge = Array(try getInput().prefix(16))
        debug("challenge " + hex(challenge))
        var ans = [UInt8](repeating: 0, count: Self.reportSize)
        ans[0] = 0x40; ans[1] = 0xE1; ans[2] = 0x03
        ans.replaceSubrange(Self.dataOffset..<(Self.dataOffset + 8), with: Self.answer(challenge: challenge, key: key))
        try setOutput(ans)
        usleep(30_000)
        // Proof: a plain brightness read only works once the chip accepted the answer.
        for _ in 0..<3 {
            drainInput()
            let r = try? transactUnlocked([0x01, 0x10], replyLength: 11, delay: 60_000)
            debug("proof " + (r.map(hex) ?? "error"))
            if let r, r[0] == 0x6E, r[2] == 0x02, r[4] == 0x10 {
                return true
            }
            usleep(50_000)
        }
        return false
    }

    private static let debugOn = ProcessInfo.processInfo.environment["MP_DEBUG"] != nil
    private func hex(_ b: [UInt8]) -> String { b.prefix(16).map { String(format: "%02X", $0) }.joined(separator: " ") }
    private func debug(_ s: @autoclosure () -> String) { if Self.debugOn { fputs("  [rtk] \(s())\n", stderr) } }

    /// Throws away replies left over from earlier traffic, so the next read is fresh.
    private func drainInput() {
        var buf = [UInt8](repeating: 0, count: Self.reportSize)
        for _ in 0..<8 {
            var size = buf.count
            let r = buf.withUnsafeMutableBufferPointer {
                IOHIDDeviceGetReport(device, kIOHIDReportTypeInput, 0, $0.baseAddress!, &size)
            }
            if r != kIOReturnSuccess { return }
        }
    }

    /// DDPM's HelperSetI2CLowSpeed_RTK(1): [40 06 00] puts the chip's I2C link at 100 kHz.
    func setBusSpeed100k() throws {
        var report = [UInt8](repeating: 0, count: Self.reportSize)
        report[0] = 0x40; report[1] = 0x06; report[2] = 0x00
        try setOutput(report)
    }

    private func header(_ op: UInt8, length: Int) -> [UInt8] {
        var h = [UInt8](repeating: 0, count: Self.reportSize)
        h[0] = 0x40; h[1] = op; h[6] = UInt8(length); h[8] = 0x6E; h[10] = 0x80
        return h
    }

    private func setOutput(_ report: [UInt8]) throws {
        let r = report.withUnsafeBufferPointer {
            IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, 0, $0.baseAddress!, $0.count)
        }
        guard r == kIOReturnSuccess else { throw BridgeError.writeFailed(r) }
    }

    /// Writes a raw I2C packet (starting with 0x51) to the monitor at 0x6E.
    func writeI2C(_ packet: [UInt8]) throws {
        var report = header(0xC6, length: packet.count)
        report.replaceSubrange(Self.dataOffset..<(Self.dataOffset + packet.count), with: packet)
        try setOutput(report)
    }

    /// The chip only answers GET_REPORT when it has something queued, so poll briefly.
    private func getInput() throws -> [UInt8] {
        var buf = [UInt8](repeating: 0, count: Self.reportSize)
        for _ in 0..<100 { // Dell waits up to 5 s in 10 ms steps; 1 s is plenty in practice
            var size = buf.count
            let r = buf.withUnsafeMutableBufferPointer {
                IOHIDDeviceGetReport(device, kIOHIDReportTypeInput, 0, $0.baseAddress!, &size)
            }
            if r == kIOReturnSuccess { return buf }
            usleep(10_000)
        }
        throw BridgeError.readTimeout
    }

    /// Reads `length` raw bytes from the monitor at 0x6E.
    func readI2C(_ length: Int) throws -> [UInt8] {
        try setOutput(header(0xD6, length: length))
        usleep(10_000)
        return Array(try getInput().prefix(length))
    }

    /// Same contract as DDCDisplay.transact: payload without length byte and checksum.
    func transact(_ payload: [UInt8], replyLength: Int, delay: useconds_t = 100_000) throws -> [UInt8] {
        lock.lock(); defer { lock.unlock() }
        return try transactUnlocked(payload, replyLength: replyLength, delay: delay)
    }

    private func transactUnlocked(_ payload: [UInt8], replyLength: Int, delay: useconds_t) throws -> [UInt8] {
        var packet: [UInt8] = [0x51, 0x80 | UInt8(payload.count)] + payload
        packet.append(packet.reduce(0x6E, ^))
        try writeI2C(packet)
        usleep(delay)
        return try readI2C(replyLength)
    }
}
