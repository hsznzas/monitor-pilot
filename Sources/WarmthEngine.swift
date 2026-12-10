import AppKit
import Carbon.HIToolbox
import CoreGraphics
import CoreLocation

/// Runs Warmth: works out the colour for this moment (WarmthRules) and puts it on every screen
/// through the Mac's colour tables, the same way f.lux does. It sits on top of each display's
/// own calibration, so nothing about the monitor itself changes, and quitting the app puts the
/// screens straight back.
///
/// This is separate from Reduce White Point, which works inside the monitor.
@MainActor
final class WarmthController: ObservableObject {
    @Published var settings = WarmthSettings.load() {
        didSet {
            guard settings != oldValue else { return }
            settings.save()
            if settings.hotkeys != oldValue.hotkeys { onHotkeysChanged() }
            if settings.on && !oldValue.on { lastDarkTheme = nil }
            evaluateSoon()
        }
    }
    /// What Warmth wants on screen now.
    @Published private(set) var target = WarmthTarget.neutral
    @Published private(set) var pause = WarmthRules.Pause()
    @Published private(set) var frontAppName: String?
    private var frontBundle: String?

    var log: @MainActor (String) -> Void = { _ in }
    /// Called when the shortcut switch flips, so every app shortcut is registered again.
    var onHotkeysChanged: @MainActor () -> Void = {}

    private struct Tables { var r: [Float]; var g: [Float]; var b: [Float] }
    private var bases: [CGDirectDisplayID: Tables] = [:]
    private var onScreen: WarmthTarget?          // nil = the displays' own colours
    private var timer: Timer?
    private var animTimer: Timer?
    private var animFrom = WarmthTarget.neutral
    private var animTo = WarmthTarget.neutral
    private var animStart = Date()
    private var ticks = 0
    private var evaluatePending = false
    private var previewK: Double?
    private var previewUntil: Date?
    private var lastDarkTheme: Bool?
    private var observers: [NSObjectProtocol] = []
    private var started = false
    private let locator = LocationFinder()

    /// Works out the status straight away, so the page reads right even before start()
    /// (and in snapshots). Nothing touches the screens until start().
    init() {
        target = WarmthRules.target(at: Date(), settings: settings)
    }

    // MARK: Life

    func start() {
        guard !started else { return }
        started = true
        let ws = NSWorkspace.shared.notificationCenter
        observers.append(ws.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.evaluate() }
        })
        observers.append(ws.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.evaluate() }
        })
        observers.append(ws.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.displaysChanged() }
        })
        observers.append(ws.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.displaysChanged() }
        })
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.displaysChanged() }
        })
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        evaluate(animated: false)
    }

    /// Puts every screen back to its own colours. Called on quit.
    func stop() {
        timer?.invalidate(); timer = nil
        stopAnimation()
        CGDisplayRestoreColorSyncSettings()
        onScreen = nil
    }

    private func tick() {
        ticks += 1
        evaluate()
        // macOS can reset the tables on its own (a new colour profile, screen sharing), so put
        // ours back now and then even when nothing changed.
        if ticks % 15 == 0, animTimer == nil, let shown = onScreen { write(shown) }
    }

    private func evaluateSoon() {
        guard !evaluatePending else { return }
        evaluatePending = true
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                self?.evaluatePending = false
                self?.evaluate()
            }
        }
    }

    /// A new screen, a wake or a resolution change: start again from each display's own colours.
    private func displaysChanged() {
        stopAnimation()
        CGDisplayRestoreColorSyncSettings()
        bases = [:]
        onScreen = nil
        // macOS is often still settling the displays, so look again shortly as well.
        evaluate(animated: false)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                CGDisplayRestoreColorSyncSettings()
                self.bases = [:]
                self.onScreen = nil
                self.evaluate(animated: false)
            }
        }
    }

    // MARK: Working out the colour

    func evaluate(animated: Bool = true) {
        let now = Date()
        // Timed modes end on their own.
        if let m = settings.movieUntil, m <= now { settings.movieUntil = nil; log("Warmth: movie mode ended") }
        if let d = settings.disabledUntil, d <= now { settings.disabledUntil = nil; log("Warmth: back on") }
        if let h = settings.holdUntil, h <= now {
            settings.holdK = nil; settings.holdUntil = nil
            log("Warmth: back on schedule after a colour set by hand")
        }
        updatePause()

        var t = WarmthRules.target(at: now, settings: settings, pause: pause)
        if let k = previewK, let until = previewUntil {
            if until > now, settings.on, t.phase != .paused {
                t.kelvin = k; t.darkroom = false
            } else {
                previewK = nil; previewUntil = nil
            }
        }
        updateDarkTheme(t)
        show(t, animated: animated)
    }

    private func updatePause() {
        let front = NSWorkspace.shared.frontmostApplication
        let bundle = front?.bundleIdentifier ?? ""
        var p = WarmthRules.Pause()
        p.appDisabled = settings.disabledApps[bundle] != nil
        p.fullScreen = settings.disableFullScreen && Self.frontAppIsFullScreen(pid: front?.processIdentifier)
        if p != pause { pause = p }
        // Remember the last app other than this one, so "pause for this app" from the menu bar
        // panel means the app you were using, not Monitor Pilot.
        if let front, let id = front.bundleIdentifier, id != Bundle.main.bundleIdentifier, id != frontBundle {
            frontBundle = id
            frontAppName = front.localizedName ?? id
        }
    }

    /// True when the front app has a window covering a whole screen (a full-screen video,
    /// game or presentation). Window sizes need no permission.
    static func frontAppIsFullScreen(pid: pid_t?) -> Bool {
        guard let pid, pid != ProcessInfo.processInfo.processIdentifier,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
        else { return false }
        let screens = NSScreen.screens.map(\.frame.size)
        for w in list {
            guard (w[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == pid,
                  (w[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
                  let dict = w[kCGWindowBounds as String] as? NSDictionary,
                  let r = CGRect(dictionaryRepresentation: dict as CFDictionary) else { continue }
            if screens.contains(where: { abs($0.width - r.width) < 2 && abs($0.height - r.height) < 2 }) { return true }
        }
        return false
    }

    // MARK: Putting it on screen

    private func show(_ t: WarmthTarget, animated: Bool) {
        if t != target { target = t }
        if animTimer != nil {
            // Already fading: keep going, but towards the new target.
            if t != animTo { animFrom = current(); animTo = t; animStart = Date() }
            return
        }
        let from = onScreen ?? .neutral
        if from == t && onScreen != nil { return }
        if from.isNeutral && t.isNeutral { if onScreen != nil { write(t) }; return }
        guard animated, Self.bigChange(from, t) else { write(t); return }
        animFrom = from
        animTo = t
        animStart = Date()
        animTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.animationStep() }
        }
    }

    private static let fadeTime = 0.6

    private static func bigChange(_ a: WarmthTarget, _ b: WarmthTarget) -> Bool {
        a.darkroom != b.darkroom
            || abs(WarmthRules.mired(a.kelvin) - WarmthRules.mired(b.kelvin)) > 20
            || abs(a.dim - b.dim) > 0.04
    }

    private func current() -> WarmthTarget {
        let p = min(1, Date().timeIntervalSince(animStart) / Self.fadeTime)
        return blend(WarmthRules.smooth(p))
    }

    private func blend(_ e: Double) -> WarmthTarget {
        var mid = animTo
        mid.kelvin = WarmthRules.mix(animFrom.kelvin, animTo.kelvin, e)
        mid.dim = animFrom.dim + (animTo.dim - animFrom.dim) * e
        if animFrom.darkroom != animTo.darkroom {
            // Fade to black, flip into or out of darkroom, fade back up, so it never flashes.
            mid.darkroom = e < 0.5 ? animFrom.darkroom : animTo.darkroom
            mid.dim *= abs(1 - 2 * e)
        }
        return mid
    }

    private func animationStep() {
        let p = min(1, Date().timeIntervalSince(animStart) / Self.fadeTime)
        if p >= 1 {
            stopAnimation()
            write(animTo)
        } else {
            write(blend(WarmthRules.smooth(p)))
        }
    }

    private func stopAnimation() {
        animTimer?.invalidate()
        animTimer = nil
    }

    private func write(_ t: WarmthTarget) {
        if t.isNeutral {
            if onScreen != nil { CGDisplayRestoreColorSyncSettings() }
            onScreen = nil
            return
        }
        let g = WarmthRules.gains(kelvin: t.kelvin)
        for id in Self.activeDisplays() {
            let base = baseTables(id)
            let r = WarmthRules.channel(base: base.r, gain: g.r, dim: t.dim, darkroom: t.darkroom, isRed: true)
            let gr = WarmthRules.channel(base: base.g, gain: g.g, dim: t.dim, darkroom: t.darkroom, isRed: false)
            let b = WarmthRules.channel(base: base.b, gain: g.b, dim: t.dim, darkroom: t.darkroom, isRed: false)
            _ = CGSetDisplayTransferByTable(id, UInt32(r.count), r, gr, b)
        }
        onScreen = t
    }

    /// The display's own table (its calibration), read before Warmth ever touches it.
    private func baseTables(_ id: CGDirectDisplayID) -> Tables {
        if let b = bases[id] { return b }
        let capacity = Int(CGDisplayGammaTableCapacity(id))
        let n = min(max(capacity, 256), 1024)
        var r = [CGGammaValue](repeating: 0, count: n)
        var g = [CGGammaValue](repeating: 0, count: n)
        var b = [CGGammaValue](repeating: 0, count: n)
        var count: UInt32 = 0
        let table: Tables
        if CGGetDisplayTransferByTable(id, UInt32(n), &r, &g, &b, &count) == .success, count > 1 {
            let c = Int(count)
            table = Tables(r: Array(r.prefix(c)), g: Array(g.prefix(c)), b: Array(b.prefix(c)))
        } else {
            let line = (0..<256).map { Float($0) / 255 }
            table = Tables(r: line, g: line, b: line)
        }
        bases[id] = table
        return table
    }

    static func activeDisplays() -> [CGDirectDisplayID] {
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 else { return [] }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetActiveDisplayList(count, &ids, &count) == .success else { return [] }
        return Array(ids.prefix(Int(count)))
    }

    // MARK: Dark theme at sunset

    private func updateDarkTheme(_ t: WarmthTarget) {
        guard settings.on, settings.darkThemeAtSunset, t.phase != .paused else { return }
        let dark = t.dayWeight < 0.5
        guard dark != lastDarkTheme else { return }
        lastDarkTheme = dark
        // Only on a change, so switching the theme by hand in between is left alone.
        let script = "tell application \"System Events\" to tell appearance preferences to set dark mode to \(dark)"
        var error: NSDictionary?
        _ = NSAppleScript(source: script)?.executeAndReturnError(&error)
        if let error {
            log("Warmth: could not change the dark theme. Allow Monitor Pilot to control System Events in System Settings › Privacy & Security › Automation. (\(error[NSAppleScript.errorMessage] ?? error))")
        } else {
            log("Warmth: \(dark ? "dark" : "light") theme for \(dark ? "the evening" : "the day")")
        }
    }

    // MARK: Actions

    func setOn(_ on: Bool) {
        var s = settings
        s.on = on
        if !on { s.holdK = nil; s.holdUntil = nil }
        settings = s
        log("Warmth " + (on ? "on" : "off"))
    }

    // MARK: Colour by hand

    /// A colour picked by hand (the Warmth slider, the shortcuts, a link). It shows at once and
    /// holds until the schedule's next change, like a brightness set by hand. Turns Warmth on,
    /// and ends a pause, movie mode and darkroom, since you asked to see this colour.
    func setWarmth(kelvin: Double) {
        let now = Date()
        let k = WarmthRules.clampK(kelvin)
        var s = settings
        let fresh = !WarmthRules.holding(s, at: now)
        s.on = true
        s.disabledUntil = nil
        s.movieUntil = nil
        s.darkroom = false
        s.holdK = k
        if fresh || s.holdUntil == nil { s.holdUntil = WarmthRules.holdEnd(after: now, settings: s).at }
        previewK = nil; previewUntil = nil
        settings = s
        // Straight onto the screen while the slider moves, no fade.
        evaluate(animated: false)
        if fresh, let until = s.holdUntil {
            log("Warmth: \(WarmthRules.kelvinLabel(k)) set by hand, the schedule takes over at \(Self.time(until))")
        }
    }

    /// Ends a colour set by hand now and goes back to the schedule's colour.
    func resumeSchedule() {
        var s = settings
        s.holdK = nil
        s.holdUntil = nil
        settings = s
        log("Warmth: back on schedule")
        evaluate()
    }

    var isHeld: Bool { WarmthRules.holding(settings, at: Date()) }

    /// "Set by hand until 17:05, then Sunset colours"
    var holdLine: String? {
        guard settings.on, let until = settings.holdUntil, isHeld else { return nil }
        let next = WarmthRules.upcoming(after: until.addingTimeInterval(-1), settings: settings).first
        let name = next.map { abs($0.1.timeIntervalSince(until)) < 61 ? " (\($0.0.lowercased()))" : "" } ?? ""
        return "Set by hand until \(Self.time(until))\(name), then the schedule"
    }

    func applyPreset(_ id: String) {
        guard let p = WarmthPreset.find(id) else { return }
        var s = settings
        s.preset = p.id
        s.dayK = p.day; s.sunsetK = p.sunset; s.bedK = p.bed
        settings = s
        log("Warmth: \(p.name) colours")
    }

    /// Shows a colour for a moment while a slider moves, so you see what you are choosing.
    func preview(kelvin: Double) {
        previewK = kelvin
        previewUntil = Date().addingTimeInterval(1.5)
        evaluateSoon()
    }

    func toggleDarkroom() {
        settings.darkroom.toggle()
        log("Warmth: darkroom " + (settings.darkroom ? "on" : "off"))
    }

    /// The darkest the screen can go: darkroom (red on black) at the lowest light.
    func darkest() {
        var s = settings
        s.on = true
        s.disabledUntil = nil
        s.movieUntil = nil
        s.darkroom = true
        s.dim = WarmthRules.dimRange.lowerBound
        settings = s
        log("Warmth: darkest (darkroom at \(Int(s.dim * 100))%)")
    }

    func toggleMovie() {
        if settings.movieUntil != nil {
            settings.movieUntil = nil
            log("Warmth: movie mode off")
        } else {
            var s = settings
            s.movieUntil = Date().addingTimeInterval(WarmthRules.movieLength)
            s.holdK = nil; s.holdUntil = nil
            settings = s
            log("Warmth: movie mode for 2.5 hours")
        }
    }

    func disableForAnHour() {
        settings.disabledUntil = Date().addingTimeInterval(3600)
        log("Warmth: off for an hour")
    }

    func disableUntilSunrise() {
        settings.disabledUntil = WarmthRules.nextSunrise(after: Date(), settings: settings)
            ?? Date().addingTimeInterval(12 * 3600)
        log("Warmth: off until sunrise")
    }

    func resume() {
        settings.disabledUntil = nil
        log("Warmth: resumed")
    }

    /// Toggle used by the shortcut and link: pause for an hour, or come back early.
    func toggleHour() {
        if settings.disabledUntil != nil { resume() } else { disableForAnHour() }
    }

    /// One step warmer or cooler from what is on screen now, held like the slider.
    func nudge(warmer: Bool) {
        var awake = settings
        awake.on = true
        awake.disabledUntil = nil
        let from = WarmthRules.target(at: Date(), settings: awake, pause: WarmthRules.Pause()).kelvin
        let m = WarmthRules.mired(from) + (warmer ? 1 : -1) * WarmthRules.nudgeStepMired
        setWarmth(kelvin: 1_000_000 / max(m, 1))
    }

    /// One colour until the schedule's next change (for links like warmth/2700).
    func hold(kelvin: Double) { setWarmth(kelvin: kelvin) }

    func changeDim(by step: Double) {
        if !settings.on { settings.on = true }
        settings.dim = WarmthRules.clampDim(((settings.dim + step) * 100).rounded() / 100)
    }

    func addDisabledApp(bundle: String, name: String) { settings.disabledApps[bundle] = name }
    func removeDisabledApp(_ bundle: String) { settings.disabledApps[bundle] = nil }

    /// Pauses for the app in front (the menu bar app itself never counts).
    func disableForFrontApp() {
        guard let id = frontBundle else { return }
        addDisabledApp(bundle: id, name: frontAppName ?? id)
        log("Warmth: off while \(frontAppName ?? id) is in front")
    }

    // MARK: Shortcuts

    static let shortcutList: [(String, String)] = [
        ("⌃⌥⌘↓", "Warmer (holds until the next sunset, bedtime or sunrise)"),
        ("⌃⌥⌘↑", "Cooler"),
        ("⌃⌥⇧⌘↓", "Dimmer"),
        ("⌃⌥⇧⌘↑", "Brighter"),
        ("⌃⌥⌘D", "Darkroom on or off"),
        ("⌃⌥⌘M", "Movie mode on or off"),
        ("⌃⌥⌘W", "Off for an hour, or back on"),
    ]

    /// Called from Automation.reloadHotkeys, which clears every shortcut first.
    func registerHotkeys() {
        guard settings.hotkeys else { return }
        let mod = controlKey | optionKey | cmdKey
        let keys: [(Int, Int, @MainActor (WarmthController) -> Void)] = [
            (kVK_DownArrow, mod, { $0.nudge(warmer: true) }),
            (kVK_UpArrow, mod, { $0.nudge(warmer: false) }),
            (kVK_DownArrow, mod | shiftKey, { $0.changeDim(by: -WarmthRules.dimStep) }),
            (kVK_UpArrow, mod | shiftKey, { $0.changeDim(by: WarmthRules.dimStep) }),
            (kVK_ANSI_D, mod, { $0.toggleDarkroom() }),
            (kVK_ANSI_M, mod, { $0.toggleMovie() }),
            (kVK_ANSI_W, mod, { $0.toggleHour() }),
        ]
        var taken: [String] = []
        for (i, (key, mods, action)) in keys.enumerated() {
            let ok = Hotkeys.shared.register(key, mods) { [weak self] in
                guard let me = self else { return }
                Task { @MainActor in action(me) }
            }
            if !ok { taken.append(Self.shortcutList[i].0) }
        }
        log(taken.isEmpty ? "Shortcuts ready: Warmth (⌃⌥⌘ arrows, D, M, W)" : "Warmth shortcuts taken by another app: " + taken.joined(separator: " "))
    }

    // MARK: Location

    @Published private(set) var locating = false
    @Published private(set) var locationMessage: String?

    func findPlace(_ text: String) {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }
        locating = true
        locationMessage = nil
        CLGeocoder().geocodeAddressString(query) { [weak self] marks, error in
            Task { @MainActor in
                guard let self else { return }
                self.locating = false
                guard let mark = marks?.first, let loc = mark.location else {
                    self.locationMessage = "Could not find \(query). Try a city and country, like Riyadh, Saudi Arabia."
                    return
                }
                self.setLocation(loc.coordinate, name: Self.placeName(mark) ?? query)
            }
        }
    }

    func useCurrentLocation() {
        locating = true
        locationMessage = "Asking macOS where this Mac is…"
        locator.find { [weak self] loc, problem in
            Task { @MainActor in
                guard let self else { return }
                guard let loc else {
                    self.locating = false
                    self.locationMessage = problem ?? "Could not get your location. Type your city instead."
                    return
                }
                CLGeocoder().reverseGeocodeLocation(loc) { marks, _ in
                    Task { @MainActor in
                        self.locating = false
                        self.setLocation(loc.coordinate, name: marks?.first.flatMap(Self.placeName) ?? "Current location")
                    }
                }
            }
        }
    }

    func setLocation(_ c: CLLocationCoordinate2D, name: String) {
        var s = settings
        s.latitude = (c.latitude * 10000).rounded() / 10000
        s.longitude = (c.longitude * 10000).rounded() / 10000
        s.placeName = name
        settings = s
        locationMessage = nil
        log(String(format: "Warmth: location set to %@ (%.3f, %.3f)", name, c.latitude, c.longitude))
    }

    nonisolated private static func placeName(_ m: CLPlacemark) -> String? {
        let parts = [m.locality ?? m.name, m.country].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    // MARK: Words for the UI

    var statusLine: String {
        switch target.phase {
        case .off: return "Off"
        case .paused: return pauseReason
        default:
            var s = "\(WarmthRules.kelvinLabel(target.kelvin)) \(WarmthRules.kelvinName(target.kelvin)) · \(target.phase.rawValue)"
            if target.darkroom { s += " · Darkroom" }
            if target.dim < 0.995 { s += " · \(Int((target.dim * 100).rounded()))% light" }
            return s
        }
    }

    var pauseReason: String {
        if let d = settings.disabledUntil { return "Paused until \(Self.time(d))" }
        if pause.appDisabled { return "Paused while \(frontAppName ?? "this app") is in front" }
        if pause.fullScreen { return "Paused for a full-screen app" }
        return "Paused"
    }

    /// "Bedtime at 22:00, in 2 h 5 min"
    var nextLine: String? {
        let now = Date()
        guard settings.on, let next = WarmthRules.upcoming(after: now, settings: settings).first else { return nil }
        let (name, at) = next
        return "\(name) at \(Self.time(at)), in \(Self.span(at.timeIntervalSince(now)))"
    }

    nonisolated static func time(_ d: Date) -> String { d.formatted(date: .omitted, time: .shortened) }

    nonisolated static func span(_ seconds: TimeInterval) -> String {
        let m = max(0, Int((seconds / 60).rounded()))
        if m < 60 { return "\(m) min" }
        return m % 60 == 0 ? "\(m / 60) h" : "\(m / 60) h \(m % 60) min"
    }
}

/// One-shot "where is this Mac", for sunrise and sunset. Asks for permission the first time.
final class LocationFinder: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var done: ((CLLocation?, String?) -> Void)?

    func find(_ done: @escaping (CLLocation?, String?) -> Void) {
        self.done = done
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
        switch manager.authorizationStatus {
        case .denied, .restricted:
            finish(nil, "Location is off for Monitor Pilot. Turn it on in System Settings › Privacy & Security › Location Services, or type your city.")
        case .notDetermined:
            manager.requestWhenInUseAuthorization()   // the answer arrives in the delegate below
        default:
            manager.requestLocation()
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard done != nil else { return }
        switch manager.authorizationStatus {
        case .notDetermined: return
        case .denied, .restricted:
            finish(nil, "Location was not allowed. Type your city instead.")
        default:
            manager.requestLocation()
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        finish(locations.last, nil)
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        finish(nil, "Could not get your location (\(error.localizedDescription)). Type your city instead.")
    }

    private func finish(_ loc: CLLocation?, _ problem: String?) {
        let d = done
        done = nil
        d?(loc, problem)
    }
}
