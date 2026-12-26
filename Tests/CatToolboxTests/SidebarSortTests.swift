import Foundation
import Testing
import ToolboxKit

@testable import CatToolbox

@Test func sidebarHitRegionsRejectGuttersAndInvalidCoordinates() throws {
    let row = SidebarLift.rowHeight
    let stride = SidebarLift.stride
    for y: CGFloat in [-1, row, row + 1, stride + row, 2 * stride, .infinity, .nan] {
        #expect(SidebarLift.index(at: y, count: 2) == nil)
    }
    #expect(SidebarLift.index(at: 0, count: 0) == nil)
    #expect(SidebarLift.index(at: 0, count: 2) == 0)
    #expect(SidebarLift.index(at: stride, count: 2) == 1)
    var lift = try #require(SidebarLift(order: ["a", "b", "c"], y: stride + 3))
    lift.follow(lift.startY - stride * 0.49)
    #expect(lift.target == 1)
    lift.follow(lift.startY - stride * 0.51)
    #expect(lift.target == 0)
    lift.follow(-10_000)
    #expect(lift.translation == -stride)
    lift.follow(10_000)
    lift.follow(.nan)
    #expect(lift.translation == stride)
    #expect(lift.target == 2 && lift.insertion == 3)
}

@Test @MainActor func sidebarAllFiveByFiveMovesMatchVisualPreviewAndReopen() throws {
    let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let host = CatToolbox.Host(directory: root, mock: "ready")
    host.togglePin("campus", value: false)
    host.destination = .tool("network")
    let original = host.registry.layout
    var callbacks = 0
    host.didChangeLayout = { callbacks += 1 }
    let stride = SidebarLift.stride
    for from in original.order.indices {
        for to in original.order.indices {
            let old = host.registry.layout.order
            var lift = try #require(SidebarLift(order: old, y: CGFloat(from) * stride + 5))
            lift.follow(CGFloat(to) * stride + 5)
            var expected = old
            expected.insert(expected.remove(at: from), at: to)
            for i in old.indices {
                let destination = i + Int(lift.offset(for: i) / stride)
                #expect(expected[destination] == old[i])
            }
            let before = callbacks
            host.commitSidebarMove(lift)
            host.commitSidebarMove(lift)  // a stale or same-row lift never writes again
            #expect(callbacks == before + (from == to ? 0 : 1))
            #expect(host.destination == .tool("network"))
            #expect(host.registry.orderedModules.map(\.descriptor.id) == expected)
            #expect(host.registry.layout.hidden == original.hidden)
            #expect(host.registry.quickModules.map(\.descriptor.id) == expected.filter { $0 != "campus" })
            let stored = SettingsStore(file: root.appendingPathComponent("layout.json"))
            #expect(stored.read(ToolLayout.self) == host.registry.layout)
        }
    }
    let prior = callbacks
    let head = try #require(host.registry.layout.order.first)
    host.shiftTool(head, by: -1)
    host.shiftTool(head, by: Int.max)
    host.shiftTool("missing", by: 1)
    #expect(callbacks == prior)
    host.shiftTool(head, by: 1)
    #expect(callbacks == prior + 1)
    let reopened = CatToolbox.Host(directory: root, mock: "ready")
    #expect(reopened.registry.layout == host.registry.layout)
    #expect(reopened.registry.layout.order[1] == head)
}
