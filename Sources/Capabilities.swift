import Foundation

/// Parsed MCCS capabilities string, e.g. "(prot(monitor)model(U4025QW)vcp(10 12 60(0F 11)))".
struct Capabilities {
    let raw: String
    let model: String?
    let mccsVersion: String?
    let type: String?
    /// VCP code -> allowed values (empty = continuous / unspecified).
    let vcp: [UInt8: [Int]]

    var codes: [UInt8] { vcp.keys.sorted() }

    func supports(_ code: UInt8) -> Bool { vcp[code] != nil }

    init(_ raw: String) {
        self.raw = raw
        model = Self.field("model", in: raw)
        mccsVersion = Self.field("mccs_ver", in: raw)
        type = Self.field("type", in: raw)
        vcp = Self.parseVCP(Self.field("vcp", in: raw) ?? "")
    }

    /// Returns the balanced-paren body of `name(...)`.
    static func field(_ name: String, in s: String) -> String? {
        guard let start = s.range(of: name + "(") else { return nil }
        var depth = 1
        var i = start.upperBound
        while i < s.endIndex {
            if s[i] == "(" { depth += 1 }
            if s[i] == ")" { depth -= 1; if depth == 0 { return String(s[start.upperBound..<i]) } }
            i = s.index(after: i)
        }
        return String(s[start.upperBound...])
    }

    static func parseVCP(_ body: String) -> [UInt8: [Int]] {
        var out: [UInt8: [Int]] = [:]
        let chars = Array(body)
        var i = 0
        var last: UInt8?
        while i < chars.count {
            let c = chars[i]
            if c.isHexDigit {
                var j = i
                while j < chars.count, chars[j].isHexDigit { j += 1 }
                if let v = UInt8(String(chars[i..<min(i + 2, j)]), radix: 16) { out[v] = []; last = v }
                i = j
            } else if c == "(", let code = last {
                var j = i + 1
                while j < chars.count, chars[j] != ")" { j += 1 }
                let values = String(chars[(i + 1)..<min(j, chars.count)])
                    .split(separator: " ")
                    .compactMap { Int($0, radix: 16) }
                out[code] = values
                i = j + 1
            } else {
                i += 1
            }
        }
        return out
    }
}
