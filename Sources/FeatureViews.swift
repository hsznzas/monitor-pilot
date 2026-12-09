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
            Section("Auto Mode: switch color preset per app") {
                Toggle("Turn on Auto Mode", isOn: $store.settings.autoModeOn)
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
                    }
                }
                Menu("Add a running app") {
                    ForEach(NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }, id: \.processIdentifier) { app in
                        Button(app.localizedName ?? "?") {
                            if let b = app.bundleIdentifier { store.settings.autoModeApps[b] = store.settings.autoModeDefault }
                        }
                    }
                }
                Text("Name the preset numbers in the All codes tab after you try them on the monitor.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Power Nap: when the screen saver starts") {
                Toggle("Turn on Power Nap", isOn: $store.settings.powerNapOn)
                Picker("Action", selection: $store.settings.powerNapSleep) {
                    Text("Dim brightness to 0").tag(false)
                    Text("Put monitor to sleep").tag(true)
                }.pickerStyle(.segmented)
            }
            SleepTimerSection()
            Section("Brightness schedule") {
                Toggle("Turn on schedule", isOn: $store.settings.scheduleOn)
                    .onChange(of: store.settings.scheduleOn) { store.automation?.resumeSchedule() }
                Stepper("Day starts at \(store.settings.dayStartHour):00", value: $store.settings.dayStartHour, in: 0...23)
                Stepper("Night starts at \(store.settings.nightStartHour):00", value: $store.settings.nightStartHour, in: 0...23)
                HStack { Text("Day brightness"); Slider(value: intBinding(\.dayBrightness), in: 0...100); Text("\(store.settings.dayBrightness)").monospacedDigit() }
                HStack { Text("Night brightness"); Slider(value: intBinding(\.nightBrightness), in: 0...100); Text("\(store.settings.nightBrightness)").monospacedDigit() }
                ScheduleHoldNote()
                Text("Switches on the hour you set, not at sunset. A brightness you set by hand (the slider, a scene, or the monitor's own buttons) stays until the next day or night start, then the schedule takes over again.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Backup") {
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
            }
        }.formStyle(.grouped)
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
