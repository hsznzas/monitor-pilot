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
                Image(systemName: icon).foregroundStyle(.secondary).frame(width: 20)
                Text(VCPCatalog.info(code).name).frame(width: 130, alignment: .leading)
                Slider(value: Binding(
                    get: { Double(r.current) },
                    set: {
                        store.set(code, Int($0.rounded()))
                        if code == 0x10 { store.automation?.brightnessChangedByHand() }
                    }
                ), in: 0...Double(max(r.max, 1)))
                Text(r.max == 100 ? "\(r.current)%" : "\(r.current)").monospacedDigit().foregroundStyle(.secondary)
                    .frame(width: 44, alignment: .trailing)
            }
        } else if store.caps == nil || store.isSupported(code) {
            PendingRow(code: code, icon: icon)
        }
    }
}

/// Shown under the brightness slider while a brightness set by hand is holding off the schedule.
struct ScheduleHoldNote: View {
    @EnvironmentObject var store: MonitorStore
    var compact = false

    var body: some View {
        if store.settings.scheduleOn, store.settings.brightnessHoldUntil != nil {
            TimelineView(.periodic(from: .now, by: 30)) { context in
                if let msg = store.automation?.holdMessage(now: context.date) {
                    HStack(alignment: .firstTextBaseline) {
                        Image(systemName: "hand.raised.fill").font(.caption2).foregroundStyle(.orange)
                        Text(msg).font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 4)
                        Button(compact ? "Resume" : "Resume schedule") { store.automation?.resumeSchedule() }
                            .controlSize(compact ? .mini : .small)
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

/// The menu bar panel, laid out like Control Center: a header with the monitor's state, wide
/// sliders for the things you reach for most, tiles for the switches, then inputs and scenes.
struct QuickPanel: View {
    @EnvironmentObject var store: MonitorStore
    @EnvironmentObject var warmth: WarmthController
    @Environment(\.openWindow) var openWindow

    private var currentInput: Int? { store.readings[0x60].map { $0.current & 0xFF } }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            UpdateBanner()

            VStack(alignment: .leading, spacing: DS.gap) {
                VCPWideSlider(code: 0x10, symbol: "sun.max.fill")
                ScheduleHoldNote(compact: true)
                VCPWideSlider(code: 0x12, symbol: "circle.lefthalf.filled")
                if store.caps?.supports(0x62) == true { VCPWideSlider(code: 0x62, symbol: "speaker.wave.2.fill") }
            }

            WarmthRow()

            LazyVGrid(columns: [GridItem(.flexible(), spacing: DS.gap), GridItem(.flexible(), spacing: DS.gap)], spacing: DS.gap) {
                if store.settings.otherMacInput != nil {
                    ControlTile(title: "Switch", subtitle: "To \(store.settings.otherMacName)  ⌥\\",
                                symbol: "arrow.left.arrow.right", tint: .blue, on: false) { store.switchToOtherComputer() }
                }
                if store.caps?.supports(0x16) == true {
                    ControlTile(title: "White Point", subtitle: store.whitePoint.on ? "Whites dimmed \(store.whitePoint.level)%" : "Off",
                                symbol: "circle.righthalf.filled", tint: .indigo, on: store.whitePoint.on) {
                        store.setWhitePoint(on: !store.whitePoint.on)
                    }
                }
            }
            if store.whitePoint.on { WhitePointSlider() }

            if let inputs = store.caps?.vcp[0x60], !inputs.isEmpty {
                section("Input") {
                    FlowChips(items: inputs.map { v in
                        (store.name(code: 0x60, value: v), currentInput == v, { store.set(0x60, v, debounce: 0) })
                    })
                }
            }
            if !store.scenes.isEmpty {
                section("Scenes") {
                    FlowChips(items: store.scenes.map { sc in (sc.name, false, { store.apply(sc) }) })
                }
            }

            Divider()
            HStack {
                Button { openWindow(id: "main"); NSApp.activate(ignoringOtherApps: true) } label: {
                    Label("Open Monitor Pilot", systemImage: "macwindow")
                }
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
            }
            .buttonStyle(.borderless)
            .font(.callout)
        }
        .padding(14)
        .frame(width: 380)
    }

    private var header: some View {
        HStack(spacing: 10) {
            IconBadge(symbol: "display", tint: .blue, on: store.caps != nil, size: 34)
            VStack(alignment: .leading, spacing: 3) {
                Text(store.caps?.model ?? "Monitor").font(.headline)
                if store.caps == nil {
                    StatusPill(text: store.busy ? "Looking for the monitor" : "Not connected", color: .orange)
                } else if store.kvmAway {
                    StatusPill(text: "On \(currentInput.map { store.name(code: 0x60, value: $0) } ?? "another input")", color: .orange)
                } else {
                    StatusPill(text: "Showing \(currentInput.map { store.name(code: 0x60, value: $0) } ?? "this Mac")", color: .green)
                }
            }
            Spacer()
            if store.busy { ProgressView().controlSize(.small) }
            Button { store.refreshAll() } label: { Image(systemName: "arrow.clockwise") }
                .buttonStyle(.borderless).help("Read the monitor again")
        }
    }

    private func section<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            content()
        }
    }
}

/// Capsule buttons that wrap onto new lines, the selected one filled.
struct FlowChips: View {
    let items: [(String, Bool, () -> Void)]

    var body: some View {
        WrapLayout(spacing: 6) {
            ForEach(items.indices, id: \.self) { i in
                let item = items[i]
                Button(action: item.2) {
                    Text(item.0).font(.callout.weight(item.1 ? .semibold : .regular))
                        .padding(.horizontal, 11).padding(.vertical, 5)
                        .foregroundStyle(item.1 ? Color.white : Color.primary)
                        .background(item.1 ? AnyShapeStyle(Color.accentColor.gradient) : AnyShapeStyle(Color.primary.opacity(0.07)), in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// Lays children out in rows, wrapping when a row is full.
struct WrapLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 340
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > 0 && x + s.width > width { x = 0; y += row + spacing; row = 0 }
            x += s.width + spacing
            row = max(row, s.height)
        }
        return CGSize(width: width, height: y + row)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, row: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > bounds.minX && x + s.width > bounds.maxX { x = bounds.minX; y += row + spacing; row = 0 }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(s))
            x += s.width + spacing
            row = max(row, s.height)
        }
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

    /// Colour of the page's icon, like the System Settings sidebar.
    var tint: Color {
        switch self {
        case .overview: return .blue
        case .controls: return .gray
        case .warmth: return .orange
        case .scenes: return .purple
        case .connections: return .teal
        case .refreshCheck: return .green
        case .usbMap: return .indigo
        case .ethernet: return .cyan
        case .kvm: return .blue
        case .arrange: return .mint
        case .automation: return .pink
        case .allCodes: return .brown
        case .log: return .secondary
        }
    }

    /// One line on what the page is for, under its title.
    var subtitle: String {
        switch self {
        case .overview: return "What the monitor is doing right now."
        case .controls: return "Brightness, colour, inputs and sound, straight from the monitor."
        case .warmth: return "Warm colours after sunset and at bedtime, like f.lux."
        case .scenes: return "Save a look and bring it back in one click."
        case .connections: return "Cables, ports and the devices plugged into the monitor."
        case .refreshCheck: return "Check that the refresh rate you chose is really reaching the screen."
        case .usbMap: return "Everything on USB, and what sits behind what."
        case .ethernet: return "The monitor's network port: who has it and how fast."
        case .kvm: return "Share the monitor, keyboard and mouse between two computers."
        case .arrange: return "Move the front window into a layout with one shortcut."
        case .automation: return "Things the app does on its own: schedules, sleep and per-app modes."
        case .allCodes: return "Every setting the monitor reports, for troubleshooting."
        case .log: return "What the app did and when."
        }
    }

    /// Pages built on a grouped Form, which brings its own margins.
    var usesForm: Bool { [.controls, .warmth, .kvm, .arrange, .automation].contains(self) }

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
                        ForEach(group.1) { p in
                            Label { Text(p.rawValue) } icon: { SquareIcon(symbol: p.icon, tint: p.tint) }.tag(p)
                        }
                    }
                }
            }
            .navigationSplitViewColumnWidth(min: 170, ideal: 190, max: 240)
        } detail: {
            let p = page ?? .overview
            VStack(alignment: .leading, spacing: 0) {
                // A grouped Form centres its sections in a column about 600 points wide, so on
                // those pages the header sits in the same column.
                PageHeader(page: p)
                    .frame(maxWidth: p.usesForm ? 600 : .infinity)
                    .frame(maxWidth: .infinity, alignment: p.usesForm ? .center : .leading)
                    .padding(.horizontal, 24).padding(.top, 18).padding(.bottom, p.usesForm ? 0 : 12)
                detail(p)
                    .scrollContentBackground(p.usesForm ? .hidden : .automatic)
                    .padding(.horizontal, p.usesForm ? 0 : 24)
                    .padding(.bottom, p.usesForm ? 0 : 20)
            }
                .groupBoxStyle(CardGroupBoxStyle())
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .navigationTitle("Monitor Pilot")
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
    @EnvironmentObject var warmth: WarmthController

    func v(_ c: UInt8) -> String { store.readings[c].map(VCPCatalog.pretty) ?? "—" }
    private var input: Int? { store.readings[0x60].map { $0.current & 0xFF } }

    var body: some View {
        let facts = ScreenFacts.external()
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                hero
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 10)], spacing: 10) {
                    StatCard(title: "Brightness", symbol: "sun.max.fill",
                             value: store.readings[0x10].map { "\($0.current)%" } ?? "—",
                             detail: brightnessDetail, tint: .yellow)
                    StatCard(title: "Warmth", symbol: "sun.horizon.fill",
                             value: warmth.settings.on ? WarmthRules.kelvinLabel(warmth.target.kelvin) : "Off",
                             detail: warmth.settings.on ? warmth.target.phase.rawValue : "Normal colours", tint: .orange)
                    StatCard(title: "Refresh", symbol: "speedometer", value: facts?.refresh ?? "—",
                             detail: facts.map { $0.resolution.components(separatedBy: "  ").first ?? "" }, tint: .green)
                    StatCard(title: "Sleep timer", symbol: "moon.zzz.fill",
                             value: store.settings.idleSleepOn ? "After \(SleepTimer.duration(store.settings.idleSleepMinutes))" : "Off",
                             detail: store.settings.onTimerOn ? "and after \(SleepTimer.duration(store.settings.onTimerMinutes)) on" : "with no keyboard or mouse",
                             tint: .indigo)
                    StatCard(title: "White point", symbol: "circle.righthalf.filled",
                             value: store.whitePoint.on ? "\(store.whitePoint.level)% dimmer" : "Off",
                             detail: "Inside the monitor", tint: .purple)
                    StatCard(title: "Used for", symbol: "clock.fill", value: v(0xC0), detail: "Monitor's own count", tint: .gray)
                }
                GroupBox("Monitor") {
                    Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                        InfoRow(label: "Model", value: store.caps?.model ?? "—")
                        InfoRow(label: "Firmware", value: v(0xC9))
                        InfoRow(label: "MCCS version", value: store.caps?.mccsVersion ?? v(0xDF))
                        InfoRow(label: "Panel type", value: store.caps?.type ?? "—")
                        InfoRow(label: "Power", value: v(0xD6))
                        InfoRow(label: "Live signal", value: "\(v(0xAE)) at \(v(0xAC))")
                        InfoRow(label: "Preset mode", value: v(0xE2))
                        InfoRow(label: "PiP / PbP", value: v(0xE9))
                        InfoRow(label: "Controllable codes", value: "\(store.caps?.codes.count ?? 0) (\(store.failures.count) didn't answer)")
                    }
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
                        }
                    }
                }
                UpdateBox()
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var brightnessDetail: String {
        guard store.settings.scheduleOn else { return "No schedule" }
        if store.settings.brightnessHoldUntil.map({ $0 > Date() }) == true { return "Set by hand" }
        return ScheduleRules.isDay(at: Date(), store.settings.brightnessSchedule) ? "Day schedule" : "Night schedule"
    }

    /// Alexa-style state header: what the monitor is, whether it answers, what it shows.
    private var hero: some View {
        HStack(spacing: 14) {
            IconBadge(symbol: "display", tint: .blue, on: store.caps != nil, size: 52)
            VStack(alignment: .leading, spacing: 5) {
                Text(store.caps?.model ?? "No monitor yet").font(.title3.bold())
                HStack(spacing: 8) {
                    if store.caps == nil {
                        StatusPill(text: store.busy ? "Looking for the monitor" : "Not answering over DDC/CI", color: .orange)
                    } else if store.kvmAway {
                        StatusPill(text: "Showing \(input.map { store.name(code: 0x60, value: $0) } ?? "another input")", color: .orange)
                    } else {
                        StatusPill(text: "Connected", color: .green)
                        if let i = input { Text("Showing \(store.name(code: 0x60, value: i))").font(.callout).foregroundStyle(.secondary) }
                    }
                }
                if let t = store.lastRefresh {
                    Text("Read at \(t.formatted(date: .omitted, time: .shortened))").font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            if store.busy { ProgressView().controlSize(.small) }
            if store.settings.otherMacInput != nil {
                Button { store.toggleComputer() } label: {
                    Label(store.kvmAway ? "Switch to this Mac" : "Switch to \(store.settings.otherMacName)", systemImage: "arrow.left.arrow.right")
                }
                .buttonStyle(.borderedProminent).controlSize(.large)
            }
        }
        .padding(16)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: DS.cardRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: DS.cardRadius, style: .continuous).strokeBorder(Color(nsColor: .separatorColor), lineWidth: 0.5))
    }
}

struct ControlsTab: View {
    @EnvironmentObject var store: MonitorStore
    @State private var confirmReset = false

    var body: some View {
        Form {
            Section {
                VCPSlider(code: 0x10, icon: "sun.max")
                ScheduleHoldNote()
                VCPSlider(code: 0x12, icon: "circle.lefthalf.filled")
                VCPSlider(code: 0x87, icon: "triangle")
                VCPPicker(code: 0xE2)
                VCPPicker(code: 0x14)
            } header: { SectionHeader(title: "Picture", symbol: "photo") }
            Section {
                WhitePointRow(showHelp: true)
            } header: { SectionHeader(title: "Reduce White Point", symbol: "circle.righthalf.filled") }
            Section {
                VCPSlider(code: 0x16, icon: "r.circle")
                VCPSlider(code: 0x18, icon: "g.circle")
                VCPSlider(code: 0x1A, icon: "b.circle")
            } header: { SectionHeader(title: "Colour gains", symbol: "paintpalette", detail: "Only take effect with the User colour temperature preset.") }
            Section {
                VCPPicker(code: 0x60)
                VCPPicker(code: 0xE9)
                InputNicknames()
            } header: { SectionHeader(title: "Inputs and layout", symbol: "rectangle.on.rectangle", detail: "Nicknames show everywhere an input is named, like the menu bar panel.") }
            Section {
                VCPSlider(code: 0x62, icon: "speaker.wave.2")
                VCPPicker(code: 0xCC)
                VCPPicker(code: 0xD6)
            } header: { SectionHeader(title: "Sound and system", symbol: "speaker.wave.2") }
            Section {
                HStack {
                    Button("Restore brightness/contrast") { store.set(0x05, 1, debounce: 0) }
                    Button("Restore colors") { store.set(0x08, 1, debounce: 0) }
                    Button("Factory reset…", role: .destructive) { confirmReset = true }
                }
            } header: { SectionHeader(title: "Reset", symbol: "arrow.counterclockwise", detail: "Factory reset clears every setting in the monitor, including its own menus.") }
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

/// Scenes as tiles, like Philips Hue: the name, what it sets, Apply.
struct ScenesTab: View {
    @EnvironmentObject var store: MonitorStore
    @State private var newName = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    TextField("Scene name (e.g. Night reading)", text: $newName)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(save)
                    Button(action: save) { Label("Save current look", systemImage: "plus") }
                        .buttonStyle(.borderedProminent)
                }
                if store.scenes.isEmpty {
                    VStack(spacing: 8) {
                        IconBadge(symbol: "square.stack.fill", tint: .purple, on: true, size: 44)
                        Text("No scenes yet").font(.headline)
                        Text("Set the monitor the way you like it, name it above, and save. A scene keeps brightness, contrast, colour, sharpness, volume and preset.")
                            .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 380)
                    }
                    .frame(maxWidth: .infinity).padding(28)
                    .cardSurface()
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 10)], spacing: 10) {
                        ForEach(store.scenes) { sc in card(sc) }
                    }
                    Text("Scenes also show in the menu bar panel. One that includes brightness counts as a brightness set by hand, so the schedule leaves it alone until its next change.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func save() {
        store.saveScene(named: newName.isEmpty ? "Scene \(store.scenes.count + 1)" : newName)
        newName = ""
    }

    private func card(_ sc: Scene) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 9) {
                IconBadge(symbol: "square.stack.fill", tint: .purple, on: true)
                Text(sc.name).font(.headline).lineLimit(1)
                Spacer()
                Button(role: .destructive) { store.removeScene(sc) } label: { Image(systemName: "trash") }
                    .buttonStyle(.borderless).help("Delete this scene")
            }
            Text(sc.values.sorted { $0.key < $1.key }.map { k, v in
                let c = UInt8(k, radix: 16) ?? 0
                let value = VCPCatalog.info(c).kind == .slider ? "\(v)%" : store.name(code: c, value: v)
                return "\(VCPCatalog.info(c).name) \(value)"
            }.joined(separator: " · "))
                .font(.caption).foregroundStyle(.secondary).lineLimit(3)
                .frame(maxWidth: .infinity, minHeight: 30, alignment: .topLeading)
            Button("Apply") { store.apply(sc) }.controlSize(.small)
        }
        .padding(12)
        .cardSurface()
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
