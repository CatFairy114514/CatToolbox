import SwiftUI
import ToolboxKit

/// Modules can insert their own primary artwork or action row into this shared, self-sizing card.
struct ToolQuickCard<Trailing: View, Content: View>: View {
    let title: String
    let openDetails: () -> Void
    @ViewBuilder let trailing: () -> Trailing
    @ViewBuilder let content: () -> Content
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let p = Palette(scheme)
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Button(action: openDetails) {
                    HStack(spacing: 6) {
                        Text(title).font(.system(size: 14.5, weight: .semibold)).lineLimit(1)
                        Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(p.secondary)
                    }.frame(height: 28).contentShape(.rect)
                }.buttonStyle(.plain).help("查看\(title)详情")
                Spacer(minLength: 2)
                trailing().layoutPriority(1)
            }
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 13).padding(.bottom, 11).padding(.horizontal, 15)
    }
}

/// Shared page heading and vertical rhythm without a nested scroll view.
struct ToolPage<Trailing: View, Content: View>: View {
    let title: String
    var subtitle: String? = nil
    @ViewBuilder let trailing: () -> Trailing
    @ViewBuilder let content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: ToolMetrics.sectionSpacing) {
            SectionTitle(title: title, subtitle: subtitle, trailing: trailing)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}

/// A compact action with a single visual treatment in the window and popover.
/// Use for direct commands. Choices belong in ActionMenu.
struct ToolActionButton: View {
    let title: String
    var symbol: String? = nil
    var highlighted = false
    var compact = false
    let action: () -> Void
    @Environment(\.inSettings) private var inSettings
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let p = Palette(scheme)
        if inSettings {
            Button(action: action) {
                HStack(spacing: 5) {
                    if let symbol {
                        Image(systemName: symbol).font(.system(size: compact ? 10.5 : 11.5, weight: .medium))
                    }
                    Text(title).font(.system(size: compact ? 12 : 13, weight: .medium)).singleLine()
                }
                .foregroundStyle(highlighted ? p.accent : p.text)
                .padding(.horizontal, compact ? 11 : 15).frame(height: compact ? 27 : 31)
                .fixedSize().contentShape(.capsule)
            }
            .buttonStyle(Touchable(radius: 16, resting: highlighted ? p.softBlue : p.chip))
            .accessibilityLabel(title)
        } else {
            Button(action: action) {
                HStack(spacing: 6) {
                    if let symbol {
                        Image(systemName: symbol)
                            .font(.system(size: compact ? 10.5 : 11.5, weight: .semibold))
                            .accessibilityHidden(true)
                    }
                    Text(title).font(.system(size: compact ? 12 : 12.75, weight: .medium)).singleLine()
                }
                .foregroundStyle(highlighted ? p.accent : p.text)
                .padding(.horizontal, compact ? 11 : 14)
                .frame(height: compact ? 28 : 32)
                .contentShape(.capsule)
                .liquid(Capsule(style: .circular), tinted: highlighted)
            }
            .buttonStyle(Touchable(radius: compact ? 14 : 16))
            .accessibilityLabel(title)
        }
    }
}

/// Health is always expressed by text and a glyph so no color alone carries meaning.
struct ToolStatusLabel: View {
    let summary: ToolSummary
    @Environment(\.colorScheme) private var scheme
    private var symbol: String {
        switch summary.health {
        case .active: "checkmark.circle.fill"
        case .standby: "clock"
        case .inactive: "minus.circle"
        case .paused: "pause.circle.fill"
        case .needsAttention: "exclamationmark.triangle.fill"
        }
    }
    var body: some View {
        Label(summary.label, systemImage: symbol)
            .symbolRenderingMode(.hierarchical)
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(Palette(scheme).tone(summary.health))
            .fixedSize(horizontal: false, vertical: true)
    }
}
/// Both entry points bind to the module's actual enabled state. Pinning remains independent.
extension ToolboxModule {
    var toolEnabledBinding: Binding<Bool> {
        Binding(get: { self.isEnabled }, set: { self.setEnabled($0) })
    }
}

/// Use one compositing group for neighbouring glass controls. A zero joining
/// distance lets each keep a distinct shape, including while content changes.
struct ToolActionGroup<Content: View>: View {
    var spacing: CGFloat = 10
    @ViewBuilder let content: () -> Content
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.catStaticPreview) private var still
    var body: some View {
        if solid || still { buttons } else { GlassEffectContainer(spacing: 0) { buttons } }
    }
    private var buttons: some View { HStack(spacing: spacing, content: content) }
}

struct SettingDivider: View {
    var body: some View {
        Hairline().padding(.horizontal, ToolMetrics.rowInset)
    }
}

/// A non-interactive symbol. Keep it independent of window compositing, including when
/// transparency is disabled. Pair with a label that explains the state.
struct ToolStatusIcon: View {
    let symbol: String
    let tint: Color
    var size: CGFloat = 44
    @Environment(\.colorScheme) private var scheme
    @Environment(\.catMotion) private var motion
    @Environment(\.accessibilityReduceTransparency) private var solid
    var body: some View {
        let p = Palette(scheme)
        Image(systemName: symbol)
            .font(.system(size: size * 0.38, weight: .semibold))
            .foregroundStyle(tint)
            .contentTransition(motion ? .symbolEffect(.replace) : .identity)
            .frame(width: size, height: size)
            .background {
                Circle()
                    .fill(p.chrome.opacity(solid ? 1 : 0.9))
                    .overlay {
                        Circle().fill(
                            LinearGradient(
                                colors: [
                                    tint.opacity(p.dark ? 0.24 : 0.13),
                                    tint.opacity(p.dark ? 0.07 : 0.028),
                                ], startPoint: .topLeading, endPoint: .bottomTrailing))
                    }
                    .overlay {
                        Circle().strokeBorder(
                            LinearGradient(
                                colors: [
                                    tint.opacity(p.dark ? 0.56 : 0.36), tint.opacity(0.12),
                                ], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
                    }
                    .shadow(color: tint.opacity(0.14), radius: 7, y: 1)
            }
            .accessibilityHidden(true)
    }
}
