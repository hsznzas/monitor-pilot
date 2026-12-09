import SwiftUI

// MARK: - Reusable controls

/// Shown in place of a control until the monitor answers.
struct PendingRow: View {
    @EnvironmentObject var store: MonitorStore
    let code: UInt8
    let icon: String?

    var body: some View {
        HStack {
            if let icon { Image(systemName: icon).frame(width: 20) }
            Text(VCPCatalog.info(code).name).frame(width: 130, alignment: .leading)
            if store.failures[code] != nil {
                Text("Monitor didn't answer").foregroundStyle(.orange)
                Spacer()
                Button("Retry") { store.refresh([code]) }
            } else {
                ProgressView().controlSize(.small)
                Text(store.display == nil ? "Waiting for monitor…" : "Reading…").foregroundStyle(.secondary)
                Spacer()
            }
        }
    }
}

struct VCPSlider: View {
    @EnvironmentObject var store: MonitorStore
    let code: UInt8
    let icon: String

    var body: some View {
        if let r = store.readings[code] {
            HStack {
                Image(systemName: icon).frame(width: 20)
                Text(VCPCatalog.info(code).name).frame(width: 130, alignment: .leading)
                Slider(value: Binding(
                    get: { Double(r.current) },
                    set: {
                        store.set(code, Int($0.rounded()))
                        if code == 0x10 { store.automation?.brightnessChangedByHand() }
                    }
                ), in: 0...Double(max(r.max, 1)))
                Text("\(r.current)").monospacedDigit().frame(width: 36, alignment: .trailing)
            }
        } else if store.caps == nil || store.isSupported(code) {
            PendingRow(code: code, icon: icon)
        }
    }
}

/// Shown under the brightness slider while a brightness set by hand is holding off the schedule.
struct ScheduleHoldNote: View {
    @EnvironmentObject var store: MonitorStore

    var body: some View {
        if store.settings.scheduleOn, store.settings.brightnessHoldUntil != nil {
            TimelineView(.periodic(from: .now, by: 30)) { context in
                if let msg = store.automation?.holdMessage(now: context.date) {
                    HStack(alignment: .firstTextBaseline) {
                        Image(systemName: "clock").foregroundStyle(.secondary)
                        Text(msg).font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        Button("Resume schedule") { store.automation?.resumeSchedule() }
                            .controlSize(.small)
                    }
                }
            }
        }
    }
}

struct VCPPicker: View {
    @EnvironmentObject var store: MonitorStore
    let code: UInt8

    var body: some View {
        if let r = store.readings[code], let options = store.caps?.vcp[code], !options.isEmpty {
            Picker(VCPCatalog.info(code).name, selection: Binding(
                get: { r.current & 0xFF },
                set: { store.set(code, $0, debounce: 0) }
            )) {
                ForEach(options, id: \.self) { v in Text(store.name(code: code, value: v)).tag(v) }
                if !options.contains(r.current & 0xFF) {
                    Text(store.name(code: code, value: r.current) + " (current)").tag(r.current & 0xFF)
                }
            }
        } else if store.caps == nil || store.isSupported(code) {
            PendingRow(code: code, icon: nil)
        }
    }
}

// MARK: - Menu bar panel

struct QuickPanel: View {
    @EnvironmentObject var store: MonitorStore
    @Environment(\.openWindow) var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(store.caps?.model ?? "Monitor").font(.headline)
                Spacer()
                if store.busy { ProgressView().controlSize(.small) }
            }
            UpdateBanner()
            VCPSlider(code: 0x10, icon: "sun.max")
            ScheduleHoldNote()
            VCPSlider(code: 0x12, icon: "circle.lefthalf.filled")
            if store.caps?.supports(0x62) == true { VCPSlider(code: 0x62, icon: "speaker.wave.2") }
            if store.caps?.supports(0x16) == true { WhitePointRow() }
            WarmthRow()
            Divider()
            if let inputs = store.caps?.vcp[0x60], let cur = store.readings[0x60] {
                Text("Input").font(.caption).foregroundStyle(.secondary)
                HStack {
                    ForEach(inputs, id: \.self) { v in
                        Button(store.name(code: 0x60, value: v)) { store.set(0x60, v, debounce: 0) }
                            .buttonStyle(.bordered)
                            .tint(cur.current & 0xFF == v ? .accentColor : nil)
                    }
                }
            }
            if store.settings.otherMacInput != nil {
                Button("Switch to \(store.settings.otherMacName)   ⌥\\") { store.switchToOtherComputer() }
                    .buttonStyle(.borderedProminent)
            }
            if !store.scenes.isEmpty {
                Text("Scenes").font(.caption).foregroundStyle(.secondary)
                HStack { ForEach(store.scenes) { s in Button(s.name) { store.apply(s) } } }
            }
            Divider()
            HStack {
                Button("Open Monitor Pilot") { openWindow(id: "main"); NSApp.activate(ignoringOtherApps: true) }
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
            }
        }
        .padding(14)
        .frame(width: 380)
    }
}

// MARK: - Main window

enum Page: String, CaseIterable, Identifiable {
    case overview = "Overview", controls = "Controls", warmth = "Warmth", scenes = "Scenes"
    case connections = "Connections", refreshCheck = "Refresh rate", usbMap = "USB map", ethernet = "Ethernet", kvm = "KVM", arrange = "Arrange", automation = "Automation"
    case allCodes = "All codes", log = "Log"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .overview: return "info.circle"
        case .controls: return "slider.horizontal.3"
        case .warmth: return "sun.horizon"
        case .scenes: return "square.stack"
        case .connections: return "cable.connector"
        case .refreshCheck: return "speedometer"
        case .usbMap: return "point.3.connected.trianglepath.dotted"
        case .ethernet: return "network"
        case .kvm: return "arrow.left.arrow.right"
        case .arrange: return "rectangle.split.3x1"
        case .automation: return "wand.and.stars"
        case .allCodes: return "list.bullet.rectangle"
        case .log: return "clock"
        }
    }

    static let groups: [(String, [Page])] = [
        ("Monitor", [.overview, .controls, .warmth, .scenes]),
        ("Desk", [.connections, .refreshCheck, .usbMap, .ethernet, .kvm, .arrange, .automation]),
        ("Advanced", [.allCodes, .log]),
    ]
}

struct MainWindow: View {
    @EnvironmentObject var store: MonitorStore
    @State var page: Page? = .overview

    var body: some View {
        NavigationSplitView {
            List(selection: $page) {
                ForEach(Page.groups, id: \.0) { group in
                    Section(group.0) {
                        ForEach(group.1) { p in Label(p.rawValue, systemImage: p.icon).tag(p) }
                    }
                }
            }
            .navigationSplitViewColumnWidth(min: 170, ideal: 190, max: 240)
        } detail: {
            detail(page ?? .overview)
                .padding()
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .navigationTitle(page?.rawValue ?? "Monitor Pilot")
                .toolbar {
                    ToolbarItem {
                        Button { store.refreshAll() } label: { Label("Refresh", systemImage: "arrow.clockwise") }
                    }
                }
        }
        .frame(minWidth: 900, minHeight: 620)
    }

    @ViewBuilder
    func detail(_ p: Page) -> some View {
        switch p {
        case .overview: OverviewTab()
        case .controls: ControlsTab()
        case .warmth: WarmthTab()
        case .scenes: ScenesTab()
        case .connections: ConnectionsTab()
        case .refreshCheck: RefreshCheckTab()
        case .usbMap: USBMapTab()
        case .ethernet: EthernetTab()
        case .kvm: KVMTab()
        case .arrange: ArrangeTab()
        case .automation: AutomationTab()
        case .allCodes: AllCodesTab()
        case .log: LogTab()
        }
    }
}

struct InfoRow: View {
    let label: String
    let value: String
    var body: some View {
        GridRow {
            Text(label).foregroundStyle(.secondary).gridColumnAlignment(.trailing)
            Text(value).textSelection(.enabled)
        }
    }
}

struct OverviewTab: View {
    @EnvironmentObject var store: MonitorStore

    func v(_ c: UInt8) -> String { store.readings[c].map(VCPCatalog.pretty) ?? "—" }

    var body: some View {
        let facts = ScreenFacts.external()
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text(store.status).font(.title3.bold())
                    if store.busy { ProgressView().controlSize(.small); Text("Reading monitor…").foregroundStyle(.secondary) }
                }
                GroupBox("Monitor (from the monitor itself)") {
                    Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                        InfoRow(label: "Model", value: store.caps?.model ?? "—")
                        InfoRow(label: "Firmware", value: v(0xC9))
                        InfoRow(label: "Usage time", value: v(0xC0))
                        InfoRow(label: "MCCS version", value: store.caps?.mccsVersion ?? v(0xDF))
                        InfoRow(label: "Panel type", value: store.caps?.type ?? "—")
                        InfoRow(label: "Power", value: v(0xD6))
                        InfoRow(label: "Live signal", value: "\(v(0xAE)) at \(v(0xAC))")
                        InfoRow(label: "Current input", value: store.readings[0x60].map { store.name(code: 0x60, value: $0.current) } ?? "—")
                        InfoRow(label: "Preset mode", value: v(0xE2))
                        InfoRow(label: "PiP / PbP", value: v(0xE9))
                        InfoRow(label: "Controllable codes", value: "\(store.caps?.codes.count ?? 0) (\(store.failures.count) didn't answer)")
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(6)
                }
                if let f = facts {
                    GroupBox("Signal (from macOS)") {
                        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                            InfoRow(label: "Name", value: f.name)
                            InfoRow(label: "Resolution", value: f.resolution)
                            InfoRow(label: "Refresh", value: f.refresh)
                            InfoRow(label: "Scale", value: f.scale)
                            InfoRow(label: "HDR", value: f.hdr)
                            InfoRow(label: "EDID IDs", value: f.vendorModelSerial)
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(6)
                    }
                }
                UpdateBox()
                if let t = store.lastRefresh {
                    Text("Last read \(t.formatted(date: .omitted, time: .standard))").font(.caption).foregroundStyle(.secondary)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct ControlsTab: View {
    @EnvironmentObject var store: MonitorStore
    @State private var confirmReset = false

    var body: some View {
        Form {
            Section("Picture") {
                VCPSlider(code: 0x10, icon: "sun.max")
                ScheduleHoldNote()
                VCPSlider(code: 0x12, icon: "circle.lefthalf.filled")
                VCPSlider(code: 0x87, icon: "triangle")
                VCPPicker(code: 0xE2)
                VCPPicker(code: 0x14)
            }
            Section("Reduce White Point") {
                WhitePointRow(showHelp: true)
            }
            Section("Color gains (use with a User color temp)") {
                VCPSlider(code: 0x16, icon: "r.circle")
                VCPSlider(code: 0x18, icon: "g.circle")
                VCPSlider(code: 0x1A, icon: "b.circle")
            }
            Section("Inputs and layout") {
                VCPPicker(code: 0x60)
                VCPPicker(code: 0xE9)
                InputNicknames()
            }
            Section("Sound and system") {
                VCPSlider(code: 0x62, icon: "speaker.wave.2")
                VCPPicker(code: 0xCC)
                VCPPicker(code: 0xD6)
            }
            Section("Reset") {
                HStack {
                    Button("Restore brightness/contrast") { store.set(0x05, 1, debounce: 0) }
                    Button("Restore colors") { store.set(0x08, 1, debounce: 0) }
                    Button("Factory reset…", role: .destructive) { confirmReset = true }
                }
            }
        }
        .formStyle(.grouped)
        .confirmationDialog("Reset every monitor setting to factory defaults?", isPresented: $confirmReset) {
            Button("Factory reset", role: .destructive) { store.set(0x04, 1, debounce: 0) }
        }
    }
}

struct InputNicknames: View {
    @EnvironmentObject var store: MonitorStore
    var body: some View {
        ForEach(store.caps?.vcp[0x60] ?? [], id: \.self) { v in
            HStack {
                Text(VCPCatalog.label(0x60, value: v)).frame(width: 130, alignment: .leading)
                TextField("Nickname (e.g. Work laptop)", text: Binding(
                    get: { store.nicknames[String(format: "60:%02X", v)] ?? "" },
                    set: { store.setNickname(code: 0x60, value: v, $0) }
                ))
            }
        }
    }
}

struct ScenesTab: View {
    @EnvironmentObject var store: MonitorStore
    @State private var newName = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("A scene saves brightness, contrast, color, sharpness, volume and preset. One click brings them all back.")
                .foregroundStyle(.secondary)
            HStack {
                TextField("Scene name (e.g. Night reading)", text: $newName)
                Button("Save current as scene") {
                    store.saveScene(named: newName.isEmpty ? "Scene \(store.scenes.count + 1)" : newName)
                    newName = ""
                }
            }
            List(store.scenes) { s in
                HStack {
                    VStack(alignment: .leading) {
                        Text(s.name).bold()
                        Text(s.values.sorted { $0.key < $1.key }.map { k, v in
                            let c = UInt8(k, radix: 16) ?? 0
                            return "\(VCPCatalog.info(c).name): \(store.name(code: c, value: v))"
                        }.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Apply") { store.apply(s) }
                    Button(role: .destructive) { store.removeScene(s) } label: { Image(systemName: "trash") }
                }
            }
        }
    }
}

struct AllCodesTab: View {
    @EnvironmentObject var store: MonitorStore

    struct Row: Identifiable {
        let id: UInt8
        let name: String
        let source: String
        let value: String
        let allowed: String
    }

    var rows: [Row] {
        (store.caps?.codes ?? []).map { c in
            let i = VCPCatalog.info(c)
            let val = store.readings[c].map(VCPCatalog.pretty) ?? (store.failures[c] != nil ? "no answer" : "—")
            let allowed = (store.caps?.vcp[c] ?? []).map { String(format: "%02X", $0) }.joined(separator: " ")
            return Row(id: c, name: i.name, source: i.source, value: val, allowed: allowed)
        }
    }

    var body: some View {
        VStack(alignment: .leading) {
            Table(rows) {
                TableColumn("Code") { Text(String(format: "0x%02X", $0.id)).monospaced() }.width(60)
                TableColumn("Name", value: \.name)
                TableColumn("Source", value: \.source).width(60)
                TableColumn("Value", value: \.value)
                TableColumn("Allowed values") { Text($0.allowed).monospaced().font(.caption) }
            }
            HStack {
                Button("Copy full report (JSON)") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(store.reportJSON(), forType: .string)
                    store.note("Copied report to clipboard")
                }
                Button("Re-read capabilities") { store.reloadCapabilities() }
                Spacer()
                Text("Dell codes are read-only here on purpose.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

struct LogTab: View {
    @EnvironmentObject var store: MonitorStore
    var body: some View {
        List(store.log, id: \.self) { Text($0).font(.system(.body, design: .monospaced)) }
    }
}
