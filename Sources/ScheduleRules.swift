import Foundation

/// The brightness schedule: one brightness by day, another by night, switching on the hour.
///
/// A brightness set by hand wins over the schedule until the schedule's next change (the next
/// day start or night start). Before this, the schedule re-applied its value every minute, so a
/// manual change snapped back within 60 seconds.
///
/// Foundation only, so the tests run anywhere. Automation does the monitor side.
struct BrightnessSchedule: Equatable {
    var dayStartHour: Int
    var nightStartHour: Int
    var day: Int
    var night: Int
}

enum ScheduleRules {
    /// Day or night at this hour. With equal start hours it is always night.
    static func isDay(hour h: Int, _ s: BrightnessSchedule) -> Bool {
        s.dayStartHour <= s.nightStartHour
            ? (h >= s.dayStartHour && h < s.nightStartHour)
            : (h >= s.dayStartHour || h < s.nightStartHour)
    }

    static func isDay(at t: Date, _ s: BrightnessSchedule, calendar: Calendar = .current) -> Bool {
        isDay(hour: calendar.component(.hour, from: t), s)
    }

    /// The brightness the schedule wants at `t`.
    static func target(at t: Date, _ s: BrightnessSchedule, calendar: Calendar = .current) -> Int {
        isDay(at: t, s, calendar: calendar) ? s.day : s.night
    }

    /// When the schedule next changes between day and night, and the brightness it moves to.
    /// Nil when it never changes (equal start hours).
    static func nextChange(after t: Date, _ s: BrightnessSchedule, calendar: Calendar = .current) -> (at: Date, brightness: Int)? {
        guard s.dayStartHour != s.nightStartHour else { return nil }
        let day = isDay(at: t, s, calendar: calendar)
        let hour = day ? s.nightStartHour : s.dayStartHour
        let start = calendar.startOfDay(for: t)
        for offset in 0...2 {
            guard let d = calendar.date(byAdding: .day, value: offset, to: start),
                  let at = calendar.date(bySettingHour: hour, minute: 0, second: 0, of: d) else { continue }
            if at > t { return (at, day ? s.night : s.day) }
        }
        return nil
    }

    /// The schedule is standing aside for a brightness set by hand.
    static func holding(until: Date?, now: Date) -> Bool {
        guard let until else { return false }
        return now < until
    }

    /// "Brightness will increase to 100% after 9 hours and 12 minutes."
    static func holdMessage(current: Int?, next: Int, seconds: TimeInterval) -> String {
        let verb: String
        if let current, current != next { verb = next > current ? "increase" : "decrease" } else { verb = "go back" }
        return "Brightness will \(verb) to \(next)% after \(duration(seconds))."
    }

    /// "9 hours and 12 minutes", "1 hour", "5 minutes", "less than a minute".
    static func duration(_ seconds: TimeInterval) -> String {
        let total = Int((max(seconds, 0) / 60).rounded(.up))
        guard total > 0 else { return "less than a minute" }
        let h = total / 60, m = total % 60
        func unit(_ n: Int, _ word: String) -> String { "\(n) \(word)\(n == 1 ? "" : "s")" }
        switch (h, m) {
        case (0, _): return unit(m, "minute")
        case (_, 0): return unit(h, "hour")
        default: return unit(h, "hour") + " and " + unit(m, "minute")
        }
    }
}
