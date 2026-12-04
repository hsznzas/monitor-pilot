import SwiftUI

/// Settings for the sleep timer, shown in the Automation tab.
struct SleepTimerSection: View {
    @EnvironmentObject var store: MonitorStore

    static let idleChoices = [5, 10, 15, 20, 30, 45, 60, 90, 120]
    static let onChoices = [60, 120, 180, 240, 300, 360, 480, 600, 720]

    var body: some View {
        Section("Sleep timer") {
            Toggle("Sleep when nobody uses this Mac", isOn: $store.settings.idleSleepOn)
            Picker("After", selection: $store.settings.idleSleepMinutes) {
                ForEach(choices(Self.idleChoices, store.settings.idleSleepMinutes), id: \.self) {
                    Text(SleepTimer.duration($0) + " without keyboard or mouse").tag($0)
                }
            }.disabled(!store.settings.idleSleepOn)

            Toggle("Sleep after the monitor has been on for a while", isOn: $store.settings.onTimerOn)
                .onChange(of: store.settings.onTimerOn) { store.sleepTimer?.restartClock() }
            Picker("After", selection: $store.settings.onTimerMinutes) {
                ForEach(choices(Self.onChoices, store.settings.onTimerMinutes), id: \.self) {
                    Text(SleepTimer.duration($0) + " on").tag($0)
                }
            }.disabled(!store.settings.onTimerOn)
            if store.settings.onTimerOn {
                TimelineView(.periodic(from: .now, by: 30)) { _ in
                    Text(countdown).font(.caption).foregroundStyle(.secondary)
                }
            }

            HStack {
                Button("Try it now") { store.sleepTimer?.goToSleep(.manual) }
                Text("Touch the keyboard or mouse to wake it.").font(.caption).foregroundStyle(.secondary)
            }
            Text("Only works while the monitor shows this Mac, so it never turns off the screen while you use the \(store.settings.otherMacName). The hours count from when the monitor last came on, or last woke. You get a 1-minute warning first. A video or call that is playing keeps it awake.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var countdown: String {
        guard let left = store.sleepTimer?.secondsLeftOn else { return "" }
        let m = Int(left / 60)
        return m < 1 ? "Sleeping in under a minute" : "Next sleep in \(m / 60) h \(m % 60) min, unless it wakes or switches first"
    }

    /// Keeps a value set outside the list (such as a short test time) selectable.
    private func choices(_ list: [Int], _ current: Int) -> [Int] {
        list.contains(current) ? list : (list + [current]).sorted()
    }
}
