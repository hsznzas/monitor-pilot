import AppKit
import Foundation

struct Scene: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var values: [String: Int] // hex code -> value
}

/// Codes a scene remembers. Only safe, user-facing settings.
let sceneCodes: [UInt8] = [0x10, 0x12, 0x14, 0x16, 0x18, 0x1A, 0x62, 0x87, 0xE2]

@MainActor
final class MonitorStore: ObservableObject {
    @Published var display: DDCDisplay?
    @Published var caps: Capabilities?
    @Published var readings: [UInt8: VCPReading] = [:]
    @Published var failures: [UInt8: String] = [:]
    @Published var status = "Looking for monitor…"
    @Published var busy = false
    @Published var lastRefresh: Date?
    @Published var scenes: [Scene] = []
    @Published var nicknames: [String: String] = [:] // "60:11" -> "Work PC"
    @Published var log: [String] = []
    @Published var settings = PilotSettings.load() { didSet { settings.save() } }
    @Published var deviceGeneration = 0
    @Published var usbEvents: [UsbEvent] = []
    /// Set when the picture moved to the other computer but the desk USB stayed here.
    @Published var usbStayedBehind = false
    @Published var seenDevices: [String: SeenDevice] = [:]
    @Published var whitePoint = WhitePoint.State.load() { didSet { whitePoint.save() } }
    @Published var whitePointBusy = false
    private var whitePointWork: DispatchWorkItem?
    /// The monitor's original preset and gains. Only touched on the io queue, so a turn-off
    /// queued behind a turn-on always sees what the turn-on recorded.
    nonisolated(unsafe) private var whiteBaseIO: WhitePoint.Base? = WhitePoint.BaseStore.load()
    private var deviceRefresh: DispatchWorkItem?
    /// f.lux-style screen colour that follows the sun. Its own object so its views redraw on their own.
    let warmth = WarmthController()
    private(set) var automation: Automation?
    private(set) var sleepTimer: SleepTimer?

    private let io = DispatchQueue(label: "ddc.io")
    private var pending: [UInt8: DispatchWorkItem] = [:]

    init() {
        scenes = Self.load("scenes") ?? []
        nicknames = Self.load("nicknames") ?? [:]
        seenDevices = Self.load("seenDevices") ?? [:]
        warmth.log = { [weak self] in self?.note($0) }
        warmth.onHotkeysChanged = { [weak self] in self?.automation?.reloadHotkeys() }
        let auto = Automation(store: self)
        automation = auto
        auto.start()
        let sleeper = SleepTimer(store: self)
        sleepTimer = sleeper
        sleeper.start()
        connect()
    }

    func devicesChanged() { deviceGeneration += 1 }

    /// Called for every USB plug or unplug. Rescans once the burst settles
    /// (a KVM switch moves many devices at once).
    func usbEvent(plugged: Bool, name: String) {
        usbEvents.insert(UsbEvent(time: Date(), name: name, plugged: plugged), at: 0)
        if usbEvents.count > 50 { usbEvents.removeLast() }
        Self.fileLog((plugged ? "Plugged in: " : "Unplugged: ") + name)
        deviceRefresh?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.devicesChanged() }
        deviceRefresh = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: item)
    }

    /// Remembers monitor devices so ones that go missing can be shown.
    func rememberPresent(_ devices: [ConnectedDevice]) {
        var seen = seenDevices
        for d in devices where d.viaMonitor && d.kind != "Hub" {
            seen[d.id] = SeenDevice(name: d.name, maker: d.maker, lastSeen: Date())
        }
        guard seen != seenDevices else { return }
        seenDevices = seen
        Self.save(seen, "seenDevices")
    }

    func forget(_ id: String) {
        seenDevices[id] = nil
        Self.save(seenDevices, "seenDevices")
    }

    /// True when the monitor is showing another computer, so the desk USB is with it.
    var kvmAway: Bool {
        guard let mine = settings.thisMacInput, let cur = readings[0x60] else { return false }
        return cur.current & 0xFF != mine
    }

    // MARK: - KVM

    /// Switches the monitor (video, and USB through the KVM) to the other computer.
    func switchToOtherComputer() {
        guard let target = settings.otherMacInput else {
            note("Pick the other computer's input in the KVM tab first")
            return
        }
        switchInput(to: target, label: settings.otherMacName)
    }

    /// One key for both directions: if the monitor shows this Mac, go to the other one, and back.
    /// From the other computer the monitor already shows it, so the same key brings you here.
    func toggleComputer() {
        let d = display
        io.async {
            // Read fresh: the input may have been changed from the monitor's buttons.
            let now = (d ?? DDCDisplay.all().first).flatMap { try? $0.read(0x60) }
            Task { @MainActor in
                if let now { self.readings[0x60] = now }
                let current = (now ?? self.readings[0x60]).map { $0.current & 0xFF }
                if let other = self.settings.otherMacInput, current == other {
                    self.switchToThisMac()
                } else {
                    self.switchToOtherComputer()
                }
            }
        }
    }

    func switchToThisMac() {
        guard let target = settings.thisMacInput else { return }
        switchInput(to: target, label: "this Mac")
    }

    /// Switches input, then reads it back to confirm the monitor really moved.
    /// A Dell drops input commands while it is still busy with a previous switch,
    /// so re-send until it confirms.
    func switchInput(to target: Int, label: String, attempt: Int = 1) {
        let maxAttempts = 4
        note(attempt == 1 ? "Switching to \(label) (\(name(code: 0x60, value: target)))"
                          : "Monitor ignored the switch, sending again (try \(attempt) of \(maxAttempts))")
        set(0x60, target, debounce: 0) { ok in
            self.io.asyncAfter(deadline: .now() + 1.8) {
                let now = (self.display ?? DDCDisplay.all().first).flatMap { try? $0.read(0x60) }
                Task { @MainActor in
                    if let now { self.readings[0x60] = now }
                    if let now, now.current & 0xFF == target {
                        self.note("Monitor is now on \(self.name(code: 0x60, value: target))")
                        self.checkUsbFollowed(target: target)
                    } else if attempt < maxAttempts {
                        self.switchInput(to: target, label: label, attempt: attempt + 1)
                    } else {
                        self.note("Monitor did not switch to \(label) after \(maxAttempts) tries" + (ok ? "" : " (could not send)"))
                    }
                }
            }
        }
    }

    /// The KVM should hand the desk USB to whichever computer is on screen.
    /// A few seconds after switching away, see if the monitor's devices are still here.
    private func checkUsbFollowed(target: Int) {
        guard target != settings.thisMacInput else { usbStayedBehind = false; return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
            let stillHere = Connections.usbDevices().contains { $0.viaMonitor && $0.kind != "Hub" }
            self.usbStayedBehind = stillHere
            if stillHere {
                self.note("The picture moved but your keyboard, mouse and webcam stayed on this Mac. Set the monitor's USB pairing (see KVM page).")
            } else {
                self.note("Desk USB moved to \(self.settings.otherMacName)")
            }
        }
    }

    func settingsJSON() -> String {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        let bundle = SettingsBundle(settings: settings, scenes: scenes, nicknames: nicknames, warmth: warmth.settings)
        return String(decoding: (try? enc.encode(bundle)) ?? Data(), as: UTF8.self)
    }

    func importSettings(_ json: String) -> Bool {
        guard let b = try? JSONDecoder().decode(SettingsBundle.self, from: Data(json.utf8)) else { return false }
        settings = b.settings
        scenes = b.scenes
        nicknames = b.nicknames
        if var w = b.warmth {
            // Timed modes belong to the Mac they were started on.
            w.movieUntil = nil
            w.disabledUntil = nil
            w.holdK = nil
            w.holdUntil = nil
            warmth.settings = w
        }
        Self.save(scenes, "scenes")
        Self.save(nicknames, "nicknames")
        automation?.reloadHotkeys()
        note("Imported settings")
        return true
    }

    // MARK: - Loading

    func connect() {
        busy = true
        status = "Looking for monitor…"
        io.async {
            let found = DDCDisplay.all().first
            guard let d = found else {
                Task { @MainActor in self.busy = false; self.status = "No external monitor found over DDC/CI." }
                return
            }
            let key = "caps:" + d.location
            var raw = UserDefaults.standard.string(forKey: key)
            if raw == nil, let fresh = try? d.capabilities() {
                raw = fresh
                UserDefaults.standard.set(fresh, forKey: key)
            }
            let caps = Capabilities(raw ?? "")
            Task { @MainActor in
                self.display = d
                self.caps = caps
                self.status = "Connected: \(caps.model ?? "monitor")"
                self.refreshAll()
                if self.settings.thisMacInput == nil, let cur = try? d.read(0x60) {
                    self.settings.thisMacInput = cur.current & 0xFF
                    self.settings.otherMacInput = caps.vcp[0x60]?.first { $0 != cur.current & 0xFF && $0 == 0x19 }
                        ?? caps.vcp[0x60]?.first { $0 != cur.current & 0xFF }
                }
            }
        }
    }

    /// Called after wake or display changes: drop the old handle and look again.
    private var lastReconnect = Date.distantPast

    func reconnect(reason: String) {
        guard Date().timeIntervalSince(lastReconnect) > 5 else { return }
        lastReconnect = Date()
        note("Reconnecting (\(reason))")
        connect()
    }

    func reloadCapabilities() {
        guard let d = display else { return }
        UserDefaults.standard.removeObject(forKey: "caps:" + d.location)
        connect()
    }

    /// Codes the main controls need. Read these first so the UI fills in fast.
    static let priority: [UInt8] = [0x10, 0x12, 0x60, 0x62, 0xE2, 0x14, 0xD6, 0xE9, 0x87, 0x16, 0x18, 0x1A, 0xCC, 0xC9, 0xC0, 0xAC, 0xAE]

    func refreshAll() {
        guard let d = display, let caps else { return }
        busy = true
        // 0xC0 (usage hours) answers on Dell even though it is missing from the caps string.
        let all = (caps.codes + [0xC0]).filter { VCPCatalog.info($0).kind != .action }
        let codes = Self.priority.filter(all.contains) + all.filter { !Self.priority.contains($0) }
        io.async {
            var dev = d
            for c in codes {
                let result = Result { try self.healing(dev) { try $0.read(c) } }
                if case .success(let (_, used)) = result { dev = used }
                Task { @MainActor in
                    switch result {
                    case .success(let (r, used)): self.adopt(used); self.readings[c] = r; self.failures[c] = nil
                    case .failure(let e): self.failures[c] = "\(e)"
                    }
                }
            }
            Task { @MainActor in
                self.busy = false
                self.lastRefresh = Date()
            }
        }
    }

    func isSupported(_ code: UInt8) -> Bool { code == 0xC0 || caps?.supports(code) == true }

    /// The monitor's I2C handle can go stale after sleep, cable changes or input switches.
    /// On failure, find the monitor again and retry once. Runs on the io queue.
    nonisolated private func healing<T>(_ d: DDCDisplay, _ body: (DDCDisplay) throws -> T) throws -> (T, DDCDisplay) {
        do {
            return (try body(d), d)
        } catch {
            guard let fresh = DDCDisplay.all().first else { throw error }
            Self.fileLog("DDC failed (\(error)), reconnected to monitor and retrying")
            return (try body(fresh), fresh)
        }
    }

    private func adopt(_ d: DDCDisplay) {
        if d !== display { display = d; note("Reconnected to monitor") }
    }

    /// One fresh read, answered on the main thread. Nil when the monitor doesn't answer.
    func readNow(_ code: UInt8, then: @escaping @MainActor (VCPReading?) -> Void) {
        let known = display
        io.async {
            let r = (known ?? DDCDisplay.all().first).flatMap { d in try? self.healing(d) { try $0.read(code) } }
            Task { @MainActor in
                if let (reading, used) = r { self.adopt(used); self.readings[code] = reading }
                then(r?.0)
            }
        }
    }

    func refresh(_ codes: [UInt8]) {
        guard let d = display else { return }
        io.async {
            var dev = d
            for c in codes {
                let result = Result { try self.healing(dev) { try $0.read(c) } }
                if case .success(let (_, used)) = result { dev = used }
                Task { @MainActor in
                    switch result {
                    case .success(let (r, used)): self.adopt(used); self.readings[c] = r; self.failures[c] = nil
                    case .failure(let e): self.failures[c] = "\(e)"
                    }
                }
            }
        }
    }

    // MARK: - Writing

    /// Debounced write so sliders don't flood the I2C bus.
    func set(_ code: UInt8, _ value: Int, debounce: Double = 0.12, then: (@MainActor (Bool) -> Void)? = nil) {
        let known = display
        if let r = readings[code] { readings[code] = VCPReading(code: code, current: value, max: r.max) }
        pending[code]?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            do {
                guard let start = known ?? DDCDisplay.all().first else { throw DDCError.badReply("no monitor found") }
                let (_, used) = try self.healing(start) { try $0.write(code, value) }
                Task { @MainActor in
                    self.adopt(used)
                    self.note(String(format: "Set %@ to %@", VCPCatalog.info(code).name, VCPCatalog.label(code, value: value)))
                    then?(true)
                }
            } catch {
                Task { @MainActor in self.note("Failed to set \(VCPCatalog.info(code).name): \(error)"); then?(false) }
            }
        }
        pending[code] = item
        io.asyncAfter(deadline: .now() + debounce, execute: item)
    }

    // MARK: - Reduce White Point

    /// Turns Reduce White Point on, off, or to a new level. Slider moves are debounced, and
    /// every change runs in order on the monitor queue, so a quick on-off-on never interleaves.
    func setWhitePoint(on: Bool, level: Int? = nil, debounce: Double = 0) {
        whitePoint.on = on
        if let level { whitePoint.level = WhitePoint.clamp(level) }
        whitePointWork?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.applyWhitePoint() }
        whitePointWork = item
        DispatchQueue.main.asyncAfter(deadline: .now() + debounce, execute: item)
    }

    private func applyWhitePoint() {
        let want = whitePoint
        let known = display
        let presets = Set(caps?.vcp[0x14] ?? [])
        whitePointBusy = true
        io.async {
            let outcome: Result<String, Error> = Result {
                guard let start = known ?? DDCDisplay.all().first else { throw DDCError.badReply("no monitor found") }
                let (msg, _) = try self.healing(start) { d -> String in
                    if want.on {
                        // Save the way back before the first write. A retry after a failed
                        // write then reuses it instead of reading the half-dimmed monitor.
                        let base: WhitePoint.Base
                        if let b = self.whiteBaseIO { base = b } else {
                            base = try WhitePoint.captureBase(d, validPresets: presets)
                            self.whiteBaseIO = base
                            WhitePoint.BaseStore.save(base)
                        }
                        return try WhitePoint.apply(d, base: base, level: want.level)
                    }
                    guard let base = self.whiteBaseIO else { return "Already off." }
                    let msg = try WhitePoint.disable(d, base: base)
                    self.whiteBaseIO = nil
                    WhitePoint.BaseStore.save(nil)
                    return msg
                }
                return msg
            }
            Task { @MainActor in
                self.whitePointBusy = false
                switch outcome {
                case .success(let msg):
                    if self.whitePoint.on == want.on { self.whitePoint.lastResult = msg }
                    self.note("Reduce White Point: " + msg)
                case .failure(let e):
                    // A failed turn-off leaves the monitor dimmed, so show it as still on.
                    if !want.on && self.whitePoint.on == false { self.whitePoint.on = true }
                    self.whitePoint.lastResult = (want.on ? "Could not dim: " : "Could not undo, press the switch again: ") + "\(e)"
                    self.note("Reduce White Point failed: \(e)")
                }
                self.refresh([0x14, 0x16, 0x18, 0x1A])
            }
        }
    }

    func note(_ s: String) {
        let t = Date().formatted(date: .omitted, time: .standard)
        log.insert("\(t)  \(s)", at: 0)
        if log.count > 200 { log.removeLast() }
        Self.fileLog(s)
    }

    nonisolated static let logURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/MonitorPilot.log")

    /// Appends to ~/Library/Logs/MonitorPilot.log so problems can be traced after the fact.
    nonisolated static func fileLog(_ s: String) {
        let line = "\(Date().formatted(.iso8601))  \(s)\n"
        guard let data = line.data(using: .utf8) else { return }
        if let h = try? FileHandle(forWritingTo: logURL) {
            h.seekToEndOfFile(); h.write(data); try? h.close()
        } else {
            try? data.write(to: logURL)
        }
    }

    // MARK: - Scenes

    func saveScene(named name: String) {
        var v: [String: Int] = [:]
        for c in sceneCodes where caps?.supports(c) == true {
            if let r = readings[c] { v[String(format: "%02X", c)] = r.current & (c == 0xE2 || c == 0x14 ? 0xFF : 0xFFFF) }
        }
        scenes.append(Scene(name: name, values: v))
        Self.save(scenes, "scenes")
    }

    func apply(_ scene: Scene) {
        for (k, v) in scene.values.sorted(by: { $0.key > $1.key }) { // presets (E2,14) before gains
            if let c = UInt8(k, radix: 16) { set(c, v, debounce: 0) }
        }
        note("Applied scene \(scene.name)")
        if scene.values["10"] != nil { automation?.brightnessChangedByHand() }
        io.asyncAfter(deadline: .now() + 1) { Task { @MainActor in self.refresh(sceneCodes) } }
    }

    func removeScene(_ scene: Scene) {
        scenes = scenes.filter { $0.id != scene.id }
        Self.save(scenes, "scenes")
    }

    // MARK: - Names

    func name(code: UInt8, value: Int) -> String {
        nicknames[String(format: "%02X:%02X", code, value & 0xFF)] ?? VCPCatalog.label(code, value: value)
    }

    func setNickname(code: UInt8, value: Int, _ nick: String) {
        let k = String(format: "%02X:%02X", code, value & 0xFF)
        var n = nicknames
        n[k] = nick.isEmpty ? nil : nick
        nicknames = n
        Self.save(nicknames, "nicknames")
    }

    // MARK: - Export

    func reportJSON() -> String {
        var codes: [String: Any] = [:]
        for (c, r) in readings {
            codes[String(format: "0x%02X", c)] = [
                "name": VCPCatalog.info(c).name, "current": r.current, "max": r.max, "pretty": VCPCatalog.pretty(r),
            ]
        }
        let obj: [String: Any] = ["capabilities": caps?.raw ?? "", "readAt": "\(lastRefresh ?? Date())", "codes": codes]
        let data = (try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys])) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    // MARK: - Persistence

    private static func load<T: Decodable>(_ key: String) -> T? {
        guard let d = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(T.self, from: d)
    }

    private static func save<T: Encodable>(_ v: T, _ key: String) {
        if let d = try? JSONEncoder().encode(v) { UserDefaults.standard.set(d, forKey: key) }
    }
}

struct UsbEvent: Identifiable {
    let id = UUID()
    let time: Date
    let name: String
    let plugged: Bool
}

struct SeenDevice: Codable, Equatable {
    var name: String
    var maker: String
    var lastSeen: Date
}

struct SettingsBundle: Codable {
    var settings: PilotSettings
    var scenes: [Scene]
    var nicknames: [String: String]
    var warmth: WarmthSettings?       // optional, so backups from before Warmth still import
}

/// Facts macOS knows about the screen (not from DDC).
struct ScreenFacts {
    let name: String
    let resolution: String
    let refresh: String
    let scale: String
    let hdr: String
    let vendorModelSerial: String

    static func external() -> ScreenFacts? {
        guard let screen = NSScreen.screens.first(where: { s in
            let id = (s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
            return CGDisplayIsBuiltin(id) == 0
        }) else { return nil }
        let id = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
        let mode = CGDisplayCopyDisplayMode(id)
        let px = mode.map { "\($0.pixelWidth) × \($0.pixelHeight)" } ?? "?"
        let pt = mode.map { "\($0.width) × \($0.height) pt" } ?? ""
        let hz = mode.map { String(format: "%.0f Hz", $0.refreshRate) } ?? "?"
        let edr = screen.maximumPotentialExtendedDynamicRangeColorComponentValue
        return ScreenFacts(
            name: screen.localizedName,
            resolution: "\(px)  (\(pt))",
            refresh: hz,
            scale: String(format: "%.0fx", screen.backingScaleFactor),
            hdr: edr > 1 ? String(format: "Yes (%.1fx headroom)", edr) : "No",
            vendorModelSerial: String(format: "vendor 0x%04X, model 0x%04X, serial %u",
                                      CGDisplayVendorNumber(id), CGDisplayModelNumber(id), CGDisplaySerialNumber(id))
        )
    }
}
