import SwiftUI

/// Everything plugged into the desk: live, with problems first and plain-word status.
struct ConnectionsTab: View {
    @EnvironmentObject var store: MonitorStore
    @State private var usb: [ConnectedDevice] = []
    @State private var av: [ConnectedDevice] = []
    @State private var problems: [PortProblem] = []

    func v(_ c: UInt8) -> String { store.readings[c].map(VCPCatalog.pretty) ?? "—" }

    var onMonitor: [ConnectedDevice] { usb.filter(\.viaMonitor) + av }
    var missing: [(String, SeenDevice)] {
        let present = Set(onMonitor.map(\.id))
        return store.seenDevices.filter { !present.contains($0.key) }.sorted { $0.value.lastSeen > $1.value.lastSeen }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                summary
                if store.usbStayedBehind {
                    GroupBox { UsbPairingHelp().frame(maxWidth: .infinity, alignment: .leading).padding(6) }
                }
                ForEach(problems) { ProblemCard(problem: $0) }
                devicesBox
                activityBox
                CableInsightView()
                inputsBox
                otherBox
                DisclosureGroup("Dell port codes (raw)") {
                    Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                        InfoRow(label: "USB upstream 0xE7", value: v(0xE7))
                        InfoRow(label: "USB port map 0xEE", value: v(0xEE))
                        InfoRow(label: "Input status 0xEA", value: v(0xEA))
                    }.padding(6)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
        .onAppear(perform: scan)
        .onChange(of: store.deviceGeneration) { scan() }
        .toolbar { ToolbarItem { Button("Rescan", action: scan) } }
    }

    // MARK: Sections

    var summary: some View {
        let working = onMonitor.filter { $0.kind != "Hub" }.count
        return GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                if store.kvmAway {
                    Label("The monitor is showing \(store.settings.otherMacName). Your desk devices are with it right now.",
                          systemImage: "arrow.left.arrow.right.circle.fill").foregroundStyle(.blue)
                } else {
                    Label("Your desk devices are with this Mac.", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                }
                Text("\(working) working on the monitor"
                     + (problems.isEmpty ? "" : " · \(problems.count) not working")
                     + (missing.isEmpty ? "" : " · \(missing.count) unplugged"))
                    .foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity, alignment: .leading).padding(6)
        } label: { Text("Right now").font(.headline) }
    }

    var devicesBox: some View {
        GroupBox("Plugged into the monitor") {
            VStack(alignment: .leading, spacing: 10) {
                if onMonitor.isEmpty {
                    Text(store.kvmAway ? "They are with \(store.settings.otherMacName) while it is on screen."
                                       : "This Mac can't see the monitor's USB. Check the upstream cable.")
                        .foregroundStyle(.secondary)
                }
                ForEach(onMonitor) { DeviceRow(device: $0) }
                if !missing.isEmpty {
                    Divider()
                    Text("Used before, not connected now").font(.caption).foregroundStyle(.secondary)
                    ForEach(missing, id: \.0) { id, seen in
                        HStack {
                            Image(systemName: "powerplug").frame(width: 20).foregroundStyle(.secondary)
                            VStack(alignment: .leading) {
                                Text(seen.name).foregroundStyle(.secondary)
                                Text("Last seen \(seen.lastSeen.formatted(date: .abbreviated, time: .shortened))")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Forget") { store.forget(id) }.buttonStyle(.borderless)
                        }
                    }
                }
                Divider()
                Text("**Working** means macOS is talking to the device. **Full speed** means the cable and hubs let it run as fast as it can.")
                    .font(.caption).foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity, alignment: .leading).padding(6)
        }
    }

    var activityBox: some View {
        GroupBox("Live activity") {
            VStack(alignment: .leading, spacing: 4) {
                if store.usbEvents.isEmpty {
                    Text("Plug or unplug something and it shows up here instantly.").foregroundStyle(.secondary)
                }
                ForEach(store.usbEvents.prefix(12)) { e in
                    HStack {
                        Image(systemName: e.plugged ? "plus.circle.fill" : "minus.circle.fill")
                            .foregroundStyle(e.plugged ? .green : .red)
                        Text((e.plugged ? "Plugged in: " : "Unplugged: ") + e.name)
                        Spacer()
                        Text(e.time.formatted(date: .omitted, time: .standard)).foregroundStyle(.secondary).monospacedDigit()
                    }.font(.callout)
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(6)
        }
    }

    var inputsBox: some View {
        let current = store.readings[0x60].map { $0.current & 0xFF }
        return GroupBox("Video inputs on the monitor") {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(store.caps?.vcp[0x60] ?? [], id: \.self) { input in
                    HStack {
                        Image(systemName: input == current ? "largecircle.fill.circle" : "circle")
                            .foregroundStyle(input == current ? Color.accentColor : .secondary)
                        Text(store.name(code: 0x60, value: input))
                        Spacer()
                        Text(owner(input) + (input == current ? " · on screen" : "")).foregroundStyle(.secondary)
                    }
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(6)
        }
    }

    var otherBox: some View {
        GroupBox("Plugged straight into this Mac") {
            VStack(alignment: .leading, spacing: 6) {
                let direct = usb.filter { !$0.viaMonitor }
                if direct.isEmpty { Text("Nothing").foregroundStyle(.secondary) }
                ForEach(direct) { DeviceRow(device: $0) }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(6)
        }
    }

    func owner(_ input: Int) -> String {
        if input == store.settings.thisMacInput { return "this Mac" }
        if input == store.settings.otherMacInput { return store.settings.otherMacName }
        return "unused"
    }

    func scan() {
        usb = Connections.usbDevices()
        av = Connections.monitorAV(model: store.caps?.model)
        problems = Connections.portProblems()
        store.rememberPresent(usb + av)
        store.refresh([0x60, 0xAC, 0xAE, 0xE7, 0xE9, 0xEA, 0xEE])
    }
}

struct ProblemCard: View {
    let problem: PortProblem

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 6) {
                Label(problem.title, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).font(.headline)
                Text(problem.explanation)
                if !problem.neighbors.isEmpty {
                    Text("It's on the same monitor hub as: \(problem.neighbors.joined(separator: ", ")).")
                        .foregroundStyle(.secondary)
                }
                Text("Try, in order:").bold().padding(.top, 2)
                Text("1. Unplug it, wait 5 seconds, plug it back in.\n2. Try a different USB port on the monitor.\n3. Plug it straight into the Mac. If it still fails, the cable or the device is the problem.\n4. If the device has a USB / charge mode switch or app setting, set it to USB (computer) mode.")
                    .font(.callout)
            }.frame(maxWidth: .infinity, alignment: .leading).padding(6)
        }
        .backgroundStyle(Color.orange.opacity(0.08))
    }
}

struct DeviceRow: View {
    let device: ConnectedDevice

    var icon: String {
        switch device.kind {
        case "Audio": return "speaker.wave.2"
        case "Camera": return "web.camera"
        case "Hub": return "point.3.connected.trianglepath.dotted"
        default:
            let n = device.name.lowercased()
            if n.contains("keyboard") { return "keyboard" }
            if n.contains("mouse") || n.contains("receiver") { return "computermouse" }
            if n.contains("cam") || n.contains("link") { return "web.camera" }
            if n.contains("audio") || n.contains("mic") || n.contains("boya") { return "mic" }
            return "cable.connector"
        }
    }

    var status: (String, Color) {
        if device.kind == "Audio" || device.kind == "Camera" { return ("Working", .green) }
        return device.fullSpeed ? ("Working · full speed", .green) : ("Working · slowed down", .orange)
    }

    var body: some View {
        HStack(alignment: .top) {
            Image(systemName: icon).frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(device.kind == "Hub" ? "\(device.name) (a hub you added)" : device.name)
                Text([device.maker, device.vidpid, device.linked.isEmpty ? nil : "running at \(device.linked)"]
                    .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary)
                if !device.fullSpeed {
                    Text("This device can do \(device.supports), but a cable or hub on the way is slower.")
                        .font(.caption).foregroundStyle(.orange)
                }
            }
            Spacer()
            Text(status.0).font(.caption.bold())
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(status.1.opacity(0.15), in: Capsule())
                .foregroundStyle(status.1)
        }
    }
}
