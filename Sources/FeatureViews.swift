import SwiftUI

// MARK: - KVM (Dell "Input Manager" + "KVM")

struct KVMTab: View {
    @EnvironmentObject var store: MonitorStore

    var inputs: [Int] { store.caps?.vcp[0x60] ?? [] }

    func inputPicker(_ title: String, _ key: WritableKeyPath<PilotSettings, Int?>) -> some View {
        Picker(title, selection: Binding(get: { store.settings[keyPath: key] ?? -1 },
                                         set: { store.settings[keyPath: key] = $0 < 0 ? nil : $0 })) {
            Text("Not set").tag(-1)
            ForEach(inputs, id: \.self) { Text(store.name(code: 0x60, value: $0)).tag($0) }
        }
    }

    var body: some View {
        let current = store.readings[0x60].map { $0.current & 0xFF }
        Form {
            Section {
                HStack(spacing: 10) {
                    computerTile("This Mac", symbol: "macmini.fill", input: store.settings.thisMacInput, current: current)
                    Button { store.toggleComputer() } label: {
                        Image(systemName: "arrow.left.arrow.right").font(.title3.weight(.semibold))
                            .frame(width: 44, height: 44)
                            .background(Color.accentColor.gradient, in: Circle())
                            .foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)
                    .help("Switch computers (Option+\\)")
                    .disabled(store.settings.otherMacInput == nil)
                    computerTile(store.settings.otherMacName, symbol: "laptopcomputer", input: store.settings.otherMacInput, current: current)
                }
            }
            Section("Your two computers") {
                inputPicker("This Mac is on", \.thisMacInput)
                TextField("Other computer's name", text: $store.settings.otherMacName)
                inputPicker("\(store.settings.otherMacName) is on", \.otherMacInput)
                Text("The monitor's KVM moves your keyboard, mouse, webcam and mic along with the picture. Set the pairing once in the monitor menu: USB → pick which upstream port goes with each input.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if store.usbStayedBehind {
                Section {
                    UsbPairingHelp()
                }
            }
            Section("Switch") {
                HStack {
                    Button("Switch to \(store.settings.otherMacName)") { store.switchToOtherComputer() }
                        .buttonStyle(.borderedProminent)
                        .disabled(store.settings.otherMacInput == nil)
                    Text("or press Option+\\ anywhere").foregroundStyle(.secondary)
                }
                Toggle("Option+\\ switches computers", isOn: Binding(
                    get: { store.settings.useOptionBackslash },
                    set: { store.settings.optionBackslash = $0; store.automation?.reloadHotkeys() }))
                Toggle("⌃⌥⌘K also switches computers", isOn: $store.settings.kvmHotkey)
                    .onChange(of: store.settings.kvmHotkey) { store.automation?.reloadHotkeys() }
                if let c = current { Text("Showing now: \(store.name(code: 0x60, value: c))").foregroundStyle(.secondary) }
                Text("Install Monitor Pilot on the \(store.settings.otherMacName) too, with the inputs flipped. After you switch, your keyboard moves to it, so pressing Option+\\ there brings you back.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Picture by picture (see both computers)") {
                VCPPicker(code: 0xE9)
                Text("Put both computers on screen side by side. The keyboard and mouse stay with the left (main) picture.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Input names") { InputNicknames() }
        }.formStyle(.grouped)
    }
}

extension KVMTab {
    /// One computer as a tile, lit while the monitor shows it.
    func computerTile(_ name: String, symbol: String, input: Int?, current: Int?) -> some View {
        let showing = input != nil && input == current
        return VStack(spacing: 8) {
            IconBadge(symbol: symbol, tint: .blue, on: showing, size: 40)
            Text(name).font(.headline).lineLimit(1)
            Text(input.map { store.name(code: 0x60, value: $0) } ?? "Input not set")
                .font(.caption).foregroundStyle(.secondary)
            StatusPill(text: showing ? "On screen" : "Waiting", color: showing ? .green : .gray)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 14)
        .tileSurface(on: showing, tint: .blue)
    }
}

/// What to do when the picture switches but the USB devices don't follow.
struct UsbPairingHelp: View {
    @EnvironmentObject var store: MonitorStore
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Last switch: the picture moved, but your desk USB stayed on this Mac", systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange).font(.headline)
            Text("The monitor decides which computer gets the USB ports. Set it once on the monitor:")
            Text("""
            1. Press the joystick on the back of the monitor, open **USB** (on some firmware it's under **Others → USB Selection**).
            2. Set **Thunderbolt** → **Thunderbolt upstream** (the \(store.settings.otherMacName)).
            3. Set **HDMI 1** → **USB-C upstream** (this Mac mini).
            4. Make sure the \(store.settings.otherMacName) is awake and its Thunderbolt cable is in the monitor's Thunderbolt **upstream** port (the one with the laptop / power icon).
            """)
            Text("After that, switching the picture moves the keyboard, mouse, webcam and mics with it.")
                .foregroundStyle(.secondary)
            Button("I fixed it, hide this") { store.usbStayedBehind = false }
        }
    }
}

// MARK: - Automation (Dell "Auto Mode", "Power Nap", "Schedule")

struct AutomationTab: View {
    @EnvironmentObject var store: MonitorStore

    var presets: [Int] { store.caps?.vcp[0xE2] ?? [] }

    var body: some View {
        Form {
            scheduleSection
            SleepTimerSection()
            Section {
                Toggle(isOn: $store.settings.powerNapOn) {
                    SettingLabel(title: "Power Nap", detail: "When this Mac's screen saver starts. Skipped while the monitor shows the other computer.",
                                 symbol: "powersleep", tint: .teal)
                }
                if store.settings.powerNapOn {
                    Picker("Action", selection: $store.settings.powerNapSleep) {
                        Text("Dim brightness to 0").tag(false)
                        Text("Put monitor to sleep").tag(true)
                    }.pickerStyle(.segmented)
                }
            } header: { SectionHeader(title: "Screen saver", symbol: "sparkles.tv") }
            Section {
                Toggle(isOn: $store.settings.autoModeOn) {
                    SettingLabel(title: "Auto Mode", detail: "Switch the monitor's colour preset by the app in front.",
                                 symbol: "app.badge.checkmark", tint: .blue)
                }
                if store.settings.autoModeOn {
                    Picker("All other apps", selection: $store.settings.autoModeDefault) {
                        ForEach(presets, id: \.self) { Text(store.name(code: 0xE2, value: $0)).tag($0) }
                    }
                    ForEach(store.settings.autoModeApps.keys.sorted(), id: \.self) { bundle in
                        HStack {
                            Text(appName(bundle)).frame(width: 180, alignment: .leading)
                            Picker("", selection: Binding(get: { store.settings.autoModeApps[bundle] ?? 0 },
                                                          set: { store.settings.autoModeApps[bundle] = $0 })) {
                                ForEach(presets, id: \.self) { Text(store.name(code: 0xE2, value: $0)).tag($0) }
                            }
                            Button(role: .destructive) { store.settings.autoModeApps[bundle] = nil } label: { Image(systemName: "minus.circle") }
                                .buttonStyle(.borderless)
                        }
                    }
                    Menu("Add a running app") {
                        ForEach(NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }, id: \.processIdentifier) { app in
                            Button(app.localizedName ?? "?") {
                                if let b = app.bundleIdentifier { store.settings.autoModeApps[b] = store.settings.autoModeDefault }
                            }
                        }
                    }.fixedSize()
                    Text("Name the preset numbers in the All codes tab after you try them on the monitor.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            } header: { SectionHeader(title: "Per app", symbol: "square.grid.2x2") }
            Section {
                HStack {
                    Button("Copy all settings") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(store.settingsJSON(), forType: .string)
                        store.note("Settings copied to clipboard")
                    }
                    Button("Paste settings") {
                        let ok = store.importSettings(NSPasteboard.general.string(forType: .string) ?? "")
                        if !ok { store.note("Clipboard doesn't hold Monitor Pilot settings") }
                    }
                }
                Text("Use this to copy your setup to the \(store.settings.otherMacName).").font(.caption).foregroundStyle(.secondary)
            } header: { SectionHeader(title: "Backup", symbol: "externaldrive") }
        }.formStyle(.grouped)
    }

    /// Hatch-style: the state now, then a card each for day and night with the level on the right.
    private var scheduleSection: some View {
        Section {
            Toggle(isOn: $store.settings.scheduleOn) {
                SettingLabel(title: "Brightness schedule", detail: "One brightness by day, another by night, switching on the hour you set.",
                             symbol: "sun.max.fill", tint: .yellow)
            }
            .onChange(of: store.settings.scheduleOn) { store.automation?.resumeSchedule() }
            if store.settings.scheduleOn {
                TimelineView(.periodic(from: .now, by: 60)) { ctx in
                    let sched = store.settings.brightnessSchedule
                    let day = ScheduleRules.isDay(at: ctx.date, sched)
                    HStack(spacing: 8) {
                        StatusPill(text: (day ? "Day" : "Night") + " · \(ScheduleRules.target(at: ctx.date, sched))%", color: day ? .yellow : .indigo)
                        if let next = ScheduleRules.nextChange(after: ctx.date, sched) {
                            Text("\(day ? "Night" : "Day") brightness \(next.brightness)% at \(next.at.formatted(date: .omitted, time: .shortened))")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                periodRow("Daytime", symbol: "sun.max.fill", tint: .yellow, hour: $store.settings.dayStartHour, level: \.dayBrightness)
                periodRow("Night", symbol: "moon.fill", tint: .indigo, hour: $store.settings.nightStartHour, level: \.nightBrightness)
                ScheduleHoldNote()
                Text("It follows the clock, not the sun. A brightness you set by hand (the slider, a scene, or the monitor's own buttons) stays until the next day or night start.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        } header: { SectionHeader(title: "Brightness", symbol: "sun.max") }
    }

    private func periodRow(_ title: String, symbol: String, tint: Color, hour: Binding<Int>, level: WritableKeyPath<PilotSettings, Int>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: symbol).foregroundStyle(tint)
                Text("\(title) brightness")
                Spacer()
                Text("\(store.settings[keyPath: level])%").font(.body.weight(.semibold)).monospacedDigit()
            }
            Slider(value: intBinding(level), in: 0...100)
            Stepper("Starts at \(hour.wrappedValue):00", value: hour, in: 0...23)
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }

    func intBinding(_ key: WritableKeyPath<PilotSettings, Int>) -> Binding<Double> {
        Binding(get: { Double(store.settings[keyPath: key]) }, set: { store.settings[keyPath: key] = Int($0) })
    }

    func appName(_ bundle: String) -> String {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle)
            .map { FileManager.default.displayName(atPath: $0.path) } ?? bundle
    }
}

// MARK: - Arrange (Dell "Easy Arrange")

struct ArrangeTab: View {
    @EnvironmentObject var store: MonitorStore
    @State private var trusted = WindowArranger.trusted

    var body: some View {
        Form {
            if !trusted {
                Section {
                    Text("Window moving needs Accessibility permission.")
                    Button("Grant permission") { WindowArranger.askForPermission() }
                    Button("I granted it, check again") { trusted = WindowArranger.trusted }
                }
            }
            Section("Layouts (move the front window)") {
                Toggle("Enable ⌃⌥⌘ shortcuts", isOn: $store.settings.arrangeHotkeys)
                    .onChange(of: store.settings.arrangeHotkeys) { store.automation?.reloadHotkeys() }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150))], spacing: 10) {
                    ForEach(WindowArranger.zones) { z in
                        Button { NSApp.hide(nil); DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { WindowArranger.move(to: z) } } label: {
                            VStack(spacing: 4) {
                                ZoneShape(rect: z.rect).frame(width: 110, height: 46)
                                Text(z.name).font(.caption)
                                Text("⌃⌥⌘" + (WindowArranger.hotkeyLabels[z.id] ?? "")).font(.caption2).foregroundStyle(.secondary)
                            }.padding(6)
                        }.buttonStyle(.plain)
                    }
                }
                Text("Clicking a layout hides this window and moves the app that was behind it.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }.formStyle(.grouped)
    }
}

struct ZoneShape: View {
    let rect: CGRect
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 4).stroke(.secondary)
                RoundedRectangle(cornerRadius: 3).fill(Color.accentColor.opacity(0.7))
                    .frame(width: g.size.width * rect.width - 4, height: g.size.height * rect.height - 4)
                    .offset(x: g.size.width * rect.minX + 2, y: g.size.height * rect.minY + 2)
            }
        }
    }
}

// MARK: - Cable insight section

struct CableInsightView: View {
    @EnvironmentObject var store: MonitorStore
    @State private var links: [LinkInsight] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let ext = RefreshCheck.externalDisplay(), let mode = CGDisplayCopyDisplayMode(ext.id), let input = store.readings[0x60] {
                let v = CableInsight.video(inputName: store.name(code: 0x60, value: input.current),
                                           width: mode.pixelWidth, height: mode.pixelHeight, hz: mode.refreshRate)
                GroupBox("Video cable") {
                    Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                        InfoRow(label: "Port", value: VCPCatalog.label(0x60, value: input.current))
                        InfoRow(label: "Carrying", value: v.mode)
                        InfoRow(label: "Data", value: v.bandwidth)
                        InfoRow(label: "Needs", value: v.needs)
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(6)
                }
            }
            GroupBox("USB cable to the monitor") {
                VStack(alignment: .leading, spacing: 6) {
                    if let up = links.first(where: { $0.name == "Monitor upstream cable" }) {
                        HStack {
                            Text(up.ok ? "Good" : "Slow").font(.caption.bold())
                                .padding(.horizontal, 8).padding(.vertical, 3)
                                .background((up.ok ? Color.green : .orange).opacity(0.15), in: Capsule())
                                .foregroundStyle(up.ok ? .green : .orange)
                            Text("Running at \(up.linkedAt). The monitor can do \(up.deviceSupports).")
                        }
                        Text(up.verdict).font(.caption).foregroundStyle(.secondary)
                    } else {
                        Text(store.kvmAway ? "Not connected right now: the KVM gave USB to \(store.settings.otherMacName)."
                                           : "Not connected. Plug the monitor's USB-C upstream port into this Mac.")
                            .foregroundStyle(.secondary)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(6)
            }
        }
        .onAppear { links = CableInsight.usbLinks() }
        .onChange(of: store.deviceGeneration) { links = CableInsight.usbLinks() }
    }
}
