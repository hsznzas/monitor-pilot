// Run: ./Tests/run.sh   (compiles this file with Sources/SleepRules.swift)
import Foundation

var failed = 0
func check(_ ok: Bool, _ name: String) {
    print((ok ? "PASS " : "FAIL ") + name)
    if !ok { failed += 1 }
}

// Idle
check(!SleepRules.idleDue(on: false, minutes: 15, idle: 3600, videoKeepsAwake: false), "idle off never sleeps")
check(!SleepRules.idleDue(on: true, minutes: 15, idle: 899, videoKeepsAwake: false), "idle waits the full time")
check(SleepRules.idleDue(on: true, minutes: 15, idle: 900, videoKeepsAwake: false), "idle sleeps at the set time")
check(!SleepRules.idleDue(on: true, minutes: 15, idle: 3600, videoKeepsAwake: true), "a playing video keeps it awake")
check(!SleepRules.idleDue(on: true, minutes: 0, idle: 3600, videoKeepsAwake: false), "zero minutes is ignored")

// Hours limit: the warning starts one minute early
check(!SleepRules.onTimerDue(on: false, minutes: 60, onFor: 99999), "hours limit off never fires")
check(!SleepRules.onTimerDue(on: true, minutes: 60, onFor: 3539), "no warning before the last minute")
check(SleepRules.onTimerDue(on: true, minutes: 60, onFor: 3540), "warning starts in the last minute")
check(SleepRules.onTimerDue(on: true, minutes: 60, onFor: 7200), "still due once past the limit")

// Waking needs a touch that comes after the monitor went dark
let slept = Date(timeIntervalSince1970: 1000)
check(!SleepRules.shouldWake(sleptAt: slept, lastActivity: slept.addingTimeInterval(-5)), "typing before sleep doesn't wake")
check(!SleepRules.shouldWake(sleptAt: slept, lastActivity: slept.addingTimeInterval(1)), "a touch inside the grace doesn't wake")
check(SleepRules.shouldWake(sleptAt: slept, lastActivity: slept.addingTimeInterval(3)), "a touch after the grace wakes")

// Coming back from the other computer: its idle time does not count
let back = Date(timeIntervalSince1970: 50_000)
check(SleepRules.idleSince(idle: 7200, now: back.addingTimeInterval(5), backAt: back) == 5, "a film on the other input doesn't count as idle")
check(!SleepRules.idleDue(on: true, minutes: 15, idle: SleepRules.idleSince(idle: 7200, now: back.addingTimeInterval(30), backAt: back), videoKeepsAwake: false), "no sleep right after switching back")
check(SleepRules.idleDue(on: true, minutes: 15, idle: SleepRules.idleSince(idle: 7200, now: back.addingTimeInterval(900), backAt: back), videoKeepsAwake: false), "sleeps 15 minutes after switching back if untouched")
check(SleepRules.idleSince(idle: 10, now: back.addingTimeInterval(600), backAt: back) == 10, "a touch after coming back counts from the touch")
check(SleepRules.idleSince(idle: 42, now: back, backAt: nil) == 42, "never away: plain idle time")

print(failed == 0 ? "All passed" : "\(failed) failed")
exit(failed == 0 ? 0 : 1)
