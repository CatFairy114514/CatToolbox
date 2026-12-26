import SwiftUI

/// State and primary action stay anchored while the detail tabs below change.
struct ToolHeader<Summary: View, Actions: View>: View {
    @ViewBuilder var summary: () -> Summary
    @ViewBuilder var actions: () -> Actions
    @Environment(\.paneWidth) private var width
    @Environment(\.readOnlySettings) private var readOnly
    @Environment(\.catMotion) private var motion
    @Environment(\.atmosphere) private var atmosphere

    var body: some View {
        let compact = width < 540
        VStack(alignment: .leading, spacing: compact ? 15 : 20) {
            summary()
                .frame(maxWidth: max(268, width * 0.59), alignment: .leading)
            HStack(spacing: 10, content: actions)
                .disabled(readOnly)
                .environment(\.inSettings, false)
        }
        .frame(maxWidth: .infinity, minHeight: compact ? 156 : 184, alignment: .leading)
        .padding(.horizontal, ToolMetrics.rowInset)
        .contentShape(Rectangle())
        .onContinuousHover { phase in
            guard motion, let atmosphere else { return }
            if case .active(let point) = phase {
                atmosphere.pointer = min(1, max(-1, 2 * point.x / max(1, width) - 1))
            } else {
                atmosphere.pointer = 0
            }
        }
    }
}

struct PrimarySetting<Trailing: View>: View {
    let active: Bool
    let title: String
    let detail: String
    var warning = false
    var switchLabel: String? = nil
    @ViewBuilder let trailing: () -> Trailing
    @Environment(\.colorScheme) private var scheme
    @Environment(\.paneWidth) private var width
    @Environment(\.catMotion) private var motion
    @Environment(\.atmosphere) private var atmosphere

    var body: some View {
        ToolHeader {
            VStack(alignment: .leading, spacing: 9) {
                Text(title)
                    .font(.system(size: width < 540 ? 25 : 31, weight: .semibold))
                    .tracking(-0.65).accessibilityAddTraits(.isHeader)
                    .fixedSize(horizontal: false, vertical: true)
                    .contentTransition(.opacity)
                if !detail.isEmpty {
                    Text(detail).font(.system(size: 13.5)).lineSpacing(3)
                        .foregroundStyle(warning ? Palette(scheme).warning : Palette(scheme).secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .contentTransition(.opacity)
                }
            }
            .animation(motion ? Motion.quick : nil, value: title)
            .animation(motion ? Motion.quick : nil, value: detail)
        } actions: {
            trailing()
            if let switchLabel {
                Text(switchLabel).font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.secondary).contentTransition(.opacity)
                    .animation(motion ? Motion.quick : nil, value: active)
            }
        }
        .onChange(of: active) { _, on in atmosphere?.response = on ? 1 : 0 }
    }
}

struct PrimaryAction: View {
    let title: String
    let symbol: String
    var stopping = false
    let action: () -> Void
    @Environment(\.isEnabled) private var enabled
    @Environment(\.colorScheme) private var scheme
    @Environment(\.catMotion) private var motion
    @Environment(\.catStaticPreview) private var still
    @LocalState private var hovering = false

    var body: some View {
        let lift = hovering && enabled
        let color = stopping ? Color(rgb: 0x516494) : Color(rgb: scheme == .dark ? 0xf0f3ff : 0x171b25)
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: symbol).font(.system(size: 11, weight: .semibold))
                    .contentTransition(motion ? .symbolEffect(.replace) : .identity)
                    .accessibilityHidden(true)
                Text(title).font(.system(size: 13, weight: .semibold)).contentTransition(.opacity)
            }
            .foregroundStyle(scheme == .dark && !stopping ? Color.black : .white).lineLimit(1).fixedSize()
            .padding(.horizontal, 18).frame(minWidth: 111, minHeight: 36)
            .background(color, in: Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(0.18), lineWidth: 0.65))
            .shadow(color: Color.black.opacity(lift ? 0.22 : 0.11), radius: lift ? 6 : 3, y: lift ? 3 : 1)
            .brightness(lift ? 0.045 : 0)
        }
        .buttonStyle(Touchable(radius: 18, scale: 0.94))
        .scaleEffect(motion && lift ? 1.025 : 1)
        .onHover { if !still { hovering = $0 } }
        .animation(motion ? Motion.spring : nil, value: hovering)
        .animation(motion ? Motion.focus : nil, value: stopping)
    }
}
