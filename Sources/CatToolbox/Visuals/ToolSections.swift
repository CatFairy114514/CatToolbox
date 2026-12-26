import SwiftUI

struct ToolSection: Identifiable {
    let id: String
    let title: String
    let targets: [String]
    var attention: Bool
    init(_ id: String, _ title: String, targets: [String] = [], attention: Bool = false) {
        self.id = id
        self.title = title
        self.targets = targets
        self.attention = attention
    }
}

/// One indicator moves under the selected label. Search can also select a tab and
/// expose a nested disclosure without running any of the actions on that page.
struct ToolSections<Content: View>: View {
    let sections: [ToolSection]
    @ViewBuilder let content: (String) -> Content
    @Environment(\.catMotion) private var motion
    @Environment(\.settingsFocus) private var focus
    @Environment(\.atmosphere) private var atmosphere
    var initial: String?
    var choose: ((String) -> Void)?
    @LocalState private var picked: String?
    @LocalState private var reverse = false

    init(
        _ sections: [ToolSection], initial: String? = nil, choose: ((String) -> Void)? = nil,
        @ViewBuilder content: @escaping (String) -> Content
    ) {
        self.sections = sections
        self.initial = initial
        self.choose = choose
        self.content = content
    }

    private var current: String {
        picked.flatMap { id in sections.contains { $0.id == id } ? id : nil } ?? initial ?? sections.first?.id
            ?? ""
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 26) {
                ForEach(sections) { tab in
                    let chosen = current == tab.id
                    Button {
                        let old = sections.firstIndex { $0.id == current } ?? 0
                        let next = sections.firstIndex { $0.id == tab.id } ?? 0
                        guard old != next else { return }
                        reverse = old > next
                        picked = tab.id
                        choose?(tab.id)
                        atmosphere?.response = next == 0 ? 0 : (next.isMultiple(of: 2) ? -0.5 : 0.65)
                    } label: {
                        HStack(spacing: 6) {
                            Text(tab.title)
                                .font(.system(size: 14, weight: chosen ? .semibold : .regular))
                                .foregroundStyle(chosen ? .primary : .secondary)
                            if tab.attention {
                                Circle().fill(.orange).frame(width: 6, height: 6)
                                    .accessibilityLabel("需要注意")
                            }
                        }
                        .fixedSize().frame(height: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(chosen ? .isSelected : [])
                    .trackTarget(tab.id)
                    .testLocation("tab." + tab.id)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, ToolMetrics.rowInset)
            .trackSelection(current, style: .underline)
            .background(alignment: .bottom) { SettingDivider() }

            ZStack(alignment: .topLeading) {
                content(current)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    // Blend one layer per tab, rather than re-blending each
                    // row and control while two sections overlap.
                    .compositingGroup()
                    .id(current)
                    .transition(
                        motion
                            ? .asymmetric(
                                insertion: .opacity.combined(with: .offset(x: reverse ? -22 : 22)).animation(
                                    Motion.incoming),
                                removal: .opacity.animation(Motion.outgoing)) : .identity)
            }
            .animation(motion ? Motion.focus : nil, value: current)
        }
        .onChange(of: focus, initial: true) { _, target in
            guard let target else { return }
            picked = sections.first { $0.id == target.section || $0.targets.contains(target.section) }?.id
            choose?(current)
        }
    }
}
