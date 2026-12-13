import SwiftUI

/// A swatch of a colour temperature, as it will look on screen.
struct WarmthSwatch: View {
    let kelvin: Double
    var darkroom = false
    var dim = 1.0
    var body: some View {
        let g = WarmthRules.gains(kelvin: kelvin)
        RoundedRectangle(cornerRadius: 5)
            .fill(darkroom ? Color(red: 0.75 * dim, green: 0, blue: 0)
                           : Color(red: g.r * dim, green: g.g * dim, blue: g.b * dim))
            .overlay(RoundedRectangle(cornerRadius: 5).stroke(.secondary.opacity(0.4)))
    }
}

/// The Warmth slider: drag right and the screen goes yellow, then orange, then a dark red.
/// The colour shows at once and holds until the schedule's next change (sunset, bedtime, wake
/// or sunrise), the same way a brightness set by hand holds. Resume schedule ends it early.
struct WarmthNowSlider: View {
    @EnvironmentObject var warmth: WarmthController
    var showTitle = true

    var body: some View {
        let showing = warmth.settings.on && warmth.target.phase != .paused && warmth.target.phase != .off
        let k = showing ? warmth.target.kelvin : 6500
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                if showTitle { Text("Colour").font(.caption).frame(width: 44, alignment: .leading) }
                Image(systemName: "sun.max").font(.caption).foregroundStyle(.secondary)
                VStack(spacing: 1) {
                    Slider(value: Binding(get: { WarmthRules.sliderPosition(kelvin: k) },
                                          set: { warmth.setWarmth(kelvin: WarmthRules.sliderKelvin($0)) }),
                           in: 0...1)
                    WarmthScale().frame(height: 4).padding(.horizontal, 2)
                }
                Image(systemName: "flame.fill").font(.caption).foregroundStyle(.red)
                Text("\(WarmthRules.kelvinLabel(k))").font(.caption).monospacedDigit().frame(width: 44, alignment: .trailing)
            }
            HStack(spacing: 6) {
                if let line = warmth.holdLine {
                    Image(systemName: "hand.raised.fill").font(.caption2).foregroundStyle(.orange)
                    Text(line).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                    Spacer(minLength: 4)
                    Button("Resume schedule") { warmth.resumeSchedule() }.controlSize(.mini)
                } else {
                    Text(showing ? WarmthRules.kelvinName(k) : "Normal").font(.caption2).foregroundStyle(.secondary)
                }
            }.padding(.leading, showTitle ? 50 : 0)
        }
    }
}

/// The colours along the Warmth slider, white to dark red.
struct WarmthScale: View {
    var body: some View {
        let stops: [Gradient.Stop] = (0...24).map { i in
            let p = Double(i) / 24
            let g = WarmthRules.gains(kelvin: WarmthRules.sliderKelvin(p))
            return .init(color: Color(red: g.r, green: g.g, blue: g.b), location: p)
        }
        Capsule().fill(LinearGradient(stops: stops, startPoint: .leading, endPoint: .trailing))
            .overlay(Capsule().stroke(.secondary.opacity(0.3), lineWidth: 0.5))
    }
}

/// Warmth in the menu bar panel: a Control Center module with its state, the colour slider,
/// and four small tiles for the moments you reach for it (Darkroom, Movie, Pause, Darkest).
struct WarmthRow: View {
    @EnvironmentObject var warmth: WarmthController
    @State private var pauseChoices = false

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 9) {
                IconBadge(symbol: "sun.horizon.fill", tint: .orange, on: warmth.settings.on)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Warmth").font(.callout.weight(.semibold))
                    Text(warmth.settings.on ? warmth.statusLine : "Off").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                WarmthSwatch(kelvin: warmth.target.kelvin, darkroom: warmth.target.darkroom, dim: max(warmth.target.dim, 0.3))
                    .frame(width: 22, height: 14)
                Toggle("Warmth", isOn: Binding(get: { warmth.settings.on }, set: { warmth.setOn($0) }))
                    .toggleStyle(.switch).labelsHidden().controlSize(.small)
            }
            WarmthNowSlider(showTitle: false)
            if warmth.settings.on {
                if !warmth.isHeld, let next = warmth.nextLine {
                    Text(next).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
                HStack(spacing: 6) {
                    ControlTile(title: "Darkroom", symbol: "eye.fill", tint: .red, on: warmth.settings.darkroom, compact: true) { warmth.toggleDarkroom() }
                    ControlTile(title: "Movie", symbol: "film.fill", tint: .purple, on: warmth.settings.movieUntil != nil, compact: true) { warmth.toggleMovie() }
                    if warmth.settings.disabledUntil != nil {
                        ControlTile(title: "Resume", symbol: "play.fill", tint: .green, on: true, compact: true) { warmth.resume() }
                    } else {
                        ControlTile(title: "Pause", symbol: "pause.fill", tint: .gray, on: false, compact: true) { pauseChoices = true }
                            .popover(isPresented: $pauseChoices, arrowEdge: .bottom) {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("Pause Warmth").font(.headline).padding(.bottom, 2)
                                    Button("For an hour") { pauseChoices = false; warmth.disableForAnHour() }
                                    Button("Until sunrise") { pauseChoices = false; warmth.disableUntilSunrise() }
                                    if let name = warmth.frontAppName {
                                        Button("While \(name) is in front") { pauseChoices = false; warmth.disableForFrontApp() }
                                    }
                                }
                                .buttonStyle(.borderless)
                                .padding(12)
                            }
                    }
                    ControlTile(title: "Darkest", symbol: "moon.stars.fill", tint: .indigo, on: false, compact: true) { warmth.darkest() }
                }
                if warmth.settings.dim < 0.995 {
                    // Only once Darkest or the dim shortcut has lowered it, so it is never
                    // mistaken for the colour slider. 100% puts the light back.
                    WideSlider(title: "Dimmed", symbol: "sun.min.fill",
                               value: Binding(get: { (warmth.settings.dim - WarmthRules.dimRange.lowerBound) / (1 - WarmthRules.dimRange.lowerBound) },
                                              set: { warmth.settings.dim = WarmthRules.clampDim(WarmthRules.dimRange.lowerBound + $0 * (1 - WarmthRules.dimRange.lowerBound)) }),
                               label: "\(Int((warmth.settings.dim * 100).rounded()))%")
                }
            }
        }
        .padding(10)
        .tileSurface()
    }
}

/// The Warmth page: f.lux-style colours that follow the sun.
struct WarmthTab: View {
    @EnvironmentObject var warmth: WarmthController
    @State private var place = ""
    @State private var latText = ""
    @State private var lonText = ""

    var body: some View {
        Form {
            Section {
                Toggle(isOn: Binding(get: { warmth.settings.on }, set: { warmth.setOn($0) })) {
                    SettingLabel(title: "Warm the screen after sunset",
                                 detail: "Normal colours by day, warm light at night, warmest at bedtime.",
                                 symbol: "sun.horizon.fill", tint: .orange)
                }.toggleStyle(.switch)
                HStack(spacing: 12) {
                    WarmthSwatch(kelvin: warmth.target.kelvin, darkroom: warmth.target.darkroom, dim: max(warmth.target.dim, 0.3))
                        .frame(width: 44, height: 30)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(warmth.statusLine).font(.title3.bold())
                        TimelineView(.periodic(from: .now, by: 30)) { _ in
                            Text(warmth.nextLine ?? "").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                WarmthNowSlider()
                Text("Drag right for yellow, orange, then dark red. Your colour stays until the schedule's next change, then the schedule takes over.")
                    .font(.caption).foregroundStyle(.secondary)
                TimelineView(.periodic(from: .now, by: 60)) { _ in DayStrip() }
                    .frame(height: 30)
            }

            colours
            schedule
            location
            effects
            pausing
            shortcuts

            Section {
                Text("Warmth changes the colours this Mac sends to every screen, the same way f.lux does, so it works on any display and fades smoothly. It is not stored in the monitor, so the other computer is not affected. For dimming inside the monitor, use Reduce White Point on the Controls page. If macOS Night Shift is on too, the two add up, so turn Night Shift off in System Settings › Displays.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.grouped)
        .onAppear {
            place = warmth.settings.placeName ?? ""
            latText = warmth.settings.latitude.map { String($0) } ?? ""
            lonText = warmth.settings.longitude.map { String($0) } ?? ""
        }
        .onChange(of: warmth.settings.latitude) { latText = warmth.settings.latitude.map { String($0) } ?? "" }
        .onChange(of: warmth.settings.longitude) { lonText = warmth.settings.longitude.map { String($0) } ?? "" }
        .onChange(of: warmth.settings.placeName) { place = warmth.settings.placeName ?? "" }
    }

    // MARK: Sections

    private var colours: some View {
        Section("Colours") {
            Picker("Preset", selection: Binding(get: { warmth.settings.preset }, set: { warmth.applyPreset($0) })) {
                ForEach(WarmthPreset.all) { Text($0.name).tag($0.id) }
                if WarmthPreset.find(warmth.settings.preset) == nil { Text("Custom").tag(warmth.settings.preset) }
            }
            if let p = WarmthPreset.find(warmth.settings.preset) {
                Text(p.note).font(.caption).foregroundStyle(.secondary)
            }
            KelvinSlider(title: "Daytime", icon: "sun.max", value: \.dayK)
            KelvinSlider(title: "Sunset", icon: "sunset", value: \.sunsetK)
            Toggle("Bedtime colour", isOn: $warmth.settings.bedtimeOn)
            if warmth.settings.bedtimeOn {
                KelvinSlider(title: "Bedtime", icon: "moon.zzz", value: \.bedK)
            }
            Text("Lower is warmer. 1200K (Ember) has no blue and very little green; 500K (Deep red) is the warmest, a dim red. Moving a slider shows that colour for a moment.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var schedule: some View {
        Section("Schedule") {
            DatePicker("Wake time", selection: Binding(
                get: { Calendar.current.startOfDay(for: Date()).addingTimeInterval(Double(warmth.settings.wakeMinutes) * 60) },
                set: { d in
                    let c = Calendar.current.dateComponents([.hour, .minute], from: d)
                    warmth.settings.wakeMinutes = (c.hour ?? 7) * 60 + (c.minute ?? 0)
                }), displayedComponents: .hourAndMinute)
            if warmth.settings.bedtimeOn {
                Stepper(value: $warmth.settings.bedtimeHours, in: 4...12, step: 0.5) {
                    Text("Bedtime starts \(hours(warmth.settings.bedtimeHours)) before waking, at \(WarmthRules.clock(warmth.settings.wakeMinutes - Int(warmth.settings.bedtimeHours * 60)))")
                }
            }
            Toggle("Sleep in on weekends (wake an hour later)", isOn: $warmth.settings.sleepInWeekends)
            Picker("Transition", selection: $warmth.settings.slowTransition) {
                Text("Fast (20 seconds)").tag(false)
                Text("Slow (60 minutes)").tag(true)
            }.pickerStyle(.segmented)
            Text("Weekends follow your Mac's region settings.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var location: some View {
        Section("Location (for sunrise and sunset)") {
            HStack {
                TextField("City", text: $place, prompt: Text("e.g. Riyadh, Saudi Arabia"))
                    .onSubmit { warmth.findPlace(place) }
                Button("Find") { warmth.findPlace(place) }.disabled(place.isEmpty || warmth.locating)
                Button("Use my location") { warmth.useCurrentLocation() }.disabled(warmth.locating)
                if warmth.locating { ProgressView().controlSize(.small) }
            }
            HStack {
                TextField("Latitude", text: $latText)
                TextField("Longitude", text: $lonText)
                Button("Set") {
                    if let la = Double(latText), let lo = Double(lonText), abs(la) <= 90, abs(lo) <= 180 {
                        var s = warmth.settings
                        s.latitude = la; s.longitude = lo; s.placeName = String(format: "%.3f, %.3f", la, lo)
                        warmth.settings = s
                    }
                }
            }
            if let msg = warmth.locationMessage {
                Text(msg).font(.caption).foregroundStyle(.orange)
            }
            let sun = WarmthRules.sun(on: Date(), settings: warmth.settings)
            if warmth.settings.latitude == nil {
                Text("No location yet, so Warmth uses 6:00 for sunrise and 18:00 for sunset.").font(.caption).foregroundStyle(.secondary)
            } else {
                switch sun.polar {
                case .alwaysDay: Text("The sun does not set at \(warmth.settings.placeName ?? "your location") today.").font(.caption)
                case .alwaysNight: Text("The sun does not rise at \(warmth.settings.placeName ?? "your location") today.").font(.caption)
                case .none:
                    Text("\(warmth.settings.placeName ?? "Your location"): sunrise \(sun.sunrise.map(WarmthController.time) ?? "—"), sunset \(sun.sunset.map(WarmthController.time) ?? "—")")
                        .font(.caption)
                }
            }
        }
    }

    private var effects: some View {
        Section("Effects") {
            Toggle("Darkroom: red on black, for night vision", isOn: $warmth.settings.darkroom)
            Toggle("Darkroom automatically at bedtime", isOn: $warmth.settings.darkroomAtBedtime)
                .disabled(!warmth.settings.bedtimeOn)
            HStack {
                Text("Extra dimming")
                Slider(value: Binding(get: { warmth.settings.dim }, set: { warmth.settings.dim = WarmthRules.clampDim($0) }),
                       in: WarmthRules.dimRange)
                Text("\(Int((warmth.settings.dim * 100).rounded()))%").monospacedDigit().frame(width: 40, alignment: .trailing)
            }
            HStack {
                Text("Bedtime dimming")
                Slider(value: Binding(get: { warmth.settings.bedtimeDim }, set: { warmth.settings.bedtimeDim = WarmthRules.clampDim($0) }),
                       in: WarmthRules.dimRange)
                Text("\(Int((warmth.settings.bedtimeDim * 100).rounded()))%").monospacedDigit().frame(width: 40, alignment: .trailing)
            }.disabled(!warmth.settings.bedtimeOn)
            HStack {
                Button("Darkest") { warmth.darkest() }
                Text("Darkroom at 5% light, the lowest level. Goes below the monitor's own minimum brightness.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Button(warmth.settings.movieUntil != nil ? "End movie mode" : "Movie mode (2.5 hours)") { warmth.toggleMovie() }
                if let m = warmth.settings.movieUntil {
                    Text("Until \(WarmthController.time(m))").font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("Keeps colours and shadow detail for films, a little warm.").font(.caption).foregroundStyle(.secondary)
                }
            }
            Toggle("Soft white: daytime like warm room light", isOn: $warmth.settings.softWhite)
            Toggle("Dark theme at sunset, light theme at sunrise", isOn: $warmth.settings.darkThemeAtSunset)
            if warmth.settings.darkThemeAtSunset {
                Text("macOS asks once to let Monitor Pilot control System Events. Say OK.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var pausing: some View {
        Section("Turn off for a while") {
            HStack {
                if let d = warmth.settings.disabledUntil {
                    Text("Paused until \(WarmthController.time(d))")
                    Button("Resume now") { warmth.resume() }.buttonStyle(.borderedProminent)
                } else {
                    Button("For an hour") { warmth.disableForAnHour() }
                    Button("Until sunrise") { warmth.disableUntilSunrise() }
                }
            }
            Toggle("Off while an app is full screen (videos, games, slides)", isOn: $warmth.settings.disableFullScreen)
            ForEach(warmth.settings.disabledApps.keys.sorted(), id: \.self) { bundle in
                HStack {
                    Text("Off while \(warmth.settings.disabledApps[bundle] ?? bundle) is in front")
                    Spacer()
                    Button(role: .destructive) { warmth.removeDisabledApp(bundle) } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.borderless)
                }
            }
            Menu("Add an app (for colour work like Photoshop)") {
                ForEach(NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && $0.bundleIdentifier != Bundle.main.bundleIdentifier }, id: \.processIdentifier) { app in
                    Button(app.localizedName ?? "?") {
                        if let b = app.bundleIdentifier { warmth.addDisabledApp(bundle: b, name: app.localizedName ?? b) }
                    }
                }
            }.fixedSize()
        }
    }

    private var shortcuts: some View {
        Section("Shortcuts and links") {
            Toggle("Keyboard shortcuts", isOn: $warmth.settings.hotkeys)
            if warmth.settings.hotkeys {
                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 4) {
                    ForEach(WarmthController.shortcutList, id: \.0) { item in
                        GridRow { Text(item.0).monospaced(); Text(item.1).foregroundStyle(.secondary) }
                    }
                }.font(.caption)
            }
            Text("Links for Raycast, Shortcuts or a Stream Deck: monitorpilot://warmth/on, off, toggle, darkroom, darkest, movie, hour, sunrise, resume, warmer, cooler, schedule (back to the schedule), dim/<percent>, <kelvin> (like warmth/2700, held until the next change).")
                .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
        }
    }

    private func hours(_ h: Double) -> String {
        h == h.rounded() ? "\(Int(h)) hours" : String(format: "%.1f hours", h)
    }
}

/// A slider for one of the three colours, labelled with lamp names.
struct KelvinSlider: View {
    @EnvironmentObject var warmth: WarmthController
    let title: String
    let icon: String
    let value: WritableKeyPath<WarmthSettings, Double>

    var body: some View {
        let k = warmth.settings[keyPath: value]
        HStack {
            Image(systemName: icon).frame(width: 20)
            Text(title).frame(width: 70, alignment: .leading)
            Slider(value: Binding(get: { k }, set: { v in
                let snapped = (v / 100).rounded() * 100
                var s = warmth.settings
                s[keyPath: value] = snapped
                let (day, sunset, bed) = (s.dayK, s.sunsetK, s.bedK)
                s.preset = WarmthPreset.all.first(where: { $0.day == day && $0.sunset == sunset && $0.bed == bed })?.id ?? "custom"
                warmth.settings = s
                warmth.preview(kelvin: snapped)
            }), in: WarmthRules.kelvinRange)
            WarmthSwatch(kelvin: k).frame(width: 22, height: 14)
            Text("\(WarmthRules.kelvinLabel(k)) \(WarmthRules.kelvinName(k))")
                .font(.caption).monospacedDigit().frame(width: 150, alignment: .leading)
        }
    }
}

/// Today from midnight to midnight, coloured by what Warmth will show, with a mark for now.
struct DayStrip: View {
    @EnvironmentObject var warmth: WarmthController

    var body: some View {
        let start = Calendar.current.startOfDay(for: Date())
        var s = warmth.settings
        s.on = true
        s.disabledUntil = nil
        s.movieUntil = nil
        s.holdK = nil
        let steps = 96
        let stops: [Gradient.Stop] = (0...steps).map { i in
            let t = start.addingTimeInterval(Double(i) / Double(steps) * 86400)
            let target = WarmthRules.target(at: t, settings: s)
            let g = WarmthRules.gains(kelvin: target.kelvin)
            let color = target.darkroom ? Color(red: 0.6, green: 0, blue: 0)
                                        : Color(red: g.r * target.dim, green: g.g * target.dim, blue: g.b * target.dim)
            return .init(color: color, location: Double(i) / Double(steps))
        }
        let nowFraction = Date().timeIntervalSince(start) / 86400
        return GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 4)
                    .fill(LinearGradient(stops: stops, startPoint: .leading, endPoint: .trailing))
                    .frame(height: 14)
                Rectangle().fill(.primary).frame(width: 2, height: 18)
                    .offset(x: geo.size.width * nowFraction - 1, y: -2)
                HStack {
                    Text("0:00"); Spacer(); Text("6:00"); Spacer(); Text("12:00"); Spacer(); Text("18:00"); Spacer(); Text("24:00")
                }.font(.caption2).foregroundStyle(.secondary).offset(y: 16)
            }
        }
    }
}
