import AppKit
import SwiftUI

/// "Is 120 Hz really on?" — one button, four independent facts, one verdict.
struct RefreshCheckTab: View {
    @EnvironmentObject var store: MonitorStore
    @State private var report: RefreshReport?
    @State private var running = false
    @State private var label = ""
    @State private var past: [RefreshCheckRecord] = RefreshCheck.history()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Checks the refresh rate four ways: what macOS is sending, how fast the Mac's own frame clock is ticking, what the monitor says it is receiving, and the fastest rate this cable even offers. Only the monitor's own answer comes from outside the Mac, so that is the one that proves it.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 10) {
                    TextField("Name this cable (e.g. 8K cable)", text: $label).frame(width: 240)
                    Button(running ? "Checking…" : "Run check and save") { run(save: true) }
                        .buttonStyle(.borderedProminent).disabled(running)
                    if running { ProgressView().controlSize(.small) }
                }

                if let r = report { result(r) }

                if !past.isEmpty {
                    GroupBox("Saved checks (swap cables, run again, compare)") {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(past) { p in
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack {
                                        Text(p.label.isEmpty ? "Unnamed" : p.label).bold()
                                        Text(p.port).foregroundStyle(.secondary)
                                        Spacer()
                                        Text(p.at.formatted(date: .abbreviated, time: .shortened))
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                    Text(String(format: "%@ · macOS %.0f Hz · measured %.1f Hz · monitor %@ · best offered %.0f Hz",
                                                p.resolution, p.macHz, p.measuredHz,
                                                p.monitorHz > 0 ? String(format: "%.2f Hz", p.monitorHz) : "no answer",
                                                p.bestHzHere))
                                        .font(.caption).monospaced().foregroundStyle(.secondary)
                                }
                                if p.id != past.last?.id { Divider() }
                            }
                            Button("Clear saved checks") { RefreshCheck.clearHistory(); past = [] }
                                .buttonStyle(.link).font(.caption)
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(6)
                    }
                }

                GroupBox("How to compare your two HDMI cables") {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("1. Name the cable that is plugged in now, then press Run check and save.")
                        Text("2. Swap in the other HDMI cable and wait for the picture to come back.")
                        Text("3. Name that one and run the check again.")
                        Text("4. Both results stay in the list above, so you can see which cable offers the higher rate.")
                        Text("If the monitor has an HDMI 2.1 switch for this input in its own menu, turn it on before testing.")
                            .foregroundStyle(.secondary).padding(.top, 2)
                    }.font(.callout).frame(maxWidth: .infinity, alignment: .leading).padding(6)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
        // Shows a result straight away, but does NOT save it: only the button saves, so
        // opening this tab can never push a named cable result out of the list.
        .onAppear { if report == nil && !running { run(save: false) } }
    }

    @ViewBuilder
    private func result(_ r: RefreshReport) -> some View {
        let rec = r.record
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(badge(r.verdict).0).font(.caption.bold())
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(badge(r.verdict).1.opacity(0.15), in: Capsule())
                        .foregroundStyle(badge(r.verdict).1)
                    Text(r.headline).font(.title3.bold())
                }
                Text(r.detail).fixedSize(horizontal: false, vertical: true)
                Divider()
                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                    InfoRow(label: "Port", value: rec.port)
                    InfoRow(label: "Picture", value: rec.resolution)
                    InfoRow(label: "macOS is sending", value: String(format: "%.2f Hz", rec.macHz))
                    InfoRow(label: "Mac frame clock", value: rec.measuredHz > 0 ? String(format: "%.1f Hz (counted over 1.5 s)", rec.measuredHz) : "could not measure")
                    InfoRow(label: "Monitor is receiving", value: r.monitorAnswered
                            ? String(format: "%.2f Hz%@", rec.monitorHz, rec.monitorKHz > 0 ? String(format: ", %.1f kHz line rate", rec.monitorKHz) : "")
                            : "the monitor did not answer")
                    InfoRow(label: "Best at this size", value: String(format: "%.0f Hz", rec.bestHzHere))
                    InfoRow(label: "Best at any size", value: String(format: "%.0f Hz at %@", rec.bestHzAny, rec.bestHzAnyMode))
                    InfoRow(label: "Rates on offer", value: r.ratesOffered.map { String(format: "%.0f", $0) }.joined(separator: ", ") + " Hz")
                }
                if !r.bandwidthNote.isEmpty {
                    Text(r.bandwidthNote).font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(6)
        }
    }

    private func badge(_ v: RefreshVerdict) -> (String, Color) {
        switch v {
        case .active: return ("Confirmed", .green)
        case .macSideOnly: return ("Mac side only", .blue)
        case .unverified: return ("Not verified", .orange)
        case .notSelected: return ("Set it higher", .orange)
        case .linkLimited: return ("Cable or port limit", .orange)
        case .disagreement: return ("Mismatch", .red)
        case .noDisplay: return ("No screen", .secondary)
        }
    }

    private func run(save: Bool) {
        guard !running else { return }
        running = true
        let display = store.display
        let name = label
        // Read the monitor itself on a background queue: three I2C reads take about half a
        // second, and a stale cached value would show the old cable's rate after a swap.
        DispatchQueue.global().async {
            let signal = RefreshCheck.readSignal(display)
            DispatchQueue.main.async {
                let base = RefreshCheck.gather(port: signal.port, monitorHz: signal.hz,
                                               monitorKHz: signal.khz, label: name)
                guard let (id, _) = RefreshCheck.externalDisplay() else {
                    finish(RefreshCheck.judge(base, measured: 0), save: save); return
                }
                RefreshCheck.measureHz(id) { measured in
                    finish(RefreshCheck.judge(base, measured: measured), save: save)
                }
            }
        }
    }

    private func finish(_ r: RefreshReport, save: Bool) {
        report = r
        running = false
        guard save else { return }
        past = RefreshCheck.save(r.record)
        store.note(RefreshCheck.line(r.record))
    }
}
