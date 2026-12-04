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

print(failed == 0 ? "All passed" : "\(failed) failed")
exit(failed == 0 ? 0 : 1)
