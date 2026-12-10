import Foundation

/// Warmth: a screen colour that follows the sun, like f.lux. Bluish daylight colours by day,
/// a warm sunset colour after dark, and an even warmer bedtime colour before you sleep.
///
/// This file holds only the maths and the settings, with no AppKit, so the tests can run it
/// anywhere. WarmthEngine turns the answers into the Mac's colour tables.
struct WarmthSettings: Codable, Equatable {
    var on = false

    // Colours, in kelvin
    var dayK = 6500.0
    var sunsetK = 3400.0
    var bedK = 1900.0
    var preset = "recommended"

    // Schedule
    var wakeMinutes = 7 * 60          // earliest wake time, minutes after midnight
    var bedtimeOn = true
    var bedtimeHours = 9.0            // bedtime colour starts this long before waking
    var sleepInWeekends = false       // wake an hour later on weekend mornings
    var slowTransition = true         // 60 minutes, else 20 seconds

    // Location, for sunrise and sunset
    var latitude: Double?
    var longitude: Double?
    var placeName: String?

    // Effects
    var darkroom = false              // red on black, inverted
    var darkroomAtBedtime = false
    var dim = 1.0                     // extra dimming on top of the monitor's own brightness
    var bedtimeDim = 1.0              // dimming that fades in with the bedtime colour
    var softWhite = false
    var darkThemeAtSunset = false
    var movieUntil: Date?

    // A colour picked by hand on the Warmth slider. It holds until `holdUntil`, the schedule's
    // next change (sunset, bedtime, wake or sunrise), then the schedule takes over again.
    var holdK: Double?
    var holdUntil: Date?

    // Turning it off for a while
    var disabledUntil: Date?
    var disabledApps: [String: String] = [:]   // bundle id -> app name
    var disableFullScreen = false

    var hotkeys = true

    init() {}

    // Every field is optional on the way in, so settings saved by an older version always load.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = WarmthSettings()
        on = try c.decodeIfPresent(Bool.self, forKey: .on) ?? d.on
        dayK = try c.decodeIfPresent(Double.self, forKey: .dayK) ?? d.dayK
        sunsetK = try c.decodeIfPresent(Double.self, forKey: .sunsetK) ?? d.sunsetK
        bedK = try c.decodeIfPresent(Double.self, forKey: .bedK) ?? d.bedK
        preset = try c.decodeIfPresent(String.self, forKey: .preset) ?? d.preset
        wakeMinutes = try c.decodeIfPresent(Int.self, forKey: .wakeMinutes) ?? d.wakeMinutes
        bedtimeOn = try c.decodeIfPresent(Bool.self, forKey: .bedtimeOn) ?? d.bedtimeOn
        bedtimeHours = try c.decodeIfPresent(Double.self, forKey: .bedtimeHours) ?? d.bedtimeHours
        sleepInWeekends = try c.decodeIfPresent(Bool.self, forKey: .sleepInWeekends) ?? d.sleepInWeekends
        slowTransition = try c.decodeIfPresent(Bool.self, forKey: .slowTransition) ?? d.slowTransition
        latitude = try c.decodeIfPresent(Double.self, forKey: .latitude)
        longitude = try c.decodeIfPresent(Double.self, forKey: .longitude)
        placeName = try c.decodeIfPresent(String.self, forKey: .placeName)
        darkroom = try c.decodeIfPresent(Bool.self, forKey: .darkroom) ?? d.darkroom
        darkroomAtBedtime = try c.decodeIfPresent(Bool.self, forKey: .darkroomAtBedtime) ?? d.darkroomAtBedtime
        dim = try c.decodeIfPresent(Double.self, forKey: .dim) ?? d.dim
        bedtimeDim = try c.decodeIfPresent(Double.self, forKey: .bedtimeDim) ?? d.bedtimeDim
        softWhite = try c.decodeIfPresent(Bool.self, forKey: .softWhite) ?? d.softWhite
        darkThemeAtSunset = try c.decodeIfPresent(Bool.self, forKey: .darkThemeAtSunset) ?? d.darkThemeAtSunset
        movieUntil = try c.decodeIfPresent(Date.self, forKey: .movieUntil)
        holdK = try c.decodeIfPresent(Double.self, forKey: .holdK)
        holdUntil = try c.decodeIfPresent(Date.self, forKey: .holdUntil)
        disabledUntil = try c.decodeIfPresent(Date.self, forKey: .disabledUntil)
        disabledApps = try c.decodeIfPresent([String: String].self, forKey: .disabledApps) ?? d.disabledApps
        disableFullScreen = try c.decodeIfPresent(Bool.self, forKey: .disableFullScreen) ?? d.disableFullScreen
        hotkeys = try c.decodeIfPresent(Bool.self, forKey: .hotkeys) ?? d.hotkeys
    }

    private static let key = "warmth"
    static func load() -> WarmthSettings {
        guard let data = UserDefaults.standard.data(forKey: key),
              let s = try? JSONDecoder().decode(WarmthSettings.self, from: data) else { return WarmthSettings() }
        return s
    }
    func save() {
        if let data = try? JSONEncoder().encode(self) { UserDefaults.standard.set(data, forKey: Self.key) }
    }
}

/// A named set of day, sunset and bedtime colours.
struct WarmthPreset: Identifiable, Equatable {
    let id: String
    let name: String
    let day: Double
    let sunset: Double
    let bed: Double
    let note: String

    static let all: [WarmthPreset] = [
        .init(id: "recommended", name: "Recommended", day: 6500, sunset: 3400, bed: 1900,
              note: "Normal by day, warm after sunset, very warm at bedtime."),
        .init(id: "classic", name: "Classic", day: 6500, sunset: 3400, bed: 3400,
              note: "One warm colour from sunset to morning, no extra bedtime step."),
        .init(id: "late", name: "Working late", day: 6500, sunset: 4200, bed: 3400,
              note: "Gentler evening colours for people who work at night."),
        .init(id: "fidelity", name: "Colour fidelity", day: 6500, sunset: 5000, bed: 4200,
              note: "Keeps colours close to true. For photo and design work."),
        .init(id: "eyestrain", name: "Reduce eyestrain", day: 5500, sunset: 3400, bed: 2700,
              note: "A little warmer all day, softer on the eyes."),
        .init(id: "cave", name: "Cave painting", day: 6500, sunset: 1200, bed: 1200,
              note: "Firelight orange from sunset on."),
        .init(id: "darkest", name: "Darkest", day: 6500, sunset: 1900, bed: 1200,
              note: "Candle at sunset, ember at bedtime. Pair with Darkroom at bedtime and bedtime dimming."),
    ]

    static func find(_ id: String) -> WarmthPreset? { all.first { $0.id == id } }
}

enum WarmthPhase: String {
    case day = "Daytime"
    case sunset = "Sunset"
    case bedtime = "Bedtime"
    case movie = "Movie mode"
    case held = "Set by hand"
    case paused = "Paused"
    case off = "Off"
}

/// What the screen should look like right now.
struct WarmthTarget: Equatable {
    var kelvin: Double
    var dim: Double          // 0.05...1, multiplies every channel
    var darkroom: Bool
    var phase: WarmthPhase
    var dayWeight: Double    // 1 in daylight, 0 after dark
    var bedWeight: Double    // 0 before bedtime, 1 deep in it

    static let neutral = WarmthTarget(kelvin: 6500, dim: 1, darkroom: false, phase: .off, dayWeight: 1, bedWeight: 0)
    var isNeutral: Bool { !darkroom && abs(kelvin - 6500) < 1 && dim >= 0.999 }
}

/// Sunrise and sunset on one day. Nil times with a polar flag when the sun never sets or never rises.
struct SunDay: Equatable {
    var sunrise: Date?
    var sunset: Date?
    var polar: Polar = .none
    enum Polar: Equatable { case none, alwaysDay, alwaysNight }
}

enum WarmthRules {
    /// 500 K is the far end: pure red, and dark. Below 1000 K the light fades as well, the way
    /// a dying fire goes from orange to a dim red glow.
    static let kelvinRange = 500.0...10000.0
    /// The Warmth slider runs from normal white to that dark red.
    static let sliderRange = 500.0...6500.0
    static let dimRange = 0.05...1.0
    static let movieKelvin = 3400.0
    static let movieLength: TimeInterval = 2.5 * 3600
    static let softWhiteKelvin = 4500.0
    static let nudgeStepMired = 25.0          // one shortcut press, about 200 K at sunset colours
    static let dimStep = 0.1

    // MARK: Colour

    /// Red, green and blue gains for a colour temperature, scaled so 6500 K is plain white.
    /// Below about 1900 K the blue is gone completely, which is what makes Ember so dark. Green
    /// runs out near 500 K, and below 1000 K the red itself fades to 40%, so the end is dark red.
    static func gains(kelvin: Double) -> (r: Double, g: Double, b: Double) {
        let k = min(max(kelvin, kelvinRange.lowerBound), kelvinRange.upperBound)
        let raw = blackbody(k), white = blackbody(6500)
        let glow = k >= 1000 ? 1 : 0.4 + 0.6 * (k - 500) / 500
        return (min(1, raw.r / white.r) * glow, min(1, raw.g / white.g) * glow, min(1, raw.b / white.b) * glow)
    }

    /// Where a colour sits on the Warmth slider, 0 (normal white) to 1 (dark red). Even steps
    /// in log kelvin, so yellow, orange and red each get a fair share of the travel.
    static func sliderPosition(kelvin: Double) -> Double {
        let k = min(max(kelvin, sliderRange.lowerBound), sliderRange.upperBound)
        return log(k / sliderRange.upperBound) / log(sliderRange.lowerBound / sliderRange.upperBound)
    }

    static func sliderKelvin(_ position: Double) -> Double {
        let p = min(max(position, 0), 1)
        let k = sliderRange.upperBound * pow(sliderRange.lowerBound / sliderRange.upperBound, p)
        return (k / 10).rounded() * 10
    }

    /// Tanner Helland's fit of the blackbody colour, in 0...255.
    private static func blackbody(_ kelvin: Double) -> (r: Double, g: Double, b: Double) {
        let t = kelvin / 100
        let r = t <= 66 ? 255 : 329.698727446 * pow(t - 60, -0.1332047592)
        let g = t <= 66 ? 99.4708025861 * log(t) - 161.1195681661 : 288.1221695283 * pow(t - 60, -0.0755148492)
        let b = t >= 66 ? 255 : (t <= 19 ? 0 : 138.5177312231 * log(t - 10) - 305.0447927307)
        func c(_ v: Double) -> Double { min(max(v, 0), 255) }
        return (c(r), c(g), c(b))
    }

    static func mired(_ k: Double) -> Double { 1_000_000 / k }

    /// Blends two colours the way the eye sees it (in mireds), w = 0 gives a, w = 1 gives b.
    static func mix(_ a: Double, _ b: Double, _ w: Double) -> Double {
        let w = min(max(w, 0), 1)
        return 1_000_000 / (mired(a) * (1 - w) + mired(b) * w)
    }

    static func clampK(_ k: Double) -> Double { min(max(k, kelvinRange.lowerBound), kelvinRange.upperBound) }
    static func clampDim(_ d: Double) -> Double { min(max(d, dimRange.lowerBound), dimRange.upperBound) }

    /// One channel of the colour table. `base` is the display's own table (its calibration),
    /// so the warm colour sits on top of it instead of replacing it.
    /// Darkroom shows the picture inverted in red only: black page, red text.
    static func channel(base: [Float], gain: Double, dim: Double, darkroom: Bool, isRed: Bool) -> [Float] {
        let n = base.count
        guard n > 0 else { return [] }
        if darkroom {
            guard isRed else { return Array(repeating: 0, count: n) }
            return (0..<n).map { i in Float(Double(base[n - 1 - i]) * dim) }
        }
        return base.map { Float(Double($0) * gain * dim) }
    }

    // MARK: Sun

    /// Sunrise and sunset for the calendar day that contains `day`, in the calendar's time zone.
    /// The standard sunrise equation, good to about a minute away from the poles.
    static func sun(on day: Date, latitude: Double, longitude: Double, calendar: Calendar = .current) -> SunDay {
        let rad = Double.pi / 180
        let noon = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: day) ?? day
        let jdNoon = noon.timeIntervalSince1970 / 86400 + 2440587.5
        let n = (jdNoon - 2451545.0 + longitude / 360).rounded()
        let jStar = n - longitude / 360
        let m = (357.5291 + 0.98560028 * jStar).truncatingRemainder(dividingBy: 360)
        let cEq = 1.9148 * sin(m * rad) + 0.0200 * sin(2 * m * rad) + 0.0003 * sin(3 * m * rad)
        let lambda = (m + cEq + 180 + 102.9372).truncatingRemainder(dividingBy: 360)
        let transit = 2451545.0 + jStar + 0.0053 * sin(m * rad) - 0.0069 * sin(2 * lambda * rad)
        let sinDec = sin(lambda * rad) * sin(23.4397 * rad)
        let cosDec = cos(asin(sinDec))
        let cosOmega = (sin(-0.833 * rad) - sin(latitude * rad) * sinDec) / (cos(latitude * rad) * cosDec)
        if cosOmega < -1 { return SunDay(polar: .alwaysDay) }
        if cosOmega > 1 { return SunDay(polar: .alwaysNight) }
        let omega = acos(cosOmega) / rad
        func date(_ jd: Double) -> Date { Date(timeIntervalSince1970: (jd - 2440587.5) * 86400) }
        return SunDay(sunrise: date(transit - omega / 360), sunset: date(transit + omega / 360))
    }

    /// Sun times to use: the real ones with a location, else 6:00 and 18:00.
    static func sun(on day: Date, settings s: WarmthSettings, calendar: Calendar = .current) -> SunDay {
        if let lat = s.latitude, let lon = s.longitude { return sun(on: day, latitude: lat, longitude: lon, calendar: calendar) }
        let rise = calendar.date(bySettingHour: 6, minute: 0, second: 0, of: day)
        let set = calendar.date(bySettingHour: 18, minute: 0, second: 0, of: day)
        return SunDay(sunrise: rise, sunset: set)
    }

    // MARK: Schedule

    static func transitionSeconds(_ s: WarmthSettings) -> TimeInterval { s.slowTransition ? 3600 : 20 }

    /// Eases a 0...1 ramp so the change is gentle at both ends.
    static func smooth(_ x: Double) -> Double {
        let x = min(max(x, 0), 1)
        return x * x * (3 - 2 * x)
    }

    /// 1 in daylight, 0 after dark. Full daylight colour by sunrise, sunset colour reached one
    /// transition after sunset.
    static func dayWeight(at t: Date, sun: SunDay, transition: TimeInterval) -> Double {
        switch sun.polar {
        case .alwaysDay: return 1
        case .alwaysNight: return 0
        case .none: break
        }
        guard let rise = sun.sunrise, let set = sun.sunset else { return 1 }
        let up = smooth((t.timeIntervalSince(rise) + transition) / transition)
        let down = smooth(t.timeIntervalSince(set) / transition)
        return up * (1 - down)
    }

    /// Wake time that applies to the morning after (or of) `t`. With sleep-in, an hour later on
    /// weekend mornings. Weekends follow the Mac's region, so Friday and Saturday in Saudi Arabia.
    static func wakeMinutes(for t: Date, settings s: WarmthSettings, calendar: Calendar = .current) -> Int {
        guard s.sleepInWeekends else { return s.wakeMinutes }
        let minutes = calendar.component(.hour, from: t) * 60 + calendar.component(.minute, from: t)
        let morning = minutes < 12 * 60 ? t : (calendar.date(byAdding: .day, value: 1, to: t) ?? t)
        return calendar.isDateInWeekend(morning) ? s.wakeMinutes + 60 : s.wakeMinutes
    }

    /// 0 outside bedtime, rising to 1 one transition after bedtime starts, back to 0 by wake time.
    static func bedWeight(at t: Date, settings s: WarmthSettings, calendar: Calendar = .current) -> Double {
        guard s.bedtimeOn, s.bedtimeHours > 0 else { return 0 }
        let wake = Double(wakeMinutes(for: t, settings: s, calendar: calendar))
        let length = min(s.bedtimeHours, 23) * 60
        let start = (wake - length).truncatingRemainder(dividingBy: 1440) + (wake - length < 0 ? 1440 : 0)
        let now = Double(calendar.component(.hour, from: t) * 60 + calendar.component(.minute, from: t))
            + Double(calendar.component(.second, from: t)) / 60
        var since = (now - start).truncatingRemainder(dividingBy: 1440)
        if since < 0 { since += 1440 }
        guard since < length else { return 0 }
        let ramp = max(transitionSeconds(s) / 60, 0.2)
        return smooth(since / ramp) * smooth((length - since) / ramp)
    }

    /// Why Warmth is standing aside right now, or nil when it is working.
    struct Pause: Equatable {
        var appDisabled = false
        var fullScreen = false
    }

    /// True while a colour picked by hand is holding off the schedule.
    static func holding(_ s: WarmthSettings, at t: Date) -> Bool {
        guard s.holdK != nil, let until = s.holdUntil else { return false }
        return until > t
    }

    /// When a colour picked now should give way to the schedule: its next change (sunset,
    /// bedtime, wake or sunrise), the same rule as the brightness schedule. Twelve hours at most.
    static func holdEnd(after t: Date, settings s: WarmthSettings, calendar: Calendar = .current) -> (name: String, at: Date) {
        if let next = upcoming(after: t.addingTimeInterval(60), settings: s, calendar: calendar).first,
           next.1.timeIntervalSince(t) <= 12 * 3600 { return (next.0, next.1) }
        return ("Later", t.addingTimeInterval(12 * 3600))
    }

    /// The colour, dimming and darkroom wanted at `t`. A colour picked by hand wins over the
    /// schedule until its hold ends, and the schedule's own bedtime dimming and darkroom wait too.
    static func target(at t: Date, settings s: WarmthSettings, pause: Pause = Pause(),
                       calendar: Calendar = .current) -> WarmthTarget {
        guard s.on else { return .neutral }
        if let until = s.disabledUntil, until > t {
            var n = WarmthTarget.neutral; n.phase = .paused; return n
        }
        if pause.appDisabled || pause.fullScreen {
            var n = WarmthTarget.neutral; n.phase = .paused; return n
        }
        let transition = transitionSeconds(s)
        let dw = dayWeight(at: t, sun: sun(on: t, settings: s, calendar: calendar), transition: transition)
        let bw = bedWeight(at: t, settings: s, calendar: calendar)

        let day = s.softWhite ? min(s.dayK, softWhiteKelvin) : s.dayK
        var k = mix(s.sunsetK, day, dw)
        if s.bedK < k { k = mix(k, s.bedK, bw) }
        var dim = s.dim * (1 + (s.bedtimeDim - 1) * bw)
        if s.softWhite { dim *= 1 - 0.1 * dw }
        var darkroom = s.darkroom || (s.darkroomAtBedtime && bw >= 0.999)
        var phase: WarmthPhase = bw >= 0.5 ? .bedtime : (dw >= 0.5 ? .day : .sunset)

        if let until = s.movieUntil, until > t {
            k = max(k, movieKelvin)
            darkroom = false
            phase = .movie
        }
        if holding(s, at: t), let held = s.holdK {
            k = held
            dim = s.dim
            darkroom = s.darkroom
            phase = .held
        }
        dim = clampDim(dim)
        return WarmthTarget(kelvin: clampK(k), dim: dim, darkroom: darkroom, phase: phase, dayWeight: dw, bedWeight: bw)
    }

    // MARK: Times to show

    /// The next sunrise after `t`. Nil in polar night or day.
    static func nextSunrise(after t: Date, settings s: WarmthSettings, calendar: Calendar = .current) -> Date? {
        for offset in 0...2 {
            guard let day = calendar.date(byAdding: .day, value: offset, to: t) else { continue }
            if let r = sun(on: day, settings: s, calendar: calendar).sunrise, r > t { return r }
        }
        return nil
    }

    /// Bedtime start and wake time on the night that starts on `day`.
    static func bedtime(on day: Date, settings s: WarmthSettings, calendar: Calendar = .current) -> (start: Date, wake: Date)? {
        let startOfDay = calendar.startOfDay(for: day)
        guard let nextMorning = calendar.date(byAdding: .day, value: 1, to: startOfDay) else { return nil }
        let wakeMin = wakeMinutes(for: nextMorning, settings: s, calendar: calendar)
        let wake = nextMorning.addingTimeInterval(Double(wakeMin) * 60)
        return (wake.addingTimeInterval(-s.bedtimeHours * 3600), wake)
    }

    /// The coming changes, soonest first: sunset, bedtime, wake and sunrise within a day.
    static func upcoming(after t: Date, settings s: WarmthSettings, calendar: Calendar = .current) -> [(String, Date)] {
        var out: [(String, Date)] = []
        for offset in -1...1 {
            guard let day = calendar.date(byAdding: .day, value: offset, to: t) else { continue }
            let sd = sun(on: day, settings: s, calendar: calendar)
            if let r = sd.sunrise { out.append(("Sunrise", r)) }
            if let st = sd.sunset { out.append(("Sunset", st)) }
            if s.bedtimeOn, let b = bedtime(on: day, settings: s, calendar: calendar) {
                out.append(("Bedtime", b.start))
                out.append(("Wake", b.wake))
            }
        }
        let horizon = t.addingTimeInterval(24 * 3600)
        return out.filter { $0.1 > t && $0.1 <= horizon }.sorted { $0.1 < $1.1 }
    }

    static func kelvinLabel(_ k: Double) -> String { "\(Int((k / 100).rounded()) * 100)K" }

    /// Plain names for colour temperatures, the ones lamps are sold by.
    static func kelvinName(_ k: Double) -> String {
        switch k {
        case ..<800: return "Deep red"
        case ..<1000: return "Red glow"
        case ..<1500: return "Ember"
        case ..<2100: return "Candle"
        case ..<2500: return "Warm incandescent"
        case ..<3000: return "Incandescent"
        case ..<3800: return "Halogen"
        case ..<4600: return "Fluorescent"
        case ..<5800: return "Daylight"
        case ..<7000: return "Normal"
        default: return "Blue sky"
        }
    }

    static func clock(_ minutes: Int) -> String {
        let m = ((minutes % 1440) + 1440) % 1440
        return String(format: "%d:%02d", m / 60, m % 60)
    }
}

/// Text report for the command line: `MonitorPilot warmth`.
enum Warmth {
    static func report(now: Date = Date(), settings s: WarmthSettings = .load(), calendar: Calendar = .current) -> String {
        let f = DateFormatter()
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.dateFormat = "HH:mm"
        func k(_ v: Double) -> String { "\(WarmthRules.kelvinLabel(v)) (\(WarmthRules.kelvinName(v)))" }
        var lines: [String] = []
        let t = WarmthRules.target(at: now, settings: s, calendar: calendar)
        lines.append("Warmth is \(s.on ? "on" : "off")" + (s.on ? ": \(t.phase.rawValue), \(k(t.kelvin))" : ""))
        if t.darkroom { lines.append("Darkroom: on") }
        if t.dim < 0.995 { lines.append("Light: \(Int((t.dim * 100).rounded()))%") }
        lines.append("Colours: day \(k(s.dayK)), sunset \(k(s.sunsetK))" + (s.bedtimeOn ? ", bedtime \(k(s.bedK))" : ", no bedtime colour"))
        if let lat = s.latitude, let lon = s.longitude {
            lines.append(String(format: "Location: %@ (%.4f, %.4f)", s.placeName ?? "set", lat, lon))
        } else {
            lines.append("Location: not set, using 06:00 sunrise and 18:00 sunset")
        }
        let sun = WarmthRules.sun(on: now, settings: s, calendar: calendar)
        switch sun.polar {
        case .alwaysDay: lines.append("Sun: up all day")
        case .alwaysNight: lines.append("Sun: down all day")
        case .none: lines.append("Sun: rises \(sun.sunrise.map(f.string) ?? "-"), sets \(sun.sunset.map(f.string) ?? "-")")
        }
        if s.bedtimeOn, let b = WarmthRules.bedtime(on: now, settings: s, calendar: calendar) {
            lines.append("Tonight: bedtime from \(f.string(from: b.start)), wake at \(f.string(from: b.wake))")
        }
        lines.append("Transition: \(s.slowTransition ? "slow (60 minutes)" : "fast (20 seconds)")")
        if let d = s.disabledUntil, d > now { lines.append("Paused until \(f.string(from: d))") }
        if let m = s.movieUntil, m > now { lines.append("Movie mode until \(f.string(from: m))") }
        if WarmthRules.holding(s, at: now), let hk = s.holdK, let hu = s.holdUntil {
            lines.append("Set by hand: \(k(hk)) until \(f.string(from: hu)), then the schedule")
        }
        if !s.disabledApps.isEmpty { lines.append("Off for: " + s.disabledApps.values.sorted().joined(separator: ", ")) }
        lines.append("Next 24 hours:")
        for (name, at) in WarmthRules.upcoming(after: now, settings: s, calendar: calendar) {
            var on = s; on.on = true; on.disabledUntil = nil; on.movieUntil = nil; on.holdK = nil
            let after = WarmthRules.target(at: at.addingTimeInterval(WarmthRules.transitionSeconds(s) + 60), settings: on, calendar: calendar)
            lines.append("  \(f.string(from: at))  \(name.padding(toLength: 8, withPad: " ", startingAt: 0)) then \(k(after.kelvin))\(after.darkroom ? ", darkroom" : "")")
        }
        return lines.joined(separator: "\n")
    }
}
