import SwiftUI

// Only the parent owns the moving shape. Two consecutive clicks retarget the
// same layer even when the buttons live in different scroll/section hierarchies.
private struct SelectionBounds: PreferenceKey {
    static let defaultValue: [String: Anchor<CGRect>] = [:]
    static func reduce(value: inout [String: Anchor<CGRect>], nextValue: () -> [String: Anchor<CGRect>]) {
        value.merge(nextValue(), uniquingKeysWith: { _, latest in latest })
    }
}

extension View {
    func trackTarget(_ key: String) -> some View {
        transformAnchorPreference(key: SelectionBounds.self, value: .bounds) { bounds, anchor in
            bounds[key] = anchor
        }
    }

    func trackSelection(_ key: String, style: SelectionTrack.Style) -> some View {
        backgroundPreferenceValue(SelectionBounds.self) { bounds in
            GeometryReader { geometry in
                if let anchor = bounds[key] {
                    let rect = geometry[anchor]
                    let viewport = bounds["viewport"].map { geometry[$0] }
                    let row = style == .sidebar && key.starts(with: "tool.")
                    let visible = row ? viewport.map { rect.intersection($0) } ?? rect : rect
                    if !visible.isNull && !visible.isEmpty {
                        SelectionTrack(rect: visible, key: key, style: style)
                    }
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

struct SelectionTrack: View {
    enum Style { case sidebar, underline, chip }
    let rect: CGRect
    let key: String
    let style: Style
    @Environment(\.colorScheme) private var scheme
    @Environment(\.catMotion) private var motion

    var body: some View {
        let color = Palette(scheme)
        let height: CGFloat = style == .underline ? 2.5 : rect.height
        let fill: Color =
            switch style {
            case .sidebar: Color(nsColor: .controlAccentColor).opacity(color.dark ? 0.27 : 0.135)
            case .underline: color.ink
            case .chip: color.chrome
            }
        RoundedRectangle(
            cornerRadius: style == .underline ? 1.25 : style == .sidebar ? 12 : 7,
            style: .continuous
        )
        .fill(fill)
        .frame(width: rect.width, height: height)
        .offset(x: rect.minX, y: rect.maxY - height)
        .animation(motion ? Motion.selection : nil, value: key)
    }
}
