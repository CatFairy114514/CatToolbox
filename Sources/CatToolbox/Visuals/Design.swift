import AppKit
import SwiftUI
import ToolboxKit

extension Color {
    init(rgb: Int, opacity: Double = 1) {
        self.init(
            .sRGB, red: Double((rgb >> 16) & 255) / 255,
            green: Double((rgb >> 8) & 255) / 255,
            blue: Double(rgb & 255) / 255, opacity: opacity)
    }
}

struct Palette {
    let dark: Bool
    init(_ scheme: ColorScheme) { dark = scheme == .dark }
    var ink: Color { Color(rgb: dark ? 0xf5f6fb : 0x191d27) }
    var text: Color { Color(rgb: dark ? 0xd5d9e5 : 0x373e50) }
    var secondary: Color { Color(rgb: dark ? 0xaeb6c8 : 0x596377) }
    var subtle: Color { Color(rgb: dark ? 0x949eb2 : 0x657084) }
    var accent: Color { Color(rgb: dark ? 0x96bbff : 0x205ec9) }
    var blue: Color { Color(rgb: dark ? 0x648ffc : 0x2869eb) }
    var softBlue: Color { accent.opacity(dark ? 0.14 : 0.095) }
    var border: Color { (dark ? Color.white : Color.black).opacity(dark ? 0.105 : 0.085) }
    var line: Color { (dark ? Color.white : Color.black).opacity(dark ? 0.080 : 0.080) }
    var chip: Color { (dark ? Color.white : Color.black).opacity(dark ? 0.076 : 0.050) }
    var window: Color { Color(rgb: dark ? 0x16181f : 0xf2f4fa) }
    var chrome: Color { Color(rgb: dark ? 0x242833 : 0xffffff) }
    var card: Color { dark ? Color.white.opacity(0.057) : Color.white.opacity(0.79) }
    var inactive: Color { Color(rgb: dark ? 0x969dae : 0x697386) }
    var warning: Color { Color(rgb: dark ? 0xf3bf80 : 0x925411) }
    var danger: Color { Color(rgb: dark ? 0xff999c : 0xba3445) }
    func tone(_ health: ToolHealth) -> Color {
        switch health {
        case .active: accent
        case .standby: secondary
        case .inactive: inactive
        case .paused: text
        case .needsAttention: warning
        }
    }
}
private enum MotionKey: EnvironmentKey { static let defaultValue = true }
private enum VisibleKey: EnvironmentKey { static let defaultValue = true }
private enum StaticKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var catMotion: Bool {
        get { self[MotionKey.self] }
        set { self[MotionKey.self] = newValue }
    }
    var contentVisible: Bool {
        get { self[VisibleKey.self] }
        set { self[VisibleKey.self] = newValue }
    }
    var catStaticPreview: Bool {
        get { self[StaticKey.self] }
        set { self[StaticKey.self] = newValue }
    }
}

struct CatSurface<Content: View>: View {
    let host: Host
    var visible: Bool
    @ViewBuilder let content: () -> Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.catStaticPreview) private var preview
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let p = Palette(scheme)
        let animate = host.motionEnabled(visible: visible, reduce: reduceMotion, still: preview)
        content()
            .font(.system(size: 13))
            .foregroundStyle(p.ink)
            .tint(p.blue)
            #if DEBUG
                .overlay { ExportMarker() }
            #endif
            .environment(\.catMotion, animate)
            .environment(\.contentVisible, visible)
            .environment(\.locale, Locale(identifier: "zh-Hans-CN"))
            .transaction { transaction in
                if !animate {
                    transaction.disablesAnimations = true
                    transaction.animation = nil
                }
            }
            .preferredColorScheme(host.preferences.theme.scheme)
    }
}

struct CatLogo: View {
    var size: CGFloat
    var body: some View {
        Image(nsImage: CatMark.statusImage())
            .renderingMode(.template).resizable()
            .aspectRatio(contentMode: .fit)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

struct Frost: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    var blending: NSVisualEffectView.BlendingMode = .behindWindow
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.state = .active
        view.material = material
        view.blendingMode = blending
        return view
    }
    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        view.material = material
        view.blendingMode = blending
    }
}

enum ToolMetrics {
    static let quickWidth: CGFloat = 355
    static let quickInset: CGFloat = 12
    static func quickGap(available: CGFloat) -> CGFloat {
        // Space belongs to the desktop, not a shared glass layer.
        available < 480 ? 8 : 10
    }
    static let quickFooter: CGFloat = 44
    static func quickHeader(available: CGFloat) -> CGFloat { available < 480 ? 63 : 130 }
    static func quickViewport(available: CGFloat) -> CGFloat {
        let gap = quickGap(available: available)
        return max(60, available - quickHeader(available: available) - quickFooter - gap * 4)
    }
    static func quickSize(naturalHeight: CGFloat, available: CGFloat) -> CGSize {
        CGSize(width: quickWidth, height: min(available, max(190, ceil(naturalHeight))))
    }
    static let cardRadius: CGFloat = 12
    static let rowInset: CGFloat = 17
    static let rowGap: CGFloat = 9
    static let rowSymbolWidth: CGFloat = 20
    static let sectionSpacing: CGFloat = 24
    static let detailWidth: CGFloat = 680
    static let sidebarWidth: CGFloat = 212
    static let mainSize = CGSize(width: 918, height: 694)
    static let minimumSize = CGSize(width: 760, height: 510)
    static func detailInset(for width: CGFloat) -> CGFloat { min(34, max(24, (width - 438) / 6.6)) }
    static func popoverHeight(screen: CGFloat) -> CGFloat { max(210, min(724, screen - 48)) }
}

/// Shared background for grouped settings, tool cards and activity sections.
struct TileStyle: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.inSettings) private var flat
    var radius: CGFloat
    @ViewBuilder func body(content: Content) -> some View {
        let p = Palette(scheme)
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let base = p.dark ? Color(rgb: 0x29292b) : Color.white
        if flat {
            content
        } else {
            content
                .background(base.opacity(solid ? 1 : 0.91), in: shape)
                .overlay {
                    shape.strokeBorder(
                        Color.primary.opacity(contrast == .increased ? 0.29 : p.dark ? 0.086 : 0.082),
                        lineWidth: 0.7
                    ).allowsHitTesting(false)
                }
        }
    }
}

/// Keep real glass for foreground controls, never on the scrolling text surface.
private struct LiquidControl<S: Shape>: ViewModifier {
    let shape: S
    let tinted: Bool
    let interactive: Bool
    @Environment(\.isQuickPanel) private var inMenu
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.catMotion) private var motion
    @Environment(\.catStaticPreview) private var still
    func body(content: Content) -> some View {
        let p = Palette(scheme)
        if opaque || still || inMenu {
            content
                .background(shape.fill(p.chrome).overlay(shape.fill(tinted ? p.softBlue : p.chip.opacity(0.35))))
                .overlay(
                    shape.stroke(tinted ? p.blue.opacity(0.28) : p.border, lineWidth: 0.8).allowsHitTesting(false)
                )
        } else {
            content.glassEffect(
                .regular.tint(tinted ? p.blue.opacity(p.dark ? 0.18 : 0.12) : nil)
                    .interactive(interactive && motion), in: shape)
        }
    }
}
extension View {
    func tile(_ radius: CGFloat = ToolMetrics.cardRadius) -> some View { modifier(TileStyle(radius: radius)) }
    func singleLine() -> some View { lineLimit(1).truncationMode(.tail) }
    func liquid<S: Shape>(_ shape: S, tinted: Bool = false, interactive: Bool = true) -> some View {
        modifier(LiquidControl(shape: shape, tinted: tinted, interactive: interactive))
    }
}

struct Hairline: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.displayScale) private var scale
    var body: some View {
        Rectangle().fill(Palette(scheme).line).frame(height: max(1 / scale, 0.5))
    }
}

struct Touchable: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    @Environment(\.catMotion) private var animate
    var radius: CGFloat = 9
    var resting: Color = .clear
    var scale: CGFloat = 0.975
    func makeBody(configuration: Configuration) -> some View {
        Plate(
            label: configuration.label, radius: radius, scale: scale, resting: resting, enabled: enabled,
            animate: animate, pressed: configuration.isPressed)
    }
    private struct Plate<Label: View>: View {
        let label: Label
        let radius: CGFloat
        let scale: CGFloat
        let resting: Color
        let enabled: Bool
        let animate: Bool
        let pressed: Bool
        @LocalState private var hover = false
        @Environment(\.colorScheme) var scheme
        @Environment(\.catStaticPreview) private var still
        var body: some View {
            let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
            label
                .background(
                    shape.fill(resting).overlay(
                        shape.fill(Palette(scheme).ink.opacity(enabled ? (pressed ? 0.11 : hover ? 0.06 : 0) : 0))
                    )
                )
                .contentShape(shape)
                .scaleEffect(pressed && animate ? scale : 1)
                .opacity(enabled ? 1 : 0.46)
                .onHover { if !still { hover = $0 } }
                .animation(animate ? Motion.quick : nil, value: hover)
                .animation(animate ? Motion.spring : nil, value: pressed)
        }
    }
}
struct SymbolButton: View {
    let symbol: String
    let title: String
    var size: CGFloat = 30
    var fontSize: CGFloat = 14
    var selected = false
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let p = Palette(scheme)
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: fontSize, weight: .medium))
                .foregroundStyle(selected ? p.accent : p.secondary)
                .frame(width: size, height: size)
        }
        .buttonStyle(Touchable(radius: size / 2, resting: selected ? p.softBlue : .clear))
        .accessibilityLabel(title)
        .help(title)
    }
}

struct ToolSectionTitle: View {
    let title: String
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        Text(title)
            .font(.system(size: 13.5, weight: .semibold))
            .foregroundStyle(Palette(scheme).ink)
            .accessibilityAddTraits(.isHeader)
    }
}

struct SettingsGroup<Content: View>: View {
    let title: String
    var topGap: CGFloat = 9
    @ViewBuilder var content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: topGap) {
            if !title.isEmpty {
                ToolSectionTitle(title: title).padding(.leading, ToolMetrics.rowInset)
            }
            VStack(spacing: 0, content: content).tile()
        }
    }
}

struct SettingLine<Trailing: View>: View {
    @Environment(\.readOnlySettings) private var readOnly
    var symbol: String = ""
    let title: String
    var note: String? = nil
    var height: CGFloat = 45
    var symbolAccent: Bool = false
    @ViewBuilder let trailing: () -> Trailing
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let p = Palette(scheme)
        HStack(spacing: ToolMetrics.rowGap) {
            if !symbol.isEmpty {
                Image(systemName: symbol)
                    .font(.system(size: 15, weight: .medium))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(symbolAccent ? p.accent : p.secondary)
                    .frame(width: ToolMetrics.rowSymbolWidth)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 14)).foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                if let note, !note.isEmpty {
                    Text(note).font(.system(size: 12)).foregroundStyle(.secondary).lineSpacing(1.5)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 3)
            trailing().layoutPriority(1).disabled(readOnly)
        }
        .padding(.horizontal, ToolMetrics.rowInset)
        .padding(.vertical, note == nil ? 8 : 12)
        .frame(maxWidth: .infinity, minHeight: max(height, 51), alignment: .leading)
    }
}

struct ActionMenu<Content: View>: View {
    let title: String
    var symbol: String? = nil
    var highlighted = false
    var small = false
    var glass = false
    var maxLabelWidth: CGFloat = 192
    @Environment(\.inSettings) private var inSettings
    @ViewBuilder var content: () -> Content
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let p = Palette(scheme)
        // Attach glass to the whole native menu. Placing it in the label's background
        // can composite the effect over the label on a live macOS window.
        let selector = Menu(content: content) {
            HStack(spacing: 7) {
                if let symbol { Image(systemName: symbol).font(.system(size: small ? 11 : 12, weight: .medium)) }
                Text(title).font(.system(size: small ? 12 : 13, weight: .medium)).singleLine()
                    .frame(minWidth: 0, maxWidth: maxLabelWidth, alignment: .leading)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
                    .opacity(0.75)
            }
            .padding(.horizontal, small ? 10 : 13).frame(height: small ? 28 : 32)
            .foregroundStyle(highlighted ? p.accent : p.text)
            .background {
                if !glass {
                    Capsule(style: .circular).fill(highlighted ? p.softBlue : p.chip)
                        .overlay(Capsule(style: .circular).strokeBorder(p.border.opacity(0.5), lineWidth: 0.5))
                }
            }
            .contentShape(Capsule(style: .circular))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(title)
        }.menuStyle(.button).buttonStyle(.plain)
            .menuIndicator(.hidden).fixedSize().help(title)
        if inSettings {
            Menu(content: content) {
                HStack(spacing: 6) {
                    if let symbol { Image(systemName: symbol) }
                    Text(title).font(.body).singleLine()
                        .frame(
                            minWidth: 0, maxWidth: max(32, maxLabelWidth - (symbol == nil ? 28 : 49)),
                            alignment: .trailing)
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.secondary)
                }.foregroundStyle(.primary).padding(.horizontal, 6).frame(height: 25)
                    .contentShape(.rect)
            }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
                .fixedSize(horizontal: true, vertical: false)
                .help(title)
        } else if glass {
            selector.liquid(Capsule(style: .circular), tinted: highlighted)
        } else {
            selector
        }
    }
}

struct SectionTitle<Trailing: View>: View {
    let title: String
    var subtitle: String? = nil
    @ViewBuilder var trailing: () -> Trailing
    @Environment(\.colorScheme) var scheme
    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.system(size: 24, weight: .semibold)).tracking(-0.55)
                    .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                if let subtitle {
                    Text(subtitle).font(.system(size: 12.75)).foregroundStyle(Palette(scheme).secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 4)
            trailing()
        }
        .frame(minHeight: 35)
    }
}

struct SwitchView: View {
    let label: String
    let binding: Binding<Bool>
    var mini = false
    var showText = false
    @Environment(\.inSettings) private var inSettings
    @Environment(\.colorScheme) var scheme
    var body: some View {
        HStack(spacing: 9) {
            if showText {
                Text(label).font(.system(size: mini ? 12 : 13, weight: .medium)).foregroundStyle(
                    Palette(scheme).text)
            }
            if inSettings {
                Toggle(label, isOn: binding)
                    .labelsHidden().toggleStyle(.switch)
                    .controlSize(.regular)
                    .accessibilityLabel(label)
            } else {
                Toggle(label, isOn: binding)
                    .labelsHidden()
                    .toggleStyle(CatToggleStyle(mini: mini))
                    .controlSize(mini ? .small : .regular)
                    .tint(Palette(scheme).blue)
                    .accessibilityLabel(label)
            }
        }
        .fixedSize()
    }
}

// The standalone Command Line Tools ship SwiftUI.State as a property wrapper but not
// the Xcode-only State macro plugin. Refer to the wrapper unambiguously.
typealias LocalState<Value> = SwiftUI.State<Value>

/// Use an unambiguous track even while a menu-bar app isn't the key application.
/// The native accessibility representation preserves switch actions and keyboard navigation.
struct CatToggleStyle: ToggleStyle {
    let mini: Bool
    var showsLabel = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.catMotion) private var motion
    @Environment(\.accessibilityDifferentiateWithoutColor) private var symbols
    @Environment(\.isEnabled) private var enabled
    @LocalState private var hovering = false
    func makeBody(configuration: Configuration) -> some View {
        let p = Palette(scheme)
        let w: CGFloat = mini ? 39 : 46
        let h: CGFloat = mini ? 21 : 25
        let knob: CGFloat = mini ? 21 : 25
        let inset: CGFloat = mini ? 2.1 : 2.5
        let isOn = configuration.isOn
        let track: Color =
            isOn ? Color(rgb: p.dark ? 0x527ff0 : 0x3266df) : Color(rgb: p.dark ? 0x535663 : 0xc3c6cf)
        let indicator = ZStack {
            Capsule(style: .circular).fill(track)
                .overlay(
                    Capsule(style: .circular).fill(
                        LinearGradient(
                            colors: [.white.opacity(isOn ? 0.085 : 0.04), .clear, .black.opacity(0.065)],
                            startPoint: .top, endPoint: .bottom))
                )
                .overlay(
                    Capsule(style: .circular).strokeBorder(
                        LinearGradient(
                            colors: [.white.opacity(p.dark ? 0.26 : 0.14), .black.opacity(0.09)],
                            startPoint: .top, endPoint: .bottom), lineWidth: 0.7)
                )
                .brightness(hovering && enabled ? 0.035 : 0)
            if symbols {
                Image(systemName: isOn ? "line.vertical" : "circle")
                    .font(.system(size: 7, weight: .semibold)).foregroundColor(.white)
                    .offset(x: (isOn ? -1 : 1) * w * 0.30)
            }
            Capsule(style: .circular).fill(
                LinearGradient(colors: [.white, Color(rgb: 0xf5f6fb)], startPoint: .top, endPoint: .bottom)
            )
            .frame(width: knob, height: h - 2 * inset)
            .shadow(color: .black.opacity(0.20), radius: 1.5, y: 0.7)
            .offset(x: (isOn ? 1 : -1) * (w - knob - 2 * inset) * 0.5)
        }
        .frame(width: w, height: h)
        .animation(motion ? .spring(response: 0.30, dampingFraction: 0.84) : nil, value: isOn)
        .animation(motion ? Motion.quick : nil, value: hovering)
        .padding(.vertical, 4)
        return Button {
            configuration.isOn.toggle()
        } label: {
            HStack(spacing: 6) {
                if showsLabel { configuration.label }
                indicator
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(Touchable(radius: h / 2, scale: 0.96))
        .onHover { hovering = $0 }
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }.toggleStyle(.switch)
        }
    }
}

/// When only part of a list fits, soften just the edges with more content.
/// Fully visible cards keep their entire native outline.
struct OverflowEdges: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduce
    @LocalState private var edges = Edge.Set()
    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: Edge.Set.self) { geometry in
                var result = Edge.Set()
                if geometry.visibleRect.minY > 2 { result.insert(.top) }
                if geometry.visibleRect.maxY < geometry.contentSize.height - 2 { result.insert(.bottom) }
                return result
            } action: { _, new in
                edges = new
            }
            .mask {
                if edges.isEmpty || reduce {
                    Rectangle()
                } else {
                    VStack(spacing: 0) {
                        if edges.contains(.top) {
                            LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
                                .frame(height: 14)
                        }
                        Rectangle()
                        if edges.contains(.bottom) {
                            LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                                .frame(height: 14)
                        }
                    }
                }
            }
    }
}
