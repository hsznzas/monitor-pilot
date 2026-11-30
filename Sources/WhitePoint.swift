import Foundation

/// Reduce White Point, done inside the monitor: the red, green and blue gains are turned
/// down together, so the brightest whites get dimmer while the image keeps its colour.
///
/// Dell monitors only honour gains in a User colour preset and switch to one by themselves on
/// the first gain write. They also drop writes sent back to back, and right after a mode change
/// they can answer a read with the previous reply. So every write is spaced out, every read
/// that matters is taken twice, and the monitor's starting point is saved to disk before
/// anything is written. Turning it off puts the gains back and returns to the original preset.
/// The setting lives in the monitor, so it also applies to the other computer after a switch.
enum WhitePoint {
    static let userPresets: Set<Int> = [0x0B, 0x0C, 0x0D]
    static let gainCodes: [UInt8] = [0x16, 0x18, 0x1A]
    static let levels = 5...60          // percent the whites are dimmed by
    static let defaultLevel = 25
    private static let gap: useconds_t = 700_000

    /// The monitor before we touched it.
    struct Base: Codable, Equatable {
        var preset: Int         // colour preset (VCP 0x14) to return to
        var dimFrom: [Int]      // gains the dimming is worked out from
        var restore: [Int]      // gains written back on turn-off
    }

    /// On/off and strength, owned by the app's main thread.
    struct State: Codable, Equatable {
        var on = false
        var level = WhitePoint.defaultLevel
        var lastResult: String?

        private static let key = "whitePoint"
        static func load() -> State {
            guard let d = UserDefaults.standard.data(forKey: key),
                  let s = try? JSONDecoder().decode(State.self, from: d) else { return State() }
            return s
        }
        func save() {
            if let d = try? JSONEncoder().encode(self) { UserDefaults.standard.set(d, forKey: Self.key) }
        }
    }

    /// The saved starting point. Written from the monitor queue the moment it is captured,
    /// so a crash or a failed write can never lose the way back.
    enum BaseStore {
        private static let key = "whitePointBase"
        static func load() -> Base? {
            guard let d = UserDefaults.standard.data(forKey: key) else { return nil }
            return try? JSONDecoder().decode(Base.self, from: d)
        }
        static func save(_ b: Base?) {
            if let b, let d = try? JSONEncoder().encode(b) { UserDefaults.standard.set(d, forKey: key) }
            else { UserDefaults.standard.removeObject(forKey: key) }
        }
    }

    enum Failure: Error, CustomStringConvertible {
        case unsteady(String)
        var description: String { if case .unsteady(let s) = self { return s }; return "" }
    }

    static func clamp(_ level: Int) -> Int { min(max(level, levels.lowerBound), levels.upperBound) }

    static func targets(base: Base, level: Int) -> [Int] {
        let keep = Double(100 - clamp(level)) / 100
        return base.dimFrom.map { max(1, Int((Double($0) * keep).rounded())) }
    }

    /// Reads until two answers in a row agree, so a stale reply is never trusted.
    static func steadyRead(_ d: DDCDisplay, _ code: UInt8) throws -> VCPReading {
        var last = try d.read(code)
        for _ in 0..<3 {
            usleep(400_000)
            let next = try d.read(code)
            if next == last { return next }
            last = next
        }
        throw Failure.unsteady(String(format: "The monitor gave changing answers for 0x%02X. Try again in a moment.", code))
    }

    /// Blocking. Works out where the monitor is now. Call before any write.
    static func captureBase(_ d: DDCDisplay, validPresets: Set<Int>) throws -> Base {
        let preset = try steadyRead(d, 0x14).current & 0xFF
        if !validPresets.isEmpty && !validPresets.contains(preset) {
            throw Failure.unsteady(String(format: "The monitor reported an unknown colour mode (0x%02X). Try again.", preset))
        }
        var current: [Int] = []
        var maxGain = 100
        for c in gainCodes {
            let r = try steadyRead(d, c)
            current.append(r.current)
            if r.max > 0 { maxGain = r.max }
        }
        if userPresets.contains(preset) {
            // Already in a custom colour mode: dim the user's own gains, keep their tint.
            return Base(preset: preset, dimFrom: current, restore: current)
        }
        // A fixed mode like 6500K looks neutral, so dim from full gains, and keep the custom
        // mode's own gains to put back afterwards.
        return Base(preset: preset, dimFrom: Array(repeating: maxGain, count: 3), restore: current)
    }

    /// Blocking. Writes the dimmed gains and checks that the monitor took them.
    static func apply(_ d: DDCDisplay, base: Base, level: Int) throws -> String {
        let want = targets(base: base, level: level)
        for (c, v) in zip(gainCodes, want) { try d.write(c, v); usleep(gap) }
        return verify(d, want: want, level: level)
    }

    /// Blocking. Puts the gains back, then the preset the monitor was in before.
    static func disable(_ d: DDCDisplay, base: Base) throws -> String {
        for (c, v) in zip(gainCodes, base.restore) { try d.write(c, v); usleep(gap) }
        if !userPresets.contains(base.preset) {
            try d.write(0x14, base.preset)
            usleep(gap)
        }
        return "Whites are back to normal."
    }

    /// Reads the colour mode first, then each gain twice. A reply that lags by one shows up as a
    /// wrong colour mode or a wrong gain, never as a false "confirmed".
    private static func verify(_ d: DDCDisplay, want: [Int], level: Int) -> String {
        usleep(1_000_000)
        guard let preset = try? steadyRead(d, 0x14), userPresets.contains(preset.current & 0xFF) else {
            return "Sent, but the monitor has not confirmed its custom colour mode yet. Look at the screen, or try again."
        }
        var got: [Int] = []
        for c in gainCodes {
            guard let r = try? steadyRead(d, c) else { return "Sent. The monitor did not answer the check, so look at the screen." }
            got.append(r.current)
        }
        if got == want { return "Whites dimmed by \(clamp(level))%. The monitor confirmed it." }
        return "Sent, but the monitor reports \(got.map(String.init).joined(separator: "/")) instead of \(want.map(String.init).joined(separator: "/")). Try again."
    }
}
