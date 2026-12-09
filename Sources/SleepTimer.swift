import AppKit
import IOKit
import IOKit.pwr_mgt
import SwiftUI

/// Puts the monitor to sleep (DDC power mode 0xD6 = 4) after no activity, or after it has been on
/// too long, and wakes it (0xD6 = 1) at the next keyboard or mouse touch. Tested on the U4025QW:
/// its USB hub stays alive in this standby, so the desk keyboard can still wake it.
@MainActor
final class SleepTimer {
    private weak var store: MonitorStore?
    private var timer: Timer?
    private var observers: [NSObjectProtocol] = []
    /// Set while the monitor is dark because of this timer.
    private(set) var sleptAt: Date?
    /// When the monitor last came on, as far as this Mac saw. The hours limit counts from here.
    private(set) var onSince = Date()
    private var warnDeadline: Date?
    private var warning: NSPanel?
    private var checking = false
    private var nextTry = Date.distantPast
    private var lastInputCheck = Date.distantPast
    private var displayWasOnline = SleepTimer.externalDisplayOnline()

    private var wokeAt: Date?
    /// The monitor was on the other computer at the last check.
    private var wasAway = false
    /// When the monitor last came back to this Mac from the other computer. Idle time counts from here.
    private var backAt: Date?

    var isAsleep: Bool { sleptAt != nil }
    /// Asleep, or woke in the last 15 s and may still be off DDC. Writes should wait.
    var asleepOrWaking: Bool { sleptAt != nil || wokeAt.map { Date().timeIntervalSince($0) < 15 } == true }

    init(store: MonitorStore) { self.store = store }

    func start() {
        // The snapshot debug tool runs a hidden copy of the app; it must never turn the monitor off.
        guard NSApplication.shared.activationPolicy() != .prohibited else { return }
        let ws = NSWorkspace.shared.notificationCenter
        observers.append(ws.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.wake(reason: "Mac woke up"); self?.restartClock() }
        })
        observers.append(ws.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.restartClock() }
        })
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.screensChanged() }
        })
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    /// Seconds until the hours limit, for the settings screen. Nil when that timer is off.
    var secondsLeftOn: TimeInterval? {
        guard let s = store?.settings, s.onTimerOn else { return nil }
        return max(0, Double(s.onTimerMinutes) * 60 - Date().timeIntervalSince(onSince))
    }

    /// Starts both timers over: the hours limit, and the idle count (macOS's own idle time may
    /// still hold time from before, such as hours on the other computer).
    func restartClock() {
        onSince = Date()
        backAt = onSince
        closeWarning()
    }

    // MARK: - Loop

    private func tick() {
        guard let store else { return }
        let s = store.settings
        let now = Date()
        let idle = Self.idleSeconds()
        if let slept = sleptAt {
            if SleepRules.shouldWake(sleptAt: slept, lastActivity: now.addingTimeInterval(-idle)) {
                wake(reason: "keyboard or mouse used")
            }
            return
        }
        guard s.idleSleepOn || s.onTimerOn else { closeWarning(); return }
        if now.timeIntervalSince(lastInputCheck) > 20 {
            lastInputCheck = now
            store.refresh([0x60])
        }
        // The other computer has the monitor (or this Mac can't read it, which usually means the
        // same): its own copy of Monitor Pilot is in charge. Both timers start over on the way
        // back, so time spent on the other input never counts against this Mac.
        if store.kvmAway || store.failures[0x60] != nil {
            if !wasAway { store.note("Sleep timer: the monitor is on another input, timers paused") }
            wasAway = true
            onSince = now
            closeWarning()
            return
        }
        if wasAway {
            wasAway = false
            restartClock()
            store.note("Sleep timer: the monitor is back on this Mac, timers start over")
        }

        if SleepRules.onTimerDue(on: s.onTimerOn, minutes: s.onTimerMinutes, onFor: now.timeIntervalSince(onSince)) {
            if let deadline = warnDeadline {
                if now >= deadline { goToSleep(.onTooLong) }
            } else {
                warnDeadline = now.addingTimeInterval(SleepRules.warnAhead)
                showWarning()
            }
            return
        } else if warnDeadline != nil {
            closeWarning()
        }

        let counted = SleepRules.idleSince(idle: idle, now: now, backAt: backAt)
        if SleepRules.idleDue(on: s.idleSleepOn, minutes: s.idleSleepMinutes, idle: counted, videoKeepsAwake: Self.videoKeepsAwake()) {
            goToSleep(.idle)
        }
    }

    /// Reads the input fresh first, so a stale reading can never blank the screen on the other computer.
    func goToSleep(_ why: SleepReason) {
        guard !checking, why == .manual || Date() >= nextTry, sleptAt == nil, let store else { return }
        guard let mine = store.settings.thisMacInput else {
            nextTry = Date().addingTimeInterval(60)
            store.note("Sleep timer: pick this Mac's input in the KVM tab first")
            return
        }
        checking = true
        store.readNow(0x60) { [weak self] r in
            guard let self, let store = self.store else { return }
            self.checking = false
            guard let r, r.current & 0xFF == mine else {
                self.nextTry = Date().addingTimeInterval(30)
                if why == .manual { store.note("Sleep timer: the monitor isn't showing this Mac, so it was left on") }
                return
            }
            self.closeWarning()
            self.sleptAt = Date()
            store.set(0xD6, 0x04, debounce: 0)
            let s = store.settings
            switch why {
            case .idle: store.note("Sleep timer: monitor asleep after \(Self.duration(s.idleSleepMinutes)) with no activity")
            case .onTooLong: store.note("Sleep timer: monitor asleep after being on for \(Self.duration(s.onTimerMinutes))")
            case .manual: store.note("Sleep timer: monitor asleep (tried by hand)")
            }
        }
    }

    // MARK: - Waking

    func wake(reason: String) {
        guard sleptAt != nil, let store else { return }
        sleptAt = nil
        wokeAt = Date()
        restartClock()
        store.note("Sleep timer: waking the monitor (\(reason))")
        store.set(0xD6, 0x01, debounce: 0)
        confirmAwake(check: 1)
    }

    /// The monitor drops off DDC for about ten seconds while it wakes. Wait for it to answer,
    /// and only ask again if it answers that it is still off.
    private func confirmAwake(check: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
            guard let self, let store = self.store, self.sleptAt == nil else { return }
            store.readNow(0xD6) { r in
                if r?.current == 1 { return }
                if r != nil { store.set(0xD6, 0x01, debounce: 0) }
                if check < 10 {
                    self.confirmAwake(check: check + 1)
                } else {
                    store.note("Sleep timer: the monitor didn't wake. Press its power button.")
                }
            }
        }
    }

    /// Called as the app quits (an update relaunch included), so the screen is never left dark.
    func wakeBeforeQuit() {
        guard sleptAt != nil else { return }
        sleptAt = nil
        try? DDCDisplay.all().first?.write(0xD6, 0x01)
    }

    private func screensChanged() {
        let online = Self.externalDisplayOnline()
        if online && !displayWasOnline && sleptAt == nil { restartClock() }
        displayWasOnline = online
    }

    // MARK: - Warning before the hours limit

    private func showWarning() {
        guard warning == nil, let store else { return }
        let view = SleepWarningView(
            hours: Self.duration(store.settings.onTimerMinutes),
            sleepNow: { [weak self] in self?.warnDeadline = .distantPast },
            moreTime: { [weak self] in
                guard let self else { return }
                self.onSince = self.onSince.addingTimeInterval(3600)
                self.closeWarning()
                self.store?.note("Sleep timer: one more hour")
            })
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 360, height: 130),
                            styleMask: [.titled, .nonactivatingPanel, .hudWindow, .utilityWindow],
                            backing: .buffered, defer: false)
        panel.title = "Monitor Pilot"
        panel.level = .floating
        panel.isReleasedWhenClosed = false
        panel.contentView = NSHostingView(rootView: view)
        if let screen = NSScreen.main {
            let f = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(x: f.maxX - 380, y: f.maxY - 150))
        }
        panel.orderFrontRegardless()
        warning = panel
        store.note("Sleep timer: monitor sleeps in 1 minute")
    }

    private func closeWarning() {
        warnDeadline = nil
        warning?.close()
        warning = nil
    }

    // MARK: - Facts from macOS

    /// Seconds since the last real keyboard, mouse or trackpad event. 0 when unknown, so it never sleeps by mistake.
    static func idleSeconds() -> TimeInterval {
        let svc = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOHIDSystem"))
        guard svc != 0 else { return 0 }
        defer { IOObjectRelease(svc) }
        guard let v = IORegistryEntryCreateCFProperty(svc, "HIDIdleTime" as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? NSNumber else { return 0 }
        return v.doubleValue / 1_000_000_000
    }

    /// Locks younger than this count as a video or call. Older ones are apps that hold a lock
    /// forever (Parsec holds one for days), which would otherwise stop the timer for good.
    static let freshLock: TimeInterval = 4 * 3600

    /// True when a video or call asked macOS to keep the screen on in the last few hours.
    static func videoKeepsAwake() -> Bool {
        var out: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&out) == kIOReturnSuccess,
              let byPid = out?.takeRetainedValue() as? [AnyHashable: [[String: Any]]] else { return false }
        let now = Date()
        return byPid.values.joined().contains { a in
            guard a["AssertType"] as? String == "PreventUserIdleDisplaySleep" else { return false }
            guard let started = a["AssertStartWhen"] as? Date else { return true }
            return now.timeIntervalSince(started) < freshLock
        }
    }

    static func externalDisplayOnline() -> Bool {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var n: UInt32 = 0
        guard CGGetOnlineDisplayList(16, &ids, &n) == .success else { return false }
        return ids.prefix(Int(n)).contains { CGDisplayIsBuiltin($0) == 0 }
    }

    static func duration(_ minutes: Int) -> String {
        if minutes % 60 == 0 { return minutes == 60 ? "1 hour" : "\(minutes / 60) hours" }
        if minutes < 60 { return minutes == 1 ? "1 minute" : "\(minutes) minutes" }
        return "\(minutes / 60) h \(minutes % 60) min"
    }
}

struct SleepWarningView: View {
    let hours: String
    let sleepNow: () -> Void
    let moreTime: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("The monitor sleeps in 1 minute").font(.headline)
            Text("It has been on for \(hours). Touch the keyboard or mouse afterwards to wake it.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Sleep now", action: sleepNow)
                Spacer()
                Button("1 more hour", action: moreTime).keyboardShortcut(.defaultAction)
            }
        }.padding(14).frame(width: 360)
    }
}
