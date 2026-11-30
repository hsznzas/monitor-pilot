import Foundation
import IOKit

// Private Apple Silicon API for talking I2C to external displays.
// Same path Dell's DDPM uses (its M1DDCCI class).
@_silgen_name("IOAVServiceCreateWithService")
func IOAVServiceCreateWithService(_ allocator: CFAllocator?, _ service: io_service_t) -> Unmanaged<CFTypeRef>?
@_silgen_name("IOAVServiceReadI2C")
func IOAVServiceReadI2C(_ service: CFTypeRef, _ chipAddress: UInt32, _ offset: UInt32, _ buffer: UnsafeMutableRawPointer, _ length: UInt32) -> IOReturn
@_silgen_name("IOAVServiceWriteI2C")
func IOAVServiceWriteI2C(_ service: CFTypeRef, _ chipAddress: UInt32, _ dataAddress: UInt32, _ buffer: UnsafeMutableRawPointer, _ length: UInt32) -> IOReturn

struct VCPReading: Equatable {
    let code: UInt8
    let current: Int
    let max: Int
}

enum DDCError: Error, CustomStringConvertible {
    case writeFailed(IOReturn)
    case readFailed(IOReturn)
    case badReply(String)
    case unsupported(UInt8)

    var description: String {
        switch self {
        case .writeFailed(let r): return "write failed (\(r))"
        case .readFailed(let r): return "read failed (\(r))"
        case .badReply(let s): return "bad reply: \(s)"
        case .unsupported(let c): return String(format: "VCP 0x%02X not supported", c)
        }
    }
}

/// One external display reachable over DDC/CI.
final class DDCDisplay {
    private static let chip: UInt32 = 0x37
    private static let hostAddr: UInt8 = 0x51
    private static let replyDelay: useconds_t = 50_000 // Dell uses 50 ms (MinReplyDelay)

    let service: CFTypeRef
    let location: String
    private let lock = NSLock()

    init(service: CFTypeRef, location: String) {
        self.service = service
        self.location = location
    }

    /// Finds every external display that exposes an AV service.
    static func all() -> [DDCDisplay] {
        var result: [DDCDisplay] = []
        var iter: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("DCPAVServiceProxy"), &iter) == KERN_SUCCESS else {
            return result
        }
        defer { IOObjectRelease(iter) }
        while case let entry = IOIteratorNext(iter), entry != 0 {
            defer { IOObjectRelease(entry) }
            let loc = IORegistryEntryCreateCFProperty(entry, "Location" as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? String ?? ""
            guard loc == "External", let av = IOAVServiceCreateWithService(kCFAllocatorDefault, entry) else { continue }
            var path = [CChar](repeating: 0, count: 512)
            IORegistryEntryGetPath(entry, kIOServicePlane, &path)
            result.append(DDCDisplay(service: av.takeRetainedValue(), location: String(cString: path)))
        }
        return result
    }

    private func checksum(_ bytes: [UInt8], seed: UInt8) -> UInt8 {
        bytes.reduce(seed, ^)
    }

    private func send(_ payload: [UInt8]) throws {
        var packet: [UInt8] = [0x80 | UInt8(payload.count)] + payload
        packet.append(checksum(packet, seed: 0x6E ^ Self.hostAddr))
        let r = packet.withUnsafeMutableBytes {
            IOAVServiceWriteI2C(service, Self.chip, UInt32(Self.hostAddr), $0.baseAddress!, UInt32($0.count))
        }
        guard r == kIOReturnSuccess else { throw DDCError.writeFailed(r) }
    }

    private func receive(_ length: Int) throws -> [UInt8] {
        var buf = [UInt8](repeating: 0, count: length)
        let r = buf.withUnsafeMutableBytes {
            IOAVServiceReadI2C(service, Self.chip, 0, $0.baseAddress!, UInt32(length))
        }
        guard r == kIOReturnSuccess else { throw DDCError.readFailed(r) }
        return buf
    }

    private func withRetry<T>(_ attempts: Int = 4, _ body: () throws -> T) throws -> T {
        lock.lock(); defer { lock.unlock() }
        var last: Error = DDCError.badReply("no attempt")
        for i in 0..<attempts {
            do { return try body() } catch { last = error; usleep(Self.replyDelay * UInt32(i + 1)) }
        }
        throw last
    }

    func read(_ code: UInt8) throws -> VCPReading {
        try withRetry {
            try send([0x01, code])
            usleep(Self.replyDelay)
            let r = try receive(11)
            // 6E 88 02 RC CODE TYPE MH ML SH SL CHK
            guard r[2] == 0x02, r[4] == code else {
                throw DDCError.badReply(r.map { String(format: "%02X", $0) }.joined(separator: " "))
            }
            guard r[3] == 0 else { throw DDCError.unsupported(code) }
            return VCPReading(code: code, current: Int(r[8]) << 8 | Int(r[9]), max: Int(r[6]) << 8 | Int(r[7]))
        }
    }

    func write(_ code: UInt8, _ value: Int) throws {
        try withRetry {
            try send([0x03, code, UInt8((value >> 8) & 0xFF), UInt8(value & 0xFF)])
            usleep(Self.replyDelay)
        }
    }

    /// Sends any DDC/CI payload (without the length byte and checksum) and reads a raw reply.
    /// Used for Dell's private commands (0xEA ...), which share the standard framing.
    func transact(_ payload: [UInt8], replyLength: Int, delay: useconds_t = 100_000) throws -> [UInt8] {
        try withRetry(2) {
            try send(payload)
            usleep(delay)
            return try receive(replyLength)
        }
    }

    /// Reads the MCCS capabilities string in 32-byte chunks.
    func capabilities() throws -> String {
        var data: [UInt8] = []
        var offset = 0
        while offset < 4096 {
            let chunk: [UInt8] = try withRetry {
                try send([0xF3, UInt8(offset >> 8), UInt8(offset & 0xFF)])
                usleep(Self.replyDelay * 2)
                let r = try receive(38)
                let len = Int(r[1] & 0x7F) - 3
                guard r[2] == 0xE3, len >= 0, len <= 32 else {
                    throw DDCError.badReply("caps header \(r.prefix(4))")
                }
                let off = Int(r[3]) << 8 | Int(r[4])
                guard off == offset else { throw DDCError.badReply("caps offset \(off) != \(offset)") }
                return Array(r[5..<(5 + len)])
            }
            if chunk.isEmpty { break }
            data += chunk
            offset += chunk.count
            if chunk.contains(0) { break }
        }
        return String(decoding: data.prefix { $0 != 0 }, as: UTF8.self)
    }
}
