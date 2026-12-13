import SwiftUI

/// On/off switch plus strength slider for Reduce White Point. Used in the menu bar panel
/// and on the Controls page.
struct WhitePointRow: View {
    @EnvironmentObject var store: MonitorStore
    var showHelp = false
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: Binding(get: { store.whitePoint.on }, set: { store.setWhitePoint(on: $0) })) {
                Label("Reduce White Point", systemImage: "circle.righthalf.filled")
            }
            .toggleStyle(.switch)
            if store.whitePoint.on {
                HStack {
                    Text("Dim whites by").font(.caption).foregroundStyle(.secondary)
                    // Bound straight to the store, so opening the panel never re-sends anything.
                    Slider(value: Binding(get: { Double(store.whitePoint.level) },
                                          set: { store.setWhitePoint(on: true, level: Int($0), debounce: 0.6) }),
                           in: Double(WhitePoint.levels.lowerBound)...Double(WhitePoint.levels.upperBound), step: 5)
                    Text("\(store.whitePoint.level)%").font(.caption).monospacedDigit().frame(width: 34, alignment: .trailing)
                }
            }
            HStack(spacing: 6) {
                if store.whitePointBusy { ProgressView().controlSize(.mini); Text("Talking to the monitor…").font(.caption).foregroundStyle(.secondary) }
                else if let r = store.whitePoint.lastResult { Text(r).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            }
            if showHelp {
                Text("Turns the monitor's red, green and blue down together, so bright whites hurt less while colours stay true. It happens inside the monitor, so it stays on when you switch to the other computer. The monitor moves to a custom colour mode while it is on, and goes back to your usual mode when you turn it off.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// The strength of Reduce White Point as a wide slider, for the menu bar panel.
struct WhitePointSlider: View {
    @EnvironmentObject var store: MonitorStore

    var body: some View {
        let lo = Double(WhitePoint.levels.lowerBound), hi = Double(WhitePoint.levels.upperBound)
        VStack(alignment: .leading, spacing: 4) {
            WideSlider(title: "Dim whites", symbol: "circle.righthalf.filled",
                       value: Binding(get: { (Double(store.whitePoint.level) - lo) / max(hi - lo, 1) },
                                      set: { store.setWhitePoint(on: true, level: Int((lo + $0 * (hi - lo)) / 5) * 5, debounce: 0.6) }),
                       label: "\(store.whitePoint.level)%", step: 5 / max(hi - lo, 1))
            if store.whitePointBusy {
                Text("Talking to the monitor…").font(.caption2).foregroundStyle(.secondary)
            }
        }
    }
}
