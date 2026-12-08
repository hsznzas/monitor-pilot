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

    private func napStart() {
        guard let store, store.settings.powerNapOn, store.sleepTimer?.isAsleep != true else { return }
        if store.settings.powerNapSleep {
            store.set(0xD6, 0x04, debounce: 0)
        } else {
            napSaved = store.readings[0x10]?.current
            store.set(0x10, 0, debounce: 0)
        }
        store.note("Power Nap started")
    }

    private func napStop() {
        guard let store, store.settings.powerNapOn else { return }
        if store.settings.powerNapSleep {
            if store.sleepTimer?.isAsleep != true { store.set(0xD6, 0x01, debounce: 0) }
        } else if let b = napSaved {
            // If the sleep timer had the monitor dark, wait until it is back on DDC.
            store.set(0x10, b, debounce: store.sleepTimer?.asleepOrWaking == true ? 15 : 0)
            napSaved = nil
        }
        store.note("Power Nap ended")
    }

    func scheduleTick() {
        guard let store, store.settings.scheduleOn, napSaved == nil else { return }
        let s = store.settings
        let h = Calendar.current.component(.hour, from: Date())
        let isDay = s.dayStartHour <= s.nightStartHour
            ? (h >= s.dayStartHour && h < s.nightStartHour)
            : (h >= s.dayStartHour || h < s.nightStartHour)
        let want = isDay ? s.dayBrightness : s.nightBrightness
        if let cur = store.readings[0x10]?.current, cur != want {
            store.set(0x10, want, debounce: 0)
        }
    }
}
