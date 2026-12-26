import SwiftUI
import ToolboxKit

private enum QuickExpandKey: EnvironmentKey {
    static let defaultValue: Binding<String?> = .constant(nil)
}
private enum SystemPairKey: EnvironmentKey { static let defaultValue = false }
private enum QuickPairKey: EnvironmentKey { static let defaultValue = false }
#if DEBUG
    private enum PanelTestIDKey: EnvironmentKey { static let defaultValue: UUID? = nil }
#endif
extension EnvironmentValues {
    #if DEBUG
        var panelTestID: UUID? {
            get { self[PanelTestIDKey.self] }
            set { self[PanelTestIDKey.self] = newValue }
        }
    #endif
    var quickExpansion: Binding<String?> {
        get { self[QuickExpandKey.self] }
        set { self[QuickExpandKey.self] = newValue }
    }
    var systemPair: Bool {
        get { self[SystemPairKey.self] }
        set { self[SystemPairKey.self] = newValue }
    }
    var quickPair: Bool {
        get { self[QuickPairKey.self] }
        set { self[QuickPairKey.self] = newValue }
    }
}

struct ControlRow: Identifiable {
    let id: String
    let first: any ToolboxModule
    let second: (any ToolboxModule)?

    @MainActor static func rows(_ modules: [any ToolboxModule], grouped: Bool = false) -> [Self] {
        var result: [Self] = []
        var index = 0
        while index < modules.count {
            let first = modules[index]
            let candidate = index + 1 < modules.count ? modules[index + 1] : nil
            let row = Self(id: first.descriptor.id, first: first, second: candidate)
            let pair =
                (grouped && row.layout != .standard)
                || (first.pairsInQuickPanel && candidate?.pairsInQuickPanel == true)
            result.append(pair ? row : Self(id: row.id, first: first, second: nil))
            index += pair ? 2 : 1
        }
        return result
    }
    enum Layout { case standard, system, shortcuts }
    @MainActor var layout: Layout {
        guard let second else { return .standard }
        if first.descriptor.id == SceneTool.info.id && second.descriptor.id == ResourceWatchTool.info.id {
            return .system
        }
        if first.descriptor.id == ClipboardTool.info.id && second.descriptor.id == CampusTool.info.id {
            return .shortcuts
        }
        return .standard
    }

    /// Compact modules can share a row. Expanded controls always get the full width.
    /// The custom list retains every original adjacency, including plug-ins.
    @MainActor static func panelRows(_ host: Host) -> [Self] {
        rows(host.toolGroups(pinnedOnly: true).flatMap(\.tools), grouped: host.arrangement == .categories)
    }

}

private struct ToolSurface: View {
    let host: Host
    #if DEBUG
        @Environment(\.panelTestID) private var testID
    #endif
    let tool: any ToolboxModule
    var height: CGFloat? = nil
    var body: some View {
        tool.quickView().frame(maxWidth: .infinity)
            .frame(minHeight: height)
            .controlSurface(height == nil && tool.pairsInQuickPanel ? 29 : 24)
            #if DEBUG
                .onGeometryChange(for: CGRect.self) {
                    $0.frame(in: .global)
                } action: { rect in
                    if let testID, testID == host.testedPanelID { host.controlFrames[tool.descriptor.id] = rect }
                }
            #endif
    }
}

struct ScreenOffButton: View {
    let host: Host
    var height = ToolMetrics.quickFooter

    var body: some View {
        let problem = host.screenOffProblem
        let scenes = host.registry.module(SceneTool.info.id) as? SceneTool
        let hint =
            problem
            ?? (scenes?.isEnabled == true
                ? "立即熄灭所有显示器。防睡眠仍由情景模式的供电与断电保护规则管理。"
                : "立即熄灭所有显示器，电脑继续运行。亮屏后恢复原有睡眠策略。")
        Button(action: host.turnOffDisplay) {
            HStack(spacing: 5) {
                if problem == nil {
                    Image(systemName: "display").font(.system(size: 15, weight: .medium))
                } else {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
                Text("熄屏").font(.system(size: 13.5, weight: .medium)).lineLimit(1)
            }
            .frame(width: 68, height: height).contentShape(.capsule)
        }
        .buttonStyle(Touchable(radius: 22)).controlSurface(22)
        .accessibilityLabel("一键熄屏").accessibilityHint(hint).help(hint)
    }
}

/// The dashboard and the footer remain accessible on small screens. The center
/// scrolls only when the actual controls no longer fit, including after disclosure.
struct QuickPanel: View {
    let host: Host
    let availableHeight: CGFloat
    #if DEBUG
        @Environment(\.panelTestID) private var testID
    #endif
    private var gap: CGFloat { ToolMetrics.quickGap(available: availableHeight) }
    var body: some View {
        let rows = ControlRow.panelRows(host)
        let spacing = gap
        let viewport = ToolMetrics.quickViewport(available: availableHeight)
        let header = ToolMetrics.quickHeader(available: availableHeight)
        @Bindable var model = host
        CatSurface(host: host, visible: host.popoverVisible) {
            VStack(spacing: spacing) {
                QuickDashboard(host: host, compact: header < 70).frame(height: header)
                    #if DEBUG
                        .onGeometryChange(for: CGRect.self) {
                            $0.frame(in: .global)
                        } action: {
                            if let testID, testID == host.testedPanelID { host.monitorBounds?($0) }
                        }
                    #endif
                ViewThatFits(in: .vertical) {
                    controls(rows, spacing: spacing).fixedSize(horizontal: false, vertical: true)
                    ScrollView(.vertical) {
                        controls(rows, spacing: spacing).padding(.vertical, 2)
                    }
                    .scrollIndicators(NSScroller.preferredScrollerStyle == .legacy ? .automatic : .hidden)
                    .scrollBounceBehavior(.basedOnSize)
                    .frame(height: viewport)
                    .modifier(OverflowEdges())
                    .clipShape(.rect(cornerRadius: 21))
                }
                .frame(maxHeight: viewport)
                .fixedSize(horizontal: false, vertical: true)
                footer
            }
            .environment(\.quickExpansion, $model.expandedQuickTool)
            .padding(.horizontal, ToolMetrics.quickInset)
            .padding(.vertical, spacing)
            .frame(width: ToolMetrics.quickWidth)
            .fixedSize(horizontal: false, vertical: true)
            .environment(\.isQuickPanel, true)
            .onGeometryChange(for: CGFloat.self) {
                $0.size.height
            } action: { old, new in
                guard host.popoverVisible, abs(old - new) > 0.5 else { return }
                host.didChangeLayout()
            }
        }
    }

    @ViewBuilder private func controls(_ rows: [ControlRow], spacing: CGFloat) -> some View {
        if rows.isEmpty {
            Button {
                host.show(.settings)
            } label: {
                Label("管理快捷工具", systemImage: "plus.circle.fill")
                    .font(.system(size: 13.5, weight: .medium))
                    .frame(maxWidth: .infinity, minHeight: 60).contentShape(.capsule)
            }.buttonStyle(Touchable(radius: 30)).controlSurface(30)
        } else {
            VStack(spacing: spacing) {
                ForEach(rows) { row in
                    HStack(alignment: .top, spacing: spacing) {
                        let height: CGFloat? = row.layout == .system ? 110 : row.second != nil ? 62 : nil
                        ToolSurface(host: host, tool: row.first, height: height)
                        if let second = row.second {
                            ToolSurface(host: host, tool: second, height: height)
                                .frame(width: row.layout == .system ? 113 : nil)
                        }
                    }
                    .environment(\.quickPair, row.second != nil)
                    .environment(\.systemPair, row.layout == .system)
                    if row.layout == .shortcuts, host.expandedQuickTool == row.id,
                        let tool = row.first as? ClipboardTool
                    {
                        ClipboardOptions(tool: tool)
                            .padding(.horizontal, 13).padding(.vertical, 9)
                            .controlSurface(23)
                            .transition(.opacity)
                    }
                }
            }
        }
    }

    private var footer: some View {
        HStack(spacing: gap) {
            Button {
                host.show(nil)
            } label: {
                HStack(spacing: 8) {
                    CatLogo(size: 21)
                    Text("工具箱").font(.system(size: 13.5, weight: .medium)).lineLimit(1)
                }
                .frame(maxWidth: .infinity, minHeight: ToolMetrics.quickFooter).contentShape(.capsule)
            }
            .buttonStyle(Touchable(radius: 22))
            .controlSurface(22)
            .accessibilityLabel("打开工具箱").help("打开工具箱")
            ScreenOffButton(host: host)
            footerButton("clock.arrow.circlepath", "活动记录") { host.show(.activity) }
            footerButton("gearshape", "设置") { host.show(.settings) }
            footerButton("power", "退出 Cat的工具箱") { host.shouldQuit() }
        }.frame(height: ToolMetrics.quickFooter)
    }

    private func footerButton(_ symbol: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 18, weight: .medium))
                .frame(width: ToolMetrics.quickFooter, height: ToolMetrics.quickFooter).contentShape(.circle)
        }
        .buttonStyle(Touchable(radius: 22)).controlSurface(22)
        .accessibilityLabel(title).help(title)
    }
}
