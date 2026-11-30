import Foundation

/// Dell's private monitor commands, reverse engineered from libDellMonitorSdkLib (DDPM 2.3).
///
/// They ride inside normal DDC/CI packets: [0x51, 0x80|len, 0xEA, cmd, (token hi, lo), payload..., checksum].
/// Replies look like VCP replies: [0x6E, 0x80|len, 0x02, result, cmd, data..., checksum].
/// Some commands need a session: the host proposes a 2-byte token (cmd 0x0D), the monitor
/// asks the user to approve on screen, then every later command carries the token.
enum DellResult: UInt8 {
    case ok = 0x00
    case userRejected = 0xF7
    case userTimeout = 0xF8
    case waitingForUser = 0xF9
    case busy = 0xFA
    case refused = 0xFE
}

enum DellError: Error, CustomStringConvertible {
    case badReply([UInt8])
    case result(UInt8)
    case notApproved(String)

    var description: String {
        switch self {
        case .badReply(let r): return "unexpected reply " + r.map { String(format: "%02X", $0) }.joined(separator: " ")
        case .result(let c): return String(format: "monitor answered 0x%02X", c)
        case .notApproved(let s): return s
        }
    }
}

final class DellSession {
    enum Command: UInt8 {
        case session = 0x0D
        case version = 0xA1
        case usbAssociation = 0xAA
    }

    let transport: DDCTransport
    private(set) var token: UInt16?

    init(transport: DDCTransport, token: UInt16? = nil) {
        self.transport = transport
        self.token = token
    }

    /// Sends one Dell command and returns the raw reply after checking its header.
    func send(_ cmd: Command, _ payload: [UInt8] = [], replyLength: Int = 8, withToken: Bool = true) throws -> [UInt8] {
        var body: [UInt8] = [0xEA, cmd.rawValue]
        if withToken, let t = token { body += [UInt8(t >> 8), UInt8(t & 0xFF)] }
        body += payload
        var lastBusy: [UInt8] = []
        for _ in 0..<5 {
            let r = try transport.transact(body, replyLength: replyLength, delay: 120_000)
            guard r.count >= 5, r[0] == 0x6E, r[2] == 0x02, r[4] == cmd.rawValue else { throw DellError.badReply(r) }
            if r[3] == DellResult.busy.rawValue { lastBusy = r; usleep(200_000); continue }
            return r
        }
        throw DellError.result(lastBusy.count > 3 ? lastBusy[3] : 0xFA)
    }

    /// Opens a session. The monitor shows an approval prompt; `waiting` is called while it waits.
    func start(token proposed: UInt16, timeout: Int = 30, waiting: (Int) -> Void = { _ in }) throws {
        token = nil
        let ack = try send(.session, [UInt8(proposed >> 8), UInt8(proposed & 0xFF)], withToken: false)
        guard ack[3] == DellResult.ok.rawValue else { throw DellError.result(ack[3]) }
        token = proposed
        for second in 0..<timeout {
            let r = try send(.session)
            switch r[3] {
            case DellResult.waitingForUser.rawValue:
                waiting(second)
                sleep(1)
            case DellResult.userRejected.rawValue:
                token = nil
                throw DellError.notApproved("You declined on the monitor.")
            case DellResult.userTimeout.rawValue:
                token = nil
                throw DellError.notApproved("The approval prompt on the monitor timed out.")
            case DellResult.busy.rawValue:
                token = nil
                throw DellError.notApproved("Another app (probably Dell's) is controlling the monitor.")
            case DellResult.ok.rawValue:
                return
            default:
                token = nil
                throw DellError.result(r[3])
            }
        }
        token = nil
        throw DellError.notApproved("No answer from the monitor's approval prompt.")
    }

    struct UsbAssociation {
        let upstream: UInt8
        let inputs: UInt32   // bit mask of video inputs that use this upstream
        let flag: UInt8
    }

    /// Which video inputs hand the desk USB to this upstream port.
    func usbAssociation(upstream: UInt8) throws -> UsbAssociation {
        let r = try send(.usbAssociation, [upstream, 0, 0, 0, 0], replyLength: 12)
        guard r[3] == DellResult.ok.rawValue else { throw DellError.result(r[3]) }
        let mask = UInt32(r[6]) << 24 | UInt32(r[7]) << 16 | UInt32(r[8]) << 8 | UInt32(r[9])
        return UsbAssociation(upstream: r[5], inputs: mask, flag: r[10])
    }

    func setUsbAssociation(_ a: UsbAssociation) throws {
        let m = a.inputs
        let r = try send(.usbAssociation, [a.upstream, UInt8(m >> 24), UInt8((m >> 16) & 0xFF), UInt8((m >> 8) & 0xFF), UInt8(m & 0xFF), a.flag])
        guard r[3] == DellResult.ok.rawValue else { throw DellError.result(r[3]) }
    }
}
