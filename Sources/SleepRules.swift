import Foundation

/// Why the sleep timer turned the monitor off.
enum SleepReason: Equatable {
    case idle        // nobody touched the keyboard or mouse for a while
    case onTooLong   // the monitor has been on longer than the limit
    case manual      // the "Try it now" button
}

/// The sleep timer's choices, kept free of hardware so they can be tested on their own.
enum SleepRules {
    /// Nobody has touched this Mac for the set time, and no video or call is keeping the screen awake.
    static func idleDue(on: Bool, minutes: Int, idle: TimeInterval, videoKeepsAwake: Bool) -> Bool {
        on && minutes > 0 && !videoKeepsAwake && idle >= Double(minutes) * 60
    }

    /// The hours limit is a minute away (or past), so the warning should show now.
    static func onTimerDue(on: Bool, minutes: Int, onFor: TimeInterval) -> Bool {
        on && minutes > 0 && onFor >= Double(minutes) * 60 - warnAhead
    }

    /// How long the warning shows before the monitor goes dark.
    static let warnAhead: TimeInterval = 60

    /// Only a touch that comes after the monitor went dark wakes it. Without the grace,
    /// someone typing when the hours limit hits would wake the monitor straight back up.
    static let wakeGrace: TimeInterval = 2

    static func shouldWake(sleptAt: Date, lastActivity: Date) -> Bool {
        lastActivity.timeIntervalSince(sleptAt) > wakeGrace
    }
}
