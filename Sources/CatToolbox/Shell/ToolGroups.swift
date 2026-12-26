import SwiftUI
import ToolboxKit

/// Presentation is independent of module startup order and the user's saved drag order.
enum ToolArrangement: String, Codable, CaseIterable {
    case categories, custom
    var title: String { self == .categories ? "按分类" : "自定义" }
    var symbol: String { self == .categories ? "square.grid.2x2" : "list.bullet" }
}

struct ToolGroup: Identifiable {
    let id: String
    let title: String
    let tools: [any ToolboxModule]
}

extension Host {
    var arrangement: ToolArrangement { preferences.arrangement ?? .categories }

    func toolGroups(pinnedOnly: Bool = false) -> [ToolGroup] {
        let modules = pinnedOnly ? registry.quickModules : registry.orderedModules
        guard !modules.isEmpty else { return [] }
        guard arrangement == .categories else {
            return [ToolGroup(id: "custom", title: "自定义顺序", tools: modules)]
        }
        let groups: [(String, String, [String])] = [
            ("system", "系统与资源", [SceneTool.info.id, ResourceWatchTool.info.id]),
            ("remote", "显示与远控", [AwakeTool.info.id, ClipboardTool.info.id]),
            ("connection", "网络连接", [CampusTool.info.id, NetworkTool.info.id]),
        ]
        var remaining = Dictionary(uniqueKeysWithValues: modules.map { ($0.descriptor.id, $0) })
        var result = [ToolGroup]()
        for (key, title, ids) in groups {
            let tools = ids.compactMap { remaining.removeValue(forKey: $0) }
            if !tools.isEmpty { result.append(.init(id: key, title: title, tools: tools)) }
        }
        let others = modules.filter { remaining[$0.descriptor.id] != nil }
        if !others.isEmpty { result.append(.init(id: "other", title: "其他工具", tools: others)) }
        return result
    }

    var arrangedTools: [any ToolboxModule] { toolGroups().flatMap(\.tools) }
}

struct ToolArrangementPicker: View {
    let host: Host
    var compact = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let p = Palette(scheme)
        HStack(spacing: 1) {
            ForEach(ToolArrangement.allCases, id: \.self) { item in
                let selected = item == host.arrangement
                Button {
                    host.setArrangement(item)
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: item.symbol).font(.system(size: 12, weight: .medium))
                        if !compact { Text(item.title).font(.system(size: 12, weight: .medium)) }
                    }
                    .foregroundStyle(selected ? p.accent : p.secondary)
                    .frame(width: compact ? 30 : 75, height: compact ? 22 : 25)
                    .contentShape(.rect)
                }
                .buttonStyle(Touchable(radius: 7))
                .trackTarget(item.rawValue)
                .testLocation("arrange." + item.rawValue)
                .help(item == .categories ? "按用途分组" : "使用自定义顺序，可长按工具拖动排序")
                .accessibilityLabel(item.title)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }.trackSelection(host.arrangement.rawValue, style: .chip).padding(2).background(
            p.chip, in: .rect(cornerRadius: 9))
    }
}

/// Related links navigate to the existing module. They never run a command, toggle a setting
/// or start a second observer. The activity filter also works with the tool's older display names.
struct ToolConnections: View {
    let host: Host
    let source: String
    static func related(to id: String) -> [String] {
        switch id {
        case "scenes": ["awake", "resources", "network"]
        case "awake": ["scenes", "clipboard"]
        case "clipboard": ["awake"]
        case "network": ["campus", "scenes"]
        case "resources": ["scenes"]
        default: []
        }
    }

    var body: some View {
        let items = Self.related(to: source).compactMap { host.registry.module($0) }
        HStack(spacing: 13) {
            if !items.isEmpty { Text("相关工具").foregroundStyle(.secondary) }
            ForEach(items, id: \.descriptor.id) { tool in
                Button {
                    host.destination = .tool(tool.descriptor.id)
                } label: {
                    Text(tool.descriptor.name).frame(height: 26).contentShape(.rect)
                }.buttonStyle(.plain).testLocation("related." + tool.descriptor.id).help(
                    "前往" + tool.descriptor.name)
            }
            Spacer(minLength: 0)
            Button {
                host.openActivity(source: source)
            } label: {
                Text("相关记录").frame(height: 26).contentShape(.rect)
            }.buttonStyle(.plain).testLocation("related.events")
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, ToolMetrics.rowInset).padding(.top, 12)
        .font(.system(size: 12)).lineLimit(1)
        .accessibilityElement(children: .contain).accessibilityLabel("关联工具和记录")
    }
}
