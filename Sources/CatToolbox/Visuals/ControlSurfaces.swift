import SwiftUI

#if DEBUG
    private enum SolidPreviewKey: EnvironmentKey { static let defaultValue = false }
    extension EnvironmentValues {
        var catSolidPreview: Bool {
            get { self[SolidPreviewKey.self] }
            set { self[SolidPreviewKey.self] = newValue }
        }
    }
#endif

/// Each card gets its own effect container. No shared compositor or window
/// shadow traces the gaps, including while one row is expanding.
private enum MenuSurfaceKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var isQuickPanel: Bool {
        get { self[MenuSurfaceKey.self] }
        set { self[MenuSurfaceKey.self] = newValue }
    }
}

private struct ControlSurface: ViewModifier {
    let radius: CGFloat
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduce
    @Environment(\.catStaticPreview) private var still
    #if DEBUG
        @Environment(\.catSolidPreview) private var forceSolid
    #endif
    func body(content: Content) -> some View {
        #if DEBUG
            let opaque = reduce || forceSolid
        #else
            let opaque = reduce
        #endif
        let p = Palette(scheme)
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background {
                if opaque {
                    shape.fill(p.chrome)
                } else if still {
                    shape.fill(p.chrome.opacity(p.dark ? 0.71 : 0.76))
                } else {
                    GlassEffectContainer(spacing: 0) {
                        shape.fill(p.window.opacity(p.dark ? 0.31 : 0.30))
                            .glassEffect(.regular, in: shape)
                    }
                    .overlay {
                        if p.dark { shape.fill(Color(rgb: 0x0b1120).opacity(0.28)) }
                    }
                    .allowsHitTesting(false)
                }
            }
            .overlay {
                if contrast == .increased || opaque {
                    shape.strokeBorder(p.ink.opacity(contrast == .increased ? 0.46 : 0.16), lineWidth: 1)
                        .allowsHitTesting(false)
                } else {
                    shape.strokeBorder(
                        LinearGradient(
                            colors: [
                                .white.opacity(p.dark ? 0.48 : 0.89), .white.opacity(0.10),
                                .white.opacity(p.dark ? 0.27 : 0.61),
                            ],
                            startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 0.85
                    )
                    .allowsHitTesting(false)
                }
            }
    }
}

extension View {
    func controlSurface(_ radius: CGFloat = 24) -> some View {
        modifier(ControlSurface(radius: radius))
    }
}

/// The leading icon controls a single setting. The adjacent label is a separate button.
struct ControlIcon: View {
    let symbol: String
    var active = false
    var tint = Color(rgb: 0x147af3)
    var size: CGFloat = 38
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityDifferentiateWithoutColor) private var distinguish
    @Environment(\.catMotion) private var animate
    var body: some View {
        let p = Palette(scheme)
        Image(systemName: symbol)
            .font(.system(size: size * 0.47, weight: .medium))
            .symbolRenderingMode(.monochrome)
            .foregroundStyle(active ? .white : p.text)
            .contentTransition(animate ? .symbolEffect(.replace) : .identity)
            .frame(width: size, height: size)
            .background {
                if active {
                    Circle().fill(tint.gradient)
                        .overlay(Circle().strokeBorder(.white.opacity(0.18), lineWidth: 0.65))
                } else {
                    Circle().fill(p.ink.opacity(p.dark ? 0.135 : 0.079))
                }
            }
            .overlay {
                if active && distinguish {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 13, weight: .bold)).symbolRenderingMode(.palette)
                        .foregroundStyle(tint, .white).offset(x: size * 0.34, y: size * 0.34)
                }
            }
            .contentShape(.circle)
            .animation(animate ? Motion.quick : nil, value: active)
            .accessibilityHidden(true)
    }
}

struct ControlToggle: View {
    let title: String
    let symbol: String
    @Binding var isOn: Bool
    var tint = Color(rgb: 0x147af3)
    var size: CGFloat = 38
    var body: some View {
        Button {
            isOn.toggle()
        } label: {
            ControlIcon(symbol: symbol, active: isOn, tint: tint, size: size)
        }
        .buttonStyle(Touchable(radius: size / 2))
        .help((isOn ? "关闭" : "开启") + title)
        .accessibilityRepresentation { Toggle(title, isOn: $isOn) }
    }
}

struct ControlLabel: View {
    let title: String
    var subtitle: String? = nil
    var subtitleColor: Color? = nil
    var compact = false
    var chevron = false
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let p = Palette(scheme)
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Text(title).font(.system(size: 13.5, weight: .semibold))
                    .singleLine().minimumScaleFactor(0.9)
                if chevron {
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold))
                        .foregroundStyle(p.secondary).accessibilityHidden(true)
                }
            }
            if let subtitle {
                Text(subtitle).font(.system(size: compact ? 11 : 11.5, weight: .medium))
                    .singleLine().minimumScaleFactor(0.85)
                    .foregroundStyle(subtitleColor ?? p.secondary)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
        .contentShape(.rect)
    }
}

struct ControlAction: View {
    let title: String
    var symbol: String? = nil
    var emphasized = false
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let p = Palette(scheme)
        Button(action: action) {
            HStack(spacing: 5) {
                if let symbol {
                    Image(systemName: symbol).font(.system(size: 11.5, weight: .semibold)).accessibilityHidden(
                        true)
                }
                Text(title).font(.system(size: 12, weight: .medium)).singleLine()
            }
            .padding(.horizontal, 11).frame(height: 28)
            .foregroundStyle(emphasized ? p.accent : p.text)
            .background(emphasized ? p.softBlue : p.ink.opacity(p.dark ? 0.105 : 0.07), in: .capsule)
            .contentShape(.capsule)
        }
        .buttonStyle(Touchable(radius: 14))
        .accessibilityLabel(title)
        .fixedSize()
    }
}
