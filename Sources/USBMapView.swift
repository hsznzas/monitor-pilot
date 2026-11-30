import SwiftUI
import CoreAudio

/// Shows what is plugged into what, which mic macOS is using, and every real USB drop.
struct USBMapTab: View {
    @State private var tree: [USBNode] = []
    @State private var bluetooth: [String] = []
    @State private var mic: USBMap.Mic?
    @State private var mics: [USBMap.Mic] = []
    @State private var pickedMic: AudioDeviceID = 0
    @State private var events: [USBEvent] = []
    @State private var changes: [String] = []
    @State private var saved = USBMap.savedLayout()
    @State private var micMessage = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Everything plugged into your Mac and your monitor, and what sits behind what. USB has no favourites: a device never gets weaker because another one was plugged in. What can be shared is a small hub's lane, its power, and the radio air around your receivers.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)

                HStack {
                    Button("Refresh") { load() }
                    Text("Updates by itself when anything is plugged in or out.").font(.caption).foregroundStyle(.secondary)
                }

                findingsBox
                micBox
                treeBox
                dropBox
                layoutBox
                tryBox
            }
            .padding(20)
        }
        .onAppear { load() }
        .onReceive(NotificationCenter.default.publisher(for: USBWatch.changed)) { _ in load() }
    }

    private func load() {
        tree = USBMap.scan()
        bluetooth = USBMap.bluetoothInputs()
        mic = USBMap.defaultMic()
        mics = USBMap.mics()
        if pickedMic == 0 || !mics.contains(where: { $0.id == pickedMic }) {
            pickedMic = mics.first { m in micReceiverNames.contains { m.name.lowercased().contains($0) } }?.id ?? mic?.id ?? 0
        }
        events = USBWatch.shared.history()
        changes = USBMap.changes(tree)
        saved = USBMap.savedLayout()
    }

    private var micReceiverNames: [String] {
        USBMap.flatten(tree).filter { $0.isReceiver && $0.isAudio }.map { $0.name.lowercased() }
    }

    private var findings: [USBFinding] {
        USBMap.findings(tree: tree, bluetooth: bluetooth, mic: mic, events: events)
    }

    // MARK: Sections

    private var findingsBox: some View {
        GroupBox("What stands out") {
            VStack(alignment: .leading, spacing: 10) {
                if findings.isEmpty { Text("Nothing unusual.").foregroundStyle(.secondary) }
                ForEach(findings) { f in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Image(systemName: f.warn ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                                .foregroundStyle(f.warn ? .orange : .green)
                            Text(f.title).bold()
                            Text(f.measured ? "Measured" : "Likely, not proven")
                                .font(.caption2).padding(.horizontal, 6).padding(.vertical, 1)
                                .background(Capsule().fill(f.measured ? Color.blue.opacity(0.15) : Color.orange.opacity(0.15)))
                        }
                        Text(f.detail).font(.callout).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(6)
        }
    }

    private var micBox: some View {
        GroupBox("Microphone") {
            VStack(alignment: .leading, spacing: 8) {
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 4) {
                    InfoRow(label: "macOS is using", value: mic?.name ?? "No mic found")
                    InfoRow(label: "Bluetooth input", value: bluetooth.isEmpty ? "None" : bluetooth.joined(separator: ", "))
                }
                HStack {
                    Picker("Use", selection: $pickedMic) {
                        ForEach(mics) { m in Text(m.name).tag(m.id) }
                    }.frame(width: 300)
                    Button("Make this the mic") {
                        micMessage = USBMap.setDefaultMic(pickedMic) ? "Done." : "macOS did not accept that."
                        load()
                    }.disabled(pickedMic == 0 || pickedMic == mic?.id)
                    if !micMessage.isEmpty { Text(micMessage).font(.caption).foregroundStyle(.secondary) }
                }
                Text("Apps like Zoom or Teams can also pick their own mic in their settings. Check there too.")
                    .font(.caption).foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity, alignment: .leading).padding(6)
        }
    }

    private var treeBox: some View {
        GroupBox("What is plugged into what") {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Image(systemName: "macmini").frame(width: 18)
                    Text("Your Mac").bold()
                }
                ForEach(tree) { n in rows(n, indent: 1) }
                Text("A hub shows up twice in macOS (a fast half and a slow half). Empty halves are hidden.")
                    .font(.caption).foregroundStyle(.secondary).padding(.top, 6)
            }.frame(maxWidth: .infinity, alignment: .leading).padding(6)
        }
    }

    private func rows(_ n: USBNode, indent: Int) -> AnyView {
        guard !n.isHub || n.hasDevices else { return AnyView(EmptyView()) }
        return AnyView(VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Image(systemName: icon(n)).frame(width: 18).foregroundStyle(color(n))
                Text(n.isHub ? (n.inMonitor ? "Dell monitor hub" : "Your extra hub") : n.name).fontWeight(n.isHub ? .semibold : .regular)
                Text(n.kind).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Text(n.speedText).font(.caption).monospaced().foregroundStyle(.secondary)
            }
            .padding(.leading, CGFloat(indent) * 18)
            ForEach(n.children) { c in rows(c, indent: indent + 1) }
        })
    }

    private func icon(_ n: USBNode) -> String {
        if n.isHub { return n.inMonitor ? "display" : "rectangle.connected.to.line.below" }
        if n.isMonitorControl { return "gearshape" }
        if n.isReceiver && n.isAudio { return "mic" }
        if n.isReceiver { return "antenna.radiowaves.left.and.right" }
        if n.isCamera { return "web.camera" }
        if n.isAudio { return "waveform" }
        if n.kind == "keyboard" { return "keyboard" }
        return "cable.connector"
    }

    private func color(_ n: USBNode) -> Color {
        if n.isHub && n.singleLaneHub && !n.inMonitor { return .orange }
        if n.isReceiver { return .purple }
        return .primary
    }

    private var dropBox: some View {
        GroupBox("Drop log (real USB disconnects)") {
            VStack(alignment: .leading, spacing: 6) {
                Text("Keep Monitor Pilot running. When many devices leave at once, that is the monitor switching computers and is marked as such. Next time the mic cuts out, look here. If the mic receiver shows as unplugged at that moment, the USB link broke (hub, power or cable). If nothing shows, USB held and the radio or the shared lane is to blame.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if events.isEmpty {
                    Text("No drops logged yet.").foregroundStyle(.secondary)
                } else {
                    ForEach(events.prefix(30)) { e in
                        HStack(spacing: 8) {
                            Text(e.at.formatted(date: .abbreviated, time: .standard)).font(.caption).monospaced()
                            Text(e.arrived ? "came back" : "unplugged")
                                .font(.caption).foregroundStyle(e.arrived ? .green : .red).frame(width: 70, alignment: .leading)
                            Text(e.name)
                            if USBMap.isGroupEvent(e, in: events) {
                                Text("monitor switch").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    Button("Clear log") { USBWatch.shared.clear(); load() }.buttonStyle(.link).font(.caption)
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(6)
        }
    }

    private var layoutBox: some View {
        GroupBox("Remembered layout") {
            VStack(alignment: .leading, spacing: 6) {
                if let s = saved {
                    Text("Saved \(s.at.formatted(date: .abbreviated, time: .shortened)).").font(.callout)
                    if changes.isEmpty { Text("Nothing has moved since then.").foregroundStyle(.secondary) }
                    ForEach(changes, id: \.self) { Text("• " + $0) }
                } else {
                    Text("Save the layout now. Next time you unplug things to tidy cables, this shows exactly what moved.")
                        .foregroundStyle(.secondary)
                }
                Button(saved == nil ? "Remember this layout" : "Remember this layout instead") {
                    USBMap.saveLayout(tree); load()
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(6)
        }
    }

    private var tryBox: some View {
        GroupBox("A quick test you can do") {
            VStack(alignment: .leading, spacing: 4) {
                Text("1. Unplug the mic receiver from the small hub.")
                Text("2. Plug it into a free port on the monitor, or on the back of the Mac. A short USB extension is even better, so it sits out in the open.")
                Text("3. Use the mic for a while. If the cut-outs stop, the small hub was the problem.")
                Text("4. Do the same with the Logitech receiver if the mouse still lags.")
            }.frame(maxWidth: .infinity, alignment: .leading).padding(6)
        }
    }
}
