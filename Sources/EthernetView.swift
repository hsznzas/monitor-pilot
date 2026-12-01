import SwiftUI

/// "Ethernet" tab: which computer has the monitor's network port, and how it is doing.
struct EthernetTab: View {
    @EnvironmentObject var store: MonitorStore
    @State private var report = Ethernet.report()
    private let tick = Timer.publish(every: 5, on: .main, in: .common).autoconnect()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                status
                linkBox
                if let m = report.monitorPort { portBox(m) }
                internetBox
                assignBox
                if report.ports.count > 1 || report.monitorPort == nil { allPorts }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onReceive(tick) { _ in report = Ethernet.report() }
        .onReceive(NotificationCenter.default.publisher(for: USBWatch.changed)) { _ in report = Ethernet.report() }
    }

    private var status: some View {
        let here = report.monitorPort != nil
        return VStack(alignment: .leading, spacing: 6) {
            Label(here ? "The monitor's Ethernet is on this Mac" : "The monitor's Ethernet is not on this Mac",
                  systemImage: here ? "network" : "network.slash")
                .font(.title3.bold())
                .foregroundStyle(here ? Color.primary : Color.secondary)
            ForEach(report.findings, id: \.self) { f in
                Text("• " + f).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func portBox(_ m: WiredPort) -> some View {
        GroupBox("Monitor's Ethernet port") {
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                InfoRow(label: "Link", value: m.speedText)
                InfoRow(label: "Address", value: m.ipv4.isEmpty ? "None" : m.ipv4.joined(separator: ", ") + (m.selfAssigned ? "  (self-assigned, no router)" : ""))
                InfoRow(label: "In macOS as", value: "\(m.name) (\(m.id))")
                InfoRow(label: "Hardware address", value: m.mac)
                if let cap = m.usbCapText { InfoRow(label: "Runs over", value: cap) }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(6)
        }
    }

    private var linkBox: some View {
        GroupBox("How this Mac reaches the monitor") {
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                InfoRow(label: "Thunderbolt link", value: report.thunderboltToMonitor ? "Yes, the Dell is on Thunderbolt" : "No")
                InfoRow(label: "Monitor's USB", value: report.monitorUSB.text)
                InfoRow(label: "Keyboard and mouse hub", value: report.deskUSBHere ? "On this Mac" : "On the other computer")
            }.frame(maxWidth: .infinity, alignment: .leading).padding(6)
        }
    }

    private var internetBox: some View {
        GroupBox("Internet on this Mac") {
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                InfoRow(label: "Using", value: report.name(of: report.primaryInterface))
                InfoRow(label: "Router", value: report.router ?? "—")
            }.frame(maxWidth: .infinity, alignment: .leading).padding(6)
        }
    }

    private var assignBox: some View {
        GroupBox("Send the Ethernet to a computer") {
            VStack(alignment: .leading, spacing: 8) {
                Text("The monitor decides which computer gets its Ethernet port. It has two modes, set in its own menu under the USB settings:")
                Text("• Follow the switch: Ethernet goes with the keyboard and mouse to whichever computer you switch to.")
                Text("• Locked: Ethernet stays on one computer's cable (for example the MacBook's Thunderbolt cable) even when you switch.")
                Text("To change the mode: press the monitor's joystick, open Menu, go to USB, and pick the Ethernet option you want. The monitor remembers it.")
                    .foregroundStyle(.secondary)
                Text("Monitor Pilot can't flip that lock for you. The monitor only takes that setting from its own buttons or Dell's app. In follow mode, the button below brings the Ethernet here along with everything else.")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    Button("Bring the whole desk to this Mac") { store.switchToThisMac() }
                        .disabled(store.settings.thisMacInput == nil)
                    if store.settings.thisMacInput == nil {
                        Text("Set this Mac's input in the KVM tab first.").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading).padding(6)
        }
    }

    private var allPorts: some View {
        GroupBox("All wired ports on this Mac") {
            VStack(alignment: .leading, spacing: 6) {
                if report.ports.isEmpty { Text("No wired ports found.").foregroundStyle(.secondary) }
                ForEach(report.ports) { p in
                    HStack {
                        Image(systemName: p.linkUp ? "circle.fill" : "circle").foregroundStyle(p.linkUp ? .green : .secondary).font(.caption)
                        Text("\(p.name) (\(p.id))")
                        if p.fromMonitor { Text("monitor").font(.caption).padding(.horizontal, 5).background(.blue.opacity(0.15), in: Capsule()) }
                        Spacer()
                        Text(p.speedText + (p.hasRealAddress ? " · " + p.ipv4.joined(separator: ", ") : "")).foregroundStyle(.secondary)
                    }
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(6)
        }
    }
}
