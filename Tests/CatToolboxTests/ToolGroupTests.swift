import Foundation
import Testing
import ToolboxKit

@testable import CatToolbox

@Test @MainActor func categoriesAreAPresentationOfExistingToolsAndDoNotOverwriteSavedOrder() throws {
    let folder = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let settings = folder.appendingPathComponent("appearance.json")
    try Data(#"{"theme":"深色","animate":false}"#.utf8).write(to: settings)
    var layout = ToolLayout()
    layout.merge(CatToolbox.Host.registrations.map(\.descriptor))
    layout.move(from: IndexSet(integer: 5), to: 1)
    layout.show("network", false)
    layout.show("campus", false)
    let file = folder.appendingPathComponent("layout.json")
    try SettingsStore(file: file).write(layout)
    let saved = try Data(contentsOf: file)
    let host = CatToolbox.Host(directory: folder, mock: "ready")
    #expect(host.preferences.theme == .dark && !host.preferences.animate)
    #expect(host.arrangement == .categories)
    #expect(
        host.toolGroups().map { $0.tools.map(\.descriptor.id) } == [
            ["scenes", "resources"], ["awake", "clipboard"], ["campus", "network"],
        ])
    #expect(host.toolGroups(pinnedOnly: true).map(\.id) == ["system", "remote"])
    #expect(host.arrangedTools.allSatisfy { host.registry.module($0.descriptor.id) === $0 })
    host.destination = .tool("awake")
    host.expandedQuickTool = "clipboard"
    host.setArrangement(.custom)
    #expect(host.expandedQuickTool == nil && host.destination == .tool("awake"))
    #expect(host.arrangedTools.map(\.descriptor.id) == layout.order)
    #expect(host.toolGroups(pinnedOnly: true).flatMap(\.tools).map(\.descriptor.id) == layout.visible)
    let reopened = CatToolbox.Host(directory: folder, mock: "ready")
    #expect(reopened.arrangement == .custom)
    #expect(reopened.preferences.theme == .dark && !reopened.preferences.animate)
    reopened.setArrangement(.categories)
    #expect(try Data(contentsOf: file) == saved)
    #expect(reopened.registry.layout == layout)
}

@Test @MainActor func groupedToolsIncludeExtensionsAndHandleEmptySections() {
    let folder = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let host = CatToolbox.Host(directory: folder, mock: "many")
    let all = host.arrangedTools.map(\.descriptor.id)
    #expect(all.sorted() == host.registry.layout.order.sorted())
    #if DEBUG
        #expect(host.toolGroups().last?.tools.count == 12)
    #endif
    for id in host.registry.layout.visible { host.togglePin(id, value: false) }
    #expect(host.toolGroups(pinnedOnly: true).isEmpty)
    #expect(host.arrangedTools.map(\.descriptor.id) == all)
    host.togglePin("clipboard", value: true)
    #expect(host.toolGroups(pinnedOnly: true).map(\.id) == ["remote"])
    for id in all {
        let links = ToolConnections.related(to: id)
        #expect(!links.contains(id) && Set(links).count == links.count)
        #expect(links.allSatisfy { all.contains($0) })
        host.openActivity(source: id)
        #expect(host.destination == .activity && host.activitySource == id)
        host.destination = .dashboard
        #expect(host.activitySource.isEmpty)
    }
    host.openActivity(source: "unknown")
    #expect(host.activitySource.isEmpty)
}

@Test @MainActor func controlCenterRespectsEveryCombinationOfPins() throws {
    let folder = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let host = CatToolbox.Host(directory: folder, mock: "ready")
    let tools = host.arrangedTools.map(\.descriptor.id)
    let saved = host.registry.layout
    #expect(tools.count == 6)
    let initial = ControlRow.panelRows(host)
    #expect(initial.map(\.layout) == [.system, .standard, .shortcuts, .standard])
    for arrangement in ToolArrangement.allCases {
        host.setArrangement(arrangement)
        for combination in 0..<(1 << tools.count) {
            for (index, key) in tools.enumerated() {
                let pinned = (combination & (1 << index)) != 0
                if host.registry.layout.visible.contains(key) != pinned { host.togglePin(key, value: pinned) }
            }
            let expected = host.arrangedTools.map(\.descriptor.id).filter {
                host.registry.layout.visible.contains($0)
            }
            let rows = ControlRow.panelRows(host)
            let ids = rows.flatMap { [$0.first.descriptor.id, $0.second?.descriptor.id].compactMap { $0 } }
            #expect(ids == expected && Set(ids).count == ids.count)
            #expect(host.registry.layout.order == saved.order)
            for row in rows where row.second != nil {
                switch row.layout {
                case .system: #expect(row.id == "scenes" && row.second?.descriptor.id == "resources")
                case .shortcuts: #expect(row.id == "clipboard" && row.second?.descriptor.id == "campus")
                case .standard: #expect(row.first.pairsInQuickPanel && row.second?.pairsInQuickPanel == true)
                }
            }
        }
    }
    #expect(saved == host.registry.layout)
}
