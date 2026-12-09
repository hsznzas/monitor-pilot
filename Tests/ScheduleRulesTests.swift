// Run: ./Tests/run.sh   (compiles this file with Sources/ScheduleRules.swift)
import Foundation

var failed = 0
func check(_ ok: Bool, _ name: String) {
    print((ok ? "PASS " : "FAIL ") + name)
    if !ok { failed += 1 }
}

var cal = Calendar(identifier: .gregorian)
cal.timeZone = TimeZone(identifier: "Asia/Riyadh")!
func at(_ h: Int, _ m: Int, day: Int = 9) -> Date {
    cal.date(from: DateComponents(year: 2026, month: 12, day: day, hour: h, minute: m))!
}

let s = BrightnessSchedule(dayStartHour: 7, nightStartHour: 17, day: 100, night: 60)

// Day and night
check(ScheduleRules.target(at: at(6, 59), s, calendar: cal) == 60, "before day start is night")
check(ScheduleRules.target(at: at(7, 0), s, calendar: cal) == 100, "day starts on the hour")
check(ScheduleRules.target(at: at(16, 59), s, calendar: cal) == 100, "still day before night start")
check(ScheduleRules.target(at: at(17, 0), s, calendar: cal) == 60, "night starts on the hour")
let overnight = BrightnessSchedule(dayStartHour: 20, nightStartHour: 4, day: 80, night: 30)
check(ScheduleRules.target(at: at(23, 0), overnight, calendar: cal) == 80, "day can run past midnight")
check(ScheduleRules.target(at: at(5, 0), overnight, calendar: cal) == 30, "night after an overnight day")

// Next change
let evening = ScheduleRules.nextChange(after: at(20, 48), s, calendar: cal)
check(evening?.at == at(7, 0, day: 10) && evening?.brightness == 100, "at night the next change is tomorrow's day start")
let afternoon = ScheduleRules.nextChange(after: at(13, 0), s, calendar: cal)
check(afternoon?.at == at(17, 0) && afternoon?.brightness == 60, "by day the next change is tonight's night start")
let early = ScheduleRules.nextChange(after: at(2, 0), s, calendar: cal)
check(early?.at == at(7, 0) && early?.brightness == 100, "after midnight the next change is this morning")
let exactly = ScheduleRules.nextChange(after: at(17, 0), s, calendar: cal)
check(exactly?.at == at(7, 0, day: 10), "exactly at night start, the next change is the morning")
check(ScheduleRules.nextChange(after: at(12, 0), BrightnessSchedule(dayStartHour: 9, nightStartHour: 9, day: 1, night: 2), calendar: cal) == nil,
      "equal start hours never change")

// Holding a manual brightness
check(!ScheduleRules.holding(until: nil, now: at(12, 0)), "no hold, schedule runs")
check(ScheduleRules.holding(until: at(17, 0), now: at(16, 59)), "hold lasts until the next change")
check(!ScheduleRules.holding(until: at(17, 0), now: at(17, 0)), "hold ends at the next change")

// The message
check(ScheduleRules.holdMessage(current: 40, next: 100, seconds: 10 * 3600 + 12 * 60)
      == "Brightness will increase to 100% after 10 hours and 12 minutes.", "message for a lower manual brightness")
check(ScheduleRules.holdMessage(current: 90, next: 60, seconds: 3600)
      == "Brightness will decrease to 60% after 1 hour.", "message for a higher manual brightness")
check(ScheduleRules.holdMessage(current: 60, next: 60, seconds: 300)
      == "Brightness will go back to 60% after 5 minutes.", "message when it is already there")
check(ScheduleRules.duration(30) == "1 minute", "under a minute rounds up")
check(ScheduleRules.duration(0) == "less than a minute", "zero")
check(ScheduleRules.duration(2 * 3600 + 60) == "2 hours and 1 minute", "singular minute")

print(failed == 0 ? "All passed" : "\(failed) failed")
exit(failed == 0 ? 0 : 1)
