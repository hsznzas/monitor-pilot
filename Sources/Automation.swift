import AppKit
import Carbon.HIToolbox
import Foundation

/// Everything the user can turn on. Saved as one JSON blob so it can be exported.
struct PilotSettings: Codable, Equatable {
    // KVM
    var thisMacInput: Int?            // input this Mac is plugged into
    var otherMacInput: Int?           // input the other computer is plugged into
    var otherMacName = "MacBook Pro"
    var kvmHotkey = true
    var optionBackslash: Bool?        // nil = on (added later; optional keeps old saves loading)
    var useOptionBackslash: Bool { optionBackslash ?? true }

    // Auto Mode: app bundle id -> Dell preset (0xE2) value
    var autoModeOn = false
    var autoModeApps: [String: Int] = [:]
    var autoModeDefault = 0x00

    // Power Nap
    var powerNapOn = false
    var powerNapSleep = false         // false = dim to 0, true = put monitor to sleep

    // Sleep timer (optional so settings saved by older versions still load)
    var sleepIdleOn: Bool?
    var sleepIdleMinutes: Int?
    var sleepOnTimerOn: Bool?
    var sleepOnTimerMinutes: Int?
    var idleSleepOn: Bool { get { sleepIdleOn ?? false } set { sleepIdleOn = newValue } }
    var idleSleepMinutes: Int { get { sleepIdleMinutes ?? 15 } set { sleepIdleMinutes = newValue } }
    var onTimerOn: Bool { get { sleepOnTimerOn ?? false } set { sleepOnTimerOn = newValue } }
    var onTimerMinutes: Int { get { sleepOnTimerMinutes ?? 240 } set { sleepOnTimerMinutes = newValue } }

    // Schedule
    var scheduleOn = false
    var dayBrightness = 60
    var nightBrightness = 20
    var dayStartHour = 7
    var nightStartHour = 19
    /// A brightness set by hand holds until this time (the schedule's next change). Optional,
    /// so settings saved before it existed still load.
    var brightnessHoldUntil: Date?
    var brightnessSchedule: BrightnessSchedule {
        BrightnessSchedule(dayStartHour: dayStartHour, nightStartHour: nightStartHour, day: dayBrightness, night: nightBrightness)
    }

    // Easy Arrange
    var arrangeHotkeys = true

    static func load() -> PilotSettings {
        guard let d = UserDefaults.standard.data(forKey: "settings"),
              let s = try? JSONDecoder().decode(PilotSettings.self, from: d) else { return PilotSettings() }
        return s
    }

    func save() {
        if let d = try? JSONEncoder().encode(self) { UserDefaults.standard.set(d, forKey: "settings") }
    }
}

/// Global hotkeys through Carbon. No Accessibility permission needed for the keys themselves.
final class Hotkeys {
    static let shared = Hotkeys()
    private var handlers: [UInt32: () -> Void] = [:]
    private var refs: [EventHotKeyRef?] = []
    private var installed = false

    /// Returns false when macOS refuses the combo (usually another app already owns it).
    @discardableResult
    func register(_ key: Int, _ mods: Int, _ action: @escaping () -> Void) -> Bool {
        installIfNeeded()
        let id = UInt32(handlers.count + 1)
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(UInt32(key), UInt32(mods), EventHotKeyID(signature: OSType(0x4D504C54), id: id), GetApplicationEventTarget(), 0, &ref)
        guard status == noErr, ref != nil else { return false }
        handlers[id] = action
        refs.append(ref)
        return true
    }

    func clear() {
        refs.forEach { if let r = $0 { UnregisterEventHotKey(r) } }
        refs = []
        handlers = [:]
    }

    private func installIfNeeded() {
        guard !installed else { return }
        installed = true
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var hk = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &hk)
            Hotkeys.shared.handlers[hk.id]?()
            return noErr
        }, 1, &spec, nil, nil)
    }
}

let hyper = controlKey | optionKey | cmdKey

/// Runs the background features: KVM hotkey, Auto Mode, Power Nap, schedule, hotplug log.
/// (Warmth runs itself, see WarmthController; only its shortcuts are registered here.)
@MainActor
final class Automation {
    private weak var store: MonitorStore?
    private var timer: Timer?
    private var napSaved: Int?
    /// Power Nap put the monitor to sleep, so the end of the screen saver should wake it.
    private var napSlept = false
    private let hotplug = HotplugWatcher()
    private var observers: [NSObjectProtocol] = []

    init(store: MonitorStore) { self.store = store }

    func start() {
        let ws = NSWorkspace.shared.notificationCenter
        observers.append(ws.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated { self?.appActivated(app?.bundleIdentifier) }
        })
        let dn = DistributedNotificationCenter.default()
        observers.append(dn.addObserver(forName: .init("com.apple.screensaver.didstart"), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.napStart() }
        })
        observers.append(dn.addObserver(forName: .init("com.apple.screensaver.didstop"), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.napStop() }
        })
        observers.append(ws.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.store?.reconnect(reason: "Mac woke up") }
        })
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.store?.reconnect(reason: "display setup changed") }
        })
        hotplug.onEvent = { [weak self] plugged, name in
            Task { @MainActor in self?.store?.usbEvent(plugged: plugged, name: name) }
        }
        hotplug.start()
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.scheduleTick() }
        }
        reloadHotkeys()
    }

    func reloadHotkeys() {
        guard let store else { return }
        Hotkeys.shared.clear()
        let s = store.settings
        let toggle: () -> Void = { Task { @MainActor in store.toggleComputer() } }
        if s.useOptionBackslash {
            let ok = Hotkeys.shared.register(kVK_ANSI_Backslash, optionKey, toggle)
            store.note(ok ? "Shortcut ready: Option+\\ switches computers" : "Option+\\ is taken by another app")
        }
        if s.kvmHotkey {
            let ok = Hotkeys.shared.register(kVK_ANSI_K, hyper, toggle)
            store.note(ok ? "Shortcut ready: ⌃⌥⌘K switches computers" : "⌃⌥⌘K is taken by another app")
        }
        if s.arrangeHotkeys {
            for (key, zone) in WindowArranger.hotkeys {
                Hotkeys.shared.register(key, hyper) { WindowArranger.move(to: zone) }
            }
        }
        store.warmth.registerHotkeys()
    }

    private func appActivated(_ bundle: String?) {
        guard let store, store.settings.autoModeOn, store.caps?.supports(0xE2) == true else { return }
        let target = bundle.flatMap { store.settings.autoModeApps[$0] } ?? store.settings.autoModeDefault
        if store.readings[0xE2].map({ $0.current & 0xFF }) != target {
            store.set(0xE2, target, debounce: 0.3)
        }
    }

    /// The screen saver on this Mac starts after this Mac has gone untouched, which also happens
    /// while the KVM has the keyboard on the other computer. Read the input fresh first, so the
    /// monitor is never dimmed or put to sleep in the middle of a film on the other input.
    private func napStart() {
        guard let store, store.settings.powerNapOn, store.sleepTimer?.isAsleep != true else { return }
        guard let mine = store.settings.thisMacInput else { return }
        store.readNow(0x60) { [weak self] r in
            guard let self, let store = self.store else { return }
            guard let r, r.current & 0xFF == mine else {
                store.note("Power Nap skipped: the monitor isn't showing this Mac")
                return
            }
            if store.settings.powerNapSleep {
                self.napSlept = true
                store.set(0xD6, 0x04, debounce: 0)
            } else {
                self.napSaved = store.readings[0x10]?.current
                store.set(0x10, 0, debounce: 0)
            }
            store.note("Power Nap started")
        }
    }

    private func napStop() {
        guard let store, store.settings.powerNapOn else { return }
        guard napSlept || napSaved != nil else { return }
        if napSlept {
            napSlept = false
            if store.sleepTimer?.isAsleep != true { store.set(0xD6, 0x01, debounce: 0) }
        } else if let b = napSaved {
            // If the sleep timer had the monitor dark, wait until it is back on DDC.
            store.set(0x10, b, debounce: store.sleepTimer?.asleepOrWaking == true ? 15 : 0)
            napSaved = nil
        }
        store.note("Power Nap ended")
    }

    // MARK: - Brightness schedule

    /// What the schedule last wrote, or found already in place. A different reading at the next
    /// check, with no day/night change in between, means someone changed it by hand: on the
    /// monitor's buttons, from the other computer, or here.
    private var lastScheduled: Int?
    private var lastWasDay: Bool?
    private var toast: NSPanel?

    /// Runs every minute. Reads the brightness fresh, so a change made on the monitor's own
    /// buttons is seen too, and leaves a manual brightness alone until the next day or night start.
    func scheduleTick() {
        guard let store, store.settings.scheduleOn, napSaved == nil,
              store.sleepTimer?.asleepOrWaking != true else { return }
        let now = Date()
        let sched = store.settings.brightnessSchedule
        if let until = store.settings.brightnessHoldUntil {
            if ScheduleRules.holding(until: until, now: now) { return }
            store.settings.brightnessHoldUntil = nil
            lastScheduled = nil
            store.note("Brightness schedule: back on after a manual change")
        }
        let isDay = ScheduleRules.isDay(at: now, sched)
        let want = ScheduleRules.target(at: now, sched)
        store.readNow(0x10) { [weak self] r in
            guard let self, let store = self.store, let cur = r?.current else { return }
            let samePhase = self.lastWasDay == isDay
            self.lastWasDay = isDay
            if cur == want { self.lastScheduled = want; return }
            if samePhase, let last = self.lastScheduled, cur != last {
                self.brightnessChangedByHand(to: cur, announce: true)
                return
            }
            store.set(0x10, want, debounce: 0)
            self.lastScheduled = want
            store.note("Brightness schedule: \(isDay ? "day" : "night") brightness \(want)")
        }
    }

    /// A brightness set by hand sticks until the schedule's next change. Called by the brightness
    /// slider and scenes, and by the check above when the monitor's own buttons changed it.
    func brightnessChangedByHand(to value: Int? = nil, announce: Bool = false) {
        guard let store, store.settings.scheduleOn,
              let next = ScheduleRules.nextChange(after: Date(), store.settings.brightnessSchedule) else { return }
        let fresh = store.settings.brightnessHoldUntil != next.at
        store.settings.brightnessHoldUntil = next.at
        lastScheduled = nil
        guard fresh else { return }
        let current = value ?? store.readings[0x10]?.current
        let msg = ScheduleRules.holdMessage(current: current, next: next.brightness, seconds: next.at.timeIntervalSinceNow)
        store.note("Brightness schedule paused for a manual change. " + msg)
        if announce { showToast(msg) }
    }

    /// Ends a manual hold now and applies the schedule's brightness.
    func resumeSchedule() {
        guard let store else { return }
        store.settings.brightnessHoldUntil = nil
        lastScheduled = nil
        lastWasDay = nil
        scheduleTick()
    }

    /// The hold message for the panel, or nil when the schedule is running normally.
    func holdMessage(now: Date = Date()) -> String? {
        guard let store, store.settings.scheduleOn,
              ScheduleRules.holding(until: store.settings.brightnessHoldUntil, now: now),
              let next = ScheduleRules.nextChange(after: now, store.settings.brightnessSchedule) else { return nil }
        return ScheduleRules.holdMessage(current: store.readings[0x10]?.current, next: next.brightness,
                                         seconds: next.at.timeIntervalSince(now))
    }

    /// A small note in the corner for a few seconds, for a change made away from this app.
    private func showToast(_ text: String) {
        toast?.close()
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 360, height: 70),
                            styleMask: [.titled, .nonactivatingPanel, .hudWindow, .utilityWindow],
                            backing: .buffered, defer: false)
        panel.title = "Monitor Pilot"
        panel.level = .floating
        panel.isReleasedWhenClosed = false
        let label = NSTextField(wrappingLabelWithString: text)
        label.frame = NSRect(x: 14, y: 12, width: 332, height: 44)
        panel.contentView?.addSubview(label)
        if let screen = NSScreen.main {
            let f = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(x: f.maxX - 380, y: f.maxY - 100))
        }
        panel.orderFrontRegardless()
        toast = panel
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self, weak panel] in
            panel?.close()
            if self?.toast === panel { self?.toast = nil }
        }
    }
}
