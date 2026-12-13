import SwiftUI

/// The app's small design system: a mix of iOS Control Center (rounded tiles, wide sliders you
/// drag anywhere on, coloured round icons that light up when on) and native macOS settings
/// (grouped forms, a row title with a line of explanation under it, a header per page).
///
/// Patterns came from Mobbin references: Google Home and Philips Hue device tiles ("Light,
/// On • 100%"), Hatch's day and night brightness cards, Alexa's state header, Fitbit and Muse
/// status pills, and the page header plus described rows of Mistral, v0 and Notion settings.
enum DS {
    static let tileRadius: CGFloat = 14
    static let cardRadius: CGFloat = 12
    static let sliderHeight: CGFloat = 34
    static let gap: CGFloat = 8
}

// MARK: - Surfaces

/// A quiet rounded surface for grouping, like a Control Center module.
struct TileSurface: ViewModifier {
    var on = false
    var tint: Color = .accentColor
    func body(content: Content) -> some View {
        content
            .background(on ? AnyShapeStyle(tint.opacity(0.16)) : AnyShapeStyle(Color.primary.opacity(0.055)),
                        in: RoundedRectangle(cornerRadius: DS.tileRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: DS.tileRadius, style: .continuous)
                .strokeBorder(on ? tint.opacity(0.35) : Color.primary.opacity(0.07), lineWidth: 0.5))
    }
}

extension View {
    /// The white card of the main window, matching grouped form sections.
    func cardSurface() -> some View {
        background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: DS.cardRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: DS.cardRadius, style: .continuous)
                .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 0.5))
    }

    func tileSurface(on: Bool = false, tint: Color = .accentColor) -> some View {
        modifier(TileSurface(on: on, tint: tint))
    }
}

/// A card for the main window: title, optional symbol, content. Replaces GroupBox there.
struct CardGroupBoxStyle: GroupBoxStyle {
    func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            configuration.label.font(.headline)
            configuration.content
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: DS.cardRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: DS.cardRadius, style: .continuous)
            .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 0.5))
    }
}

// MARK: - Small pieces

/// A round icon that fills with colour when its feature is on, like Control Center.
struct IconBadge: View {
    let symbol: String
    var tint: Color = .accentColor
    var on = true
    var size: CGFloat = 28

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.46, weight: .semibold))
            .foregroundStyle(on ? Color.white : Color.primary.opacity(0.75))
            .frame(width: size, height: size)
            .background(on ? AnyShapeStyle(tint.gradient) : AnyShapeStyle(Color.primary.opacity(0.1)), in: Circle())
    }
}

/// A rounded-square icon, the way System Settings marks its pages.
struct SquareIcon: View {
    let symbol: String
    let tint: Color
    var size: CGFloat = 20

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.55, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(tint.gradient, in: RoundedRectangle(cornerRadius: size * 0.26, style: .continuous))
    }
}

/// A dot and a few words: Connected, Away, Paused.
struct StatusPill: View {
    let text: String
    var color: Color = .green

    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(text).font(.caption.weight(.medium)).lineLimit(1)
        }
        .padding(.horizontal, 8).padding(.vertical, 3)
        .background(color.opacity(0.13), in: Capsule())
    }
}

/// A form row label with a line of explanation under it.
struct SettingLabel: View {
    let title: String
    var detail: String?
    var symbol: String?
    var tint: Color = .accentColor

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            if let symbol { SquareIcon(symbol: symbol, tint: tint, size: 22).padding(.top, 1) }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if let detail {
                    Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

/// A section header with a symbol and an optional explanation, for grouped forms.
struct SectionHeader: View {
    let title: String
    var symbol: String?
    var detail: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                if let symbol { Image(systemName: symbol).foregroundStyle(.secondary) }
                Text(title)
            }
            if let detail {
                Text(detail).font(.caption).fontWeight(.regular).foregroundStyle(.secondary)
                    .textCase(nil).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: - Tiles

/// What a tile looks like, without its action, so a Button or a Menu can wear it.
struct TileFace: View {
    let title: String
    var subtitle: String?
    let symbol: String
    var tint: Color = .accentColor
    var on = false
    var compact = false

    var body: some View {
        Group {
            if compact {
                VStack(spacing: 5) {
                    IconBadge(symbol: symbol, tint: tint, on: on, size: 26)
                    Text(title).font(.caption2.weight(.medium)).lineLimit(1).minimumScaleFactor(0.8)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            } else {
                HStack(spacing: 9) {
                    IconBadge(symbol: symbol, tint: tint, on: on)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title).font(.callout.weight(.semibold)).lineLimit(1)
                        if let subtitle {
                            Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 10).padding(.vertical, 9)
            }
        }
        .contentShape(Rectangle())
        .tileSurface(on: on, tint: tint)
    }
}

/// A Control Center tile: round icon, title, one line of state. Click to toggle or act.
struct ControlTile: View {
    let title: String
    var subtitle: String?
    let symbol: String
    var tint: Color = .accentColor
    var on = false
    var compact = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            TileFace(title: title, subtitle: subtitle, symbol: symbol, tint: tint, on: on, compact: compact)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(on ? "On" : "Off")
    }
}

// MARK: - The wide slider

/// Control Center's wide slider: drag anywhere on it, the fill shows the level, the symbol and
/// name sit inside, the value on the right. Arrow keys and VoiceOver adjust it in steps.
struct WideSlider: View {
    let title: String
    let symbol: String
    /// 0...1
    @Binding var value: Double
    var label: String
    var tint: Color = .white
    /// Replaces the plain fill, e.g. the Warmth colours.
    var fill: AnyShapeStyle?
    var step = 0.05

    @State private var dragging = false

    var body: some View {
        GeometryReader { geo in
            let w = max(geo.size.width, 1)
            let v = min(max(value, 0), 1)
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.09))
                if let fill {
                    Capsule().fill(fill).opacity(0.85)
                    Circle().fill(.white).shadow(radius: 1.5)
                        .frame(width: DS.sliderHeight - 8, height: DS.sliderHeight - 8)
                        .offset(x: 4 + (w - DS.sliderHeight) * v)
                } else {
                    Capsule().fill(tint.opacity(0.95))
                        .frame(width: DS.sliderHeight + (w - DS.sliderHeight) * v)
                        .shadow(color: .black.opacity(0.12), radius: 1, y: 0.5)
                }
                HStack(spacing: 8) {
                    Image(systemName: symbol).font(.system(size: 13, weight: .semibold))
                        .frame(width: 18)
                    Text(title).font(.callout.weight(.medium))
                    Spacer()
                    Text(label).font(.callout).monospacedDigit()
                }
                .foregroundStyle(fill == nil ? Color.black.opacity(0.78) : Color.primary)
                .padding(.leading, 9).padding(.trailing, 12)
                .allowsHitTesting(false)
            }
            .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))
            .contentShape(Capsule())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { g in
                    dragging = true
                    value = min(max((g.location.x - DS.sliderHeight / 2) / (w - DS.sliderHeight), 0), 1)
                }
                .onEnded { _ in dragging = false })
        }
        .frame(height: DS.sliderHeight)
        .scaleEffect(dragging ? 1.01 : 1)
        .animation(.easeOut(duration: 0.12), value: dragging)
        .accessibilityElement()
        .accessibilityLabel(title)
        .accessibilityValue(label)
        .accessibilityAdjustableAction { dir in
            switch dir {
            case .increment: value = min(value + step, 1)
            case .decrement: value = max(value - step, 0)
            @unknown default: break
            }
        }
    }
}

/// A monitor setting (brightness, contrast, volume) as a wide slider, or a waiting row.
struct VCPWideSlider: View {
    @EnvironmentObject var store: MonitorStore
    let code: UInt8
    let symbol: String

    var body: some View {
        if let r = store.readings[code] {
            let maxV = Double(max(r.max, 1))
            WideSlider(title: VCPCatalog.info(code).name, symbol: symbol,
                       value: Binding(get: { Double(r.current) / maxV },
                                      set: {
                                          store.set(code, Int(($0 * maxV).rounded()))
                                          if code == 0x10 { store.automation?.brightnessChangedByHand() }
                                      }),
                       label: r.max == 100 ? "\(r.current)%" : "\(r.current)",
                       step: 5 / maxV)
        } else if store.caps == nil || store.isSupported(code) {
            HStack(spacing: 8) {
                Image(systemName: symbol).frame(width: 18)
                Text(VCPCatalog.info(code).name)
                Spacer()
                if store.failures[code] != nil {
                    Button("Retry") { store.refresh([code]) }.controlSize(.small)
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            .font(.callout)
            .padding(.horizontal, 10)
            .frame(height: DS.sliderHeight)
            .background(Color.primary.opacity(0.06), in: Capsule())
        }
    }
}

// MARK: - Main window pieces

/// The top of each page: a coloured icon, the name, and one line on what the page is for.
struct PageHeader: View {
    let page: Page

    var body: some View {
        HStack(spacing: 12) {
            SquareIcon(symbol: page.icon, tint: page.tint, size: 38)
            VStack(alignment: .leading, spacing: 2) {
                Text(page.rawValue).font(.title2.bold())
                Text(page.subtitle).font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
        }
    }
}

/// A number worth seeing at a glance: small title, big value, a line of detail.
struct StatCard: View {
    let title: String
    let symbol: String
    let value: String
    var detail: String?
    var tint: Color = .accentColor

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: symbol).font(.caption.weight(.medium)).foregroundStyle(tint)
            Text(value).font(.title3.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
            if let detail {
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 74, alignment: .topLeading)
        .padding(12)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: DS.cardRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: DS.cardRadius, style: .continuous)
            .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 0.5))
    }
}
