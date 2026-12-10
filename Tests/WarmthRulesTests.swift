// Run: ./Tests/run.sh   (compiles this file with Sources/WarmthRules.swift)
import Foundation

var failed = 0
func check(_ ok: Bool, _ name: String) {
    print((ok ? "PASS " : "FAIL ") + name)
    if !ok { failed += 1 }
}
func near(_ a: Double, _ b: Double, _ tol: Double) -> Bool { abs(a - b) <= tol }

var riyadhCal = Calendar(identifier: .gregorian)
riyadhCal.timeZone = TimeZone(identifier: "Asia/Riyadh")!
riyadhCal.locale = Locale(identifier: "ar_SA")
func at(_ y: Int, _ mo: Int, _ d: Int, _ h: Int, _ mi: Int = 0, cal: Calendar = riyadhCal) -> Date {
    cal.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi))!
}
func minutes(_ date: Date?, cal: Calendar = riyadhCal) -> Int {
    guard let date else { return -1 }
    return cal.component(.hour, from: date) * 60 + cal.component(.minute, from: date)
}

// Colour
let white = WarmthRules.gains(kelvin: 6500)
check(white.r == 1 && white.g == 1 && white.b == 1, "6500K is plain white")
let ember = WarmthRules.gains(kelvin: 1200)
check(ember.r == 1 && ember.b == 0 && ember.g < 0.4, "1200K Ember has no blue and little green")
let candle = WarmthRules.gains(kelvin: 1900)
check(candle.b < 0.02, "1900K Candle has almost no blue")
let sunset = WarmthRules.gains(kelvin: 3400)
check(sunset.b < sunset.g && sunset.g < sunset.r, "3400K keeps red over green over blue")
let sky = WarmthRules.gains(kelvin: 9000)
check(sky.b == 1 && sky.r < 1, "above 6500K red drops instead of blue rising")
var lastB = -1.0, monotonic = true
for k in stride(from: 1200.0, through: 6500, by: 100) {
    let b = WarmthRules.gains(kelvin: k).b
    if b < lastB { monotonic = false }
    lastB = b
}
check(monotonic, "blue only grows as the colour cools")
check(near(WarmthRules.mix(3400, 6500, 0), 3400, 0.01) && near(WarmthRules.mix(3400, 6500, 1), 6500, 0.01), "mix ends are exact")
let mid = WarmthRules.mix(3400, 6500, 0.5)
check(mid > 3400 && mid < 4950, "mix moves in mireds, so the middle sits nearer the warm end")

// Colour tables
let base: [Float] = (0..<256).map { Float($0) / 255 }
let red = WarmthRules.channel(base: base, gain: 1, dim: 1, darkroom: true, isRed: true)
check(red.first == 1 && red.last == 0, "darkroom inverts the red channel")
let green = WarmthRules.channel(base: base, gain: 1, dim: 1, darkroom: true, isRed: false)
check(green.allSatisfy { $0 == 0 }, "darkroom removes green and blue")
let dimmed = WarmthRules.channel(base: base, gain: 0.5, dim: 0.5, darkroom: false, isRed: false)
check(near(Double(dimmed.last!), 0.25, 0.0001), "gain and dimming multiply")
let darkest = WarmthRules.channel(base: base, gain: 1, dim: WarmthRules.dimRange.lowerBound, darkroom: true, isRed: true)
check(near(Double(darkest.first!), 0.05, 0.0001), "darkest level is darkroom red at 5%")

// Sun: Riyadh, 8 December 2026. Solar noon is 11:45 and the day is 10 h 39 min, so about 6:26 and 17:05.
let riyadh = WarmthRules.sun(on: at(2026, 12, 8, 9), latitude: 24.7136, longitude: 46.6753, calendar: riyadhCal)
check(near(Double(minutes(riyadh.sunrise)), 6 * 60 + 26, 4), "Riyadh sunrise in December")
check(near(Double(minutes(riyadh.sunset)), 17 * 60 + 5, 4), "Riyadh sunset in December")
// Riyadh, 21 June 2026: about 5:05 and 18:50.
let june = WarmthRules.sun(on: at(2026, 6, 21, 9), latitude: 24.7136, longitude: 46.6753, calendar: riyadhCal)
check(near(Double(minutes(june.sunrise)), 5 * 60 + 5, 8), "Riyadh sunrise in June")
check(near(Double(minutes(june.sunset)), 18 * 60 + 50, 8), "Riyadh sunset in June")
// London, 8 December 2026: about 7:52 and 15:52.
var londonCal = Calendar(identifier: .gregorian)
londonCal.timeZone = TimeZone(identifier: "Europe/London")!
let london = WarmthRules.sun(on: at(2026, 12, 8, 9, cal: londonCal), latitude: 51.5074, longitude: -0.1278, calendar: londonCal)
check(near(Double(minutes(london.sunrise, cal: londonCal)), 7 * 60 + 52, 6), "London sunrise in December (west of Greenwich)")
check(near(Double(minutes(london.sunset, cal: londonCal)), 15 * 60 + 52, 6), "London sunset in December")
// Tromsø: polar night in December, midnight sun in June.
var tromsoCal = Calendar(identifier: .gregorian)
tromsoCal.timeZone = TimeZone(identifier: "Europe/Oslo")!
check(WarmthRules.sun(on: at(2026, 12, 21, 12, cal: tromsoCal), latitude: 69.65, longitude: 18.96, calendar: tromsoCal).polar == .alwaysNight, "polar night")
check(WarmthRules.sun(on: at(2026, 6, 21, 12, cal: tromsoCal), latitude: 69.65, longitude: 18.96, calendar: tromsoCal).polar == .alwaysDay, "midnight sun")

// Schedule, in Riyadh with the recommended colours, wake at 7:00, bedtime from 22:00
var s = WarmthSettings()
s.on = true
s.latitude = 24.7136; s.longitude = 46.6753
s.wakeMinutes = 7 * 60; s.bedtimeHours = 9
func k(_ date: Date, _ set: WarmthSettings = s) -> WarmthTarget { WarmthRules.target(at: date, settings: set, calendar: riyadhCal) }

check(near(k(at(2026, 12, 8, 12)).kelvin, 6500, 1) && k(at(2026, 12, 8, 12)).phase == .day, "noon is daytime")
check(near(k(at(2026, 12, 8, 19)).kelvin, 3400, 1) && k(at(2026, 12, 8, 19)).phase == .sunset, "evening is sunset colour")
let ramping = k(at(2026, 12, 8, 17, 37)).kelvin
check(ramping > 3400 && ramping < 6500, "slow transition fades over the hour after sunset")
check(near(k(at(2026, 12, 8, 23, 30)).kelvin, 1900, 1) && k(at(2026, 12, 8, 23, 30)).phase == .bedtime, "late night is bedtime colour")
check(near(k(at(2026, 12, 9, 2)).kelvin, 1900, 1), "bedtime carries over midnight")
var early = s; early.wakeMinutes = 4 * 60
check(near(k(at(2026, 12, 9, 5, 15), early).kelvin, 3400, 1), "after wake, before sunrise: back to sunset colour")
check(near(k(at(2026, 12, 9, 9)).kelvin, 6500, 1), "morning is daytime again")
var fast = s; fast.slowTransition = false
check(near(k(at(2026, 12, 8, 17, 9), fast).kelvin, 3400, 1), "fast transition is done within a minute of sunset")

var off = s; off.on = false
check(k(at(2026, 12, 8, 23), off).isNeutral, "off means untouched")
var paused = s; paused.disabledUntil = at(2026, 12, 8, 23, 30)
check(k(at(2026, 12, 8, 23), paused).isNeutral && k(at(2026, 12, 8, 23), paused).phase == .paused, "disabled for an hour")
check(!k(at(2026, 12, 8, 23, 45), paused).isNeutral, "comes back after the hour")
check(WarmthRules.target(at: at(2026, 12, 8, 23), settings: s, pause: .init(appDisabled: true), calendar: riyadhCal).isNeutral, "an excluded app turns it off")
check(WarmthRules.target(at: at(2026, 12, 8, 23), settings: s, pause: .init(fullScreen: true), calendar: riyadhCal).isNeutral, "full screen turns it off")

var movie = s; movie.movieUntil = at(2026, 12, 9, 1)
check(near(k(at(2026, 12, 8, 23, 30), movie).kelvin, 3400, 1) && k(at(2026, 12, 8, 23, 30), movie).phase == .movie, "movie mode holds 3400K at bedtime")
check(near(k(at(2026, 12, 8, 12), movie).kelvin, 6500, 1), "movie mode never warms the daytime")

var room = s; room.darkroomAtBedtime = true; room.bedtimeDim = 0.3
check(!k(at(2026, 12, 8, 20), room).darkroom, "darkroom at bedtime waits for bedtime")
check(k(at(2026, 12, 8, 23, 30), room).darkroom && near(k(at(2026, 12, 8, 23, 30), room).dim, 0.3, 0.001), "darkroom and dimming at bedtime")
var dark = s; dark.darkroom = true; dark.dim = 0.01
check(k(at(2026, 12, 8, 12), dark).darkroom && k(at(2026, 12, 8, 12), dark).dim == 0.05, "dimming stops at 5%")

// A colour set by hand holds against the schedule, like a brightness set by hand
var held = s
held.holdK = 1000
held.holdUntil = WarmthRules.holdEnd(after: at(2026, 12, 8, 12), settings: s, calendar: riyadhCal).at
check(WarmthRules.holdEnd(after: at(2026, 12, 8, 12), settings: s, calendar: riyadhCal).name == "Sunset", "a colour set at noon holds until sunset")
check(near(k(at(2026, 12, 8, 12), held).kelvin, 1000, 1) && k(at(2026, 12, 8, 12), held).phase == .held, "noon on schedule shows the colour set by hand")
check(near(k(at(2026, 12, 8, 16, 59), held).kelvin, 1000, 1), "still held just before sunset")
check(near(k(at(2026, 12, 8, 19), held).kelvin, 3400, 1) && k(at(2026, 12, 8, 19), held).phase == .sunset, "the schedule takes over after sunset")
check(WarmthRules.holdEnd(after: at(2026, 12, 8, 19), settings: s, calendar: riyadhCal).name == "Bedtime", "a colour set in the evening holds until bedtime")
var heldNight = room
heldNight.holdK = 3000
heldNight.holdUntil = WarmthRules.holdEnd(after: at(2026, 12, 8, 23), settings: room, calendar: riyadhCal).at
let night = k(at(2026, 12, 8, 23, 30), heldNight)
check(near(night.kelvin, 3000, 1) && !night.darkroom && night.dim == 1, "at bedtime a colour set by hand wins over automatic darkroom and dimming")
check(minutes(heldNight.holdUntil) == 6 * 60 + 26 || minutes(heldNight.holdUntil) == 6 * 60 + 25, "a colour set at bedtime holds until sunrise")
var heldOff = held; heldOff.on = false
check(k(at(2026, 12, 8, 12), heldOff).isNeutral, "off still means off")
var heldPaused = held; heldPaused.disabledUntil = at(2026, 12, 8, 13)
check(k(at(2026, 12, 8, 12), heldPaused).phase == .paused, "a pause still pauses")
check(near(WarmthRules.holdEnd(after: at(2026, 12, 21, 12, cal: tromsoCal), settings: { var p = s; p.bedtimeOn = false; p.latitude = 69.65; p.longitude = 18.96; return p }(), calendar: tromsoCal).at.timeIntervalSince(at(2026, 12, 21, 12, cal: tromsoCal)), 12 * 3600, 1), "with no change coming, a hold lasts 12 hours")

// The Warmth slider: white at the left, yellow, orange, then dark red at the right
check(WarmthRules.sliderKelvin(0) == 6500 && WarmthRules.sliderKelvin(1) == 500, "slider runs from 6500K to 500K")
check(near(WarmthRules.sliderPosition(kelvin: WarmthRules.sliderKelvin(0.37)), 0.37, 0.005), "slider position and colour agree")
check(near(WarmthRules.sliderPosition(kelvin: 3400), 0.25, 0.02) && near(WarmthRules.sliderPosition(kelvin: 1900), 0.48, 0.02), "sunset a quarter along, candle about halfway")
check(WarmthRules.sliderPosition(kelvin: 9000) == 0, "bluer than normal sits at the left end")
let deep = WarmthRules.gains(kelvin: 500)
check(deep.g == 0 && deep.b == 0 && near(deep.r, 0.4, 0.001), "500K is a dark pure red")
let glow = WarmthRules.gains(kelvin: 900)
check(glow.r < 1 && glow.r > deep.r && glow.g < 0.2 && glow.b == 0, "900K is a dim red with a trace of orange")
var lastR = 2.0, redFalls = true
for kk in stride(from: 1000.0, through: 500, by: -50) { let r = WarmthRules.gains(kelvin: kk).r; if r > lastR { redFalls = false }; lastR = r }
check(redFalls, "below 1000K the red only gets darker")
check(WarmthRules.kelvinName(500) == "Deep red" && WarmthRules.kelvinName(900) == "Red glow", "names for the red end")

var soft = s; soft.softWhite = true
check(near(k(at(2026, 12, 8, 12), soft).kelvin, 4500, 1) && k(at(2026, 12, 8, 12), soft).dim < 1, "soft white warms and softens the day")

// Weekends: Riyadh weekend is Friday and Saturday. 11 Dec 2026 is a Friday.
var lazy = s; lazy.sleepInWeekends = true
check(WarmthRules.wakeMinutes(for: at(2026, 12, 10, 23), settings: lazy, calendar: riyadhCal) == 8 * 60, "Thursday night: sleep in on Friday")
check(WarmthRules.wakeMinutes(for: at(2026, 12, 12, 23), settings: lazy, calendar: riyadhCal) == 7 * 60, "Saturday night: normal Sunday wake")
check(near(k(at(2026, 12, 11, 6, 55), lazy).kelvin, 1900, 1) && near(k(at(2026, 12, 10, 7, 30), lazy).kelvin, 6500, 1), "still bedtime at 6:55 on Friday, daytime by 7:30 on Thursday")

// Times to show
let up = WarmthRules.upcoming(after: at(2026, 12, 8, 12), settings: s, calendar: riyadhCal)
check(up.map(\.0) == ["Sunset", "Bedtime", "Sunrise", "Wake"] || up.map(\.0) == ["Sunset", "Bedtime", "Wake", "Sunrise"], "upcoming events in order")
check(minutes(up.first { $0.0 == "Bedtime" }?.1) == 22 * 60, "bedtime is 9 hours before wake")
let rise = WarmthRules.nextSunrise(after: at(2026, 12, 8, 22), settings: s, calendar: riyadhCal)
check(riyadhCal.component(.day, from: rise!) == 9, "until sunrise means tomorrow's sunrise")
check(WarmthRules.kelvinName(1200) == "Ember" && WarmthRules.kelvinName(1900) == "Candle" && WarmthRules.kelvinName(6500) == "Normal", "lamp names")

// Settings saved by an older version still load
let old = Data(#"{"on":true,"dayK":6000}"#.utf8)
let loaded = try! JSONDecoder().decode(WarmthSettings.self, from: old)
check(loaded.on && loaded.dayK == 6000 && loaded.bedK == 1900 && loaded.wakeMinutes == 420, "older settings load with defaults")
let round = try! JSONDecoder().decode(WarmthSettings.self, from: JSONEncoder().encode(heldNight))
check(round == heldNight && round.holdK == 3000, "settings survive a save, a colour set by hand included")
let heldReport = Warmth.report(now: at(2026, 12, 8, 12), settings: held, calendar: riyadhCal)
check(heldReport.contains("Set by hand: 1000K") && heldReport.contains("until 17:0"), "command line report shows a colour set by hand")

// Command line report
let report = Warmth.report(now: at(2026, 12, 8, 12), settings: s, calendar: riyadhCal)
check(report.contains("Daytime") && report.contains("bedtime from 22:00") && report.contains("Sunset"), "command line report")

print(failed == 0 ? "All passed" : "\(failed) failed")
exit(failed == 0 ? 0 : 1)
