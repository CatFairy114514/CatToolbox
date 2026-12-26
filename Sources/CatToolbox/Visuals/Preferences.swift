import SwiftUI
import ToolboxKit

private struct SettingsStyleKey: EnvironmentKey {
    static let defaultValue = false
}

private struct ReadOnlySettingsKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// Previews can still expand descriptive rows without granting access to actions.
    var readOnlySettings: Bool {
        get { self[ReadOnlySettingsKey.self] }
        set { self[ReadOnlySettingsKey.self] = newValue }
    }

    var inSettings: Bool {
        get { self[SettingsStyleKey.self] }
        set { self[SettingsStyleKey.self] = newValue }
    }
}

private struct PaneWidthKey: EnvironmentKey {
    static let defaultValue: CGFloat = 638
}

extension EnvironmentValues {
    var paneWidth: CGFloat {
        get { self[PaneWidthKey.self] }
        set { self[PaneWidthKey.self] = newValue }
    }
}

struct SettingsBody<Content: View>: View {
    @ViewBuilder var content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: ToolMetrics.sectionSpacing, content: content)
            .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}

struct SettingsNote: View {
    let text: String
    var warning = false
    @Environment(\.colorScheme) private var scheme
    init(_ text: String, warning: Bool = false) {
        self.text = text
        self.warning = warning
    }
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            if warning { Image(systemName: "exclamationmark.triangle.fill").accessibilityLabel("注意") }
            Text(text).fixedSize(horizontal: false, vertical: true)
        }.font(.system(size: 12))
            .foregroundStyle(warning ? Palette(scheme).warning : Color(nsColor: .secondaryLabelColor))
            .padding(.horizontal, 4)
    }
}

/// Disclosures are per-window view state. Rendering, searching and expanding never mutate a preference.
struct MoreSettings<Content: View>: View {
    let id: String
    let title: String
    var value = ""
    var attention = false
    @ViewBuilder let content: () -> Content
    @LocalState private var expanded = false
    @Environment(\.settingsFocus) private var focus
    @Environment(\.catMotion) private var animate
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        VStack(spacing: 0) {
            Button {
                withAnimation(animate ? Motion.disclosure : nil) { expanded.toggle() }
            } label: {
                HStack(spacing: 8) {
                    Text(title).font(.system(size: 14))
                    Spacer(minLength: 4)
                    if !value.isEmpty {
                        Text(value).font(.system(size: 12.5))
                            .foregroundStyle(
                                attention ? Palette(scheme).warning : Color(nsColor: .secondaryLabelColor)
                            )
                            .lineLimit(2).multilineTextAlignment(.trailing)
                    }
                    Image(systemName: "chevron.right").font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.secondary).rotationEffect(.degrees(expanded ? 90 : 0))
                }.padding(.horizontal, ToolMetrics.rowInset).frame(minHeight: 51).contentShape(.rect)
            }.buttonStyle(Touchable(radius: 8, scale: 1))
                .accessibilityLabel(title + (value.isEmpty ? "" : "，" + value))
                .accessibilityValue(expanded ? "已展开" : "已收起")
                .testLocation("disclose." + id)
            SettingsReveal(expanded: expanded) {
                VStack(spacing: 0) {
                    SettingDivider()
                    content()
                }
            }
        }
        .id(id)
        .onChange(of: focus, initial: true) { _, request in
            if request?.section == id { expanded = true }
        }
        .onChange(of: attention, initial: true) { _, flag in if flag { expanded = true } }
    }
}

struct StatusValue: View {
    let value: String
    var warning = false
    @Environment(\.colorScheme) private var scheme
    init(_ value: String, warning: Bool = false) {
        self.value = value
        self.warning = warning
    }
    var body: some View {
        Text(value).font(.body).monospacedDigit()
            .foregroundStyle(warning ? Palette(scheme).warning : Color(nsColor: .secondaryLabelColor))
            .multilineTextAlignment(.trailing).fixedSize(horizontal: false, vertical: true)
    }
}
