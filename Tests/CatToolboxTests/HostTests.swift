import ClipboardCore
import Foundation
import Testing
import ToolboxKit

@testable import CatToolbox

/// Preview mode never starts the production engine or registers a login item.
@MainActor
private func withHost(_ fixture: String = "ready", _ body: (CatToolbox.Host, ClipboardTool) throws -> Void) throws
{
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let host = CatToolbox.Host(directory: root, mock: fixture)
    host.start()
    let tool = try #require(host.registry.module("clipboard") as? ClipboardTool)
    try body(host, tool)
    #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("installed").path))
}

@Test @MainActor func upgradingTwoToolsPreservesOldOrderAndHiddenCards() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    var old = ToolLayout()
    old.merge([ClipboardTool.info, CampusTool.info])
    old.shift("campus", by: -1)
    old.show("clipboard", false)
    let store = SettingsStore(file: root.appendingPathComponent("layout.json"))
    try store.write(old)
    let host = CatToolbox.Host(directory: root, mock: "network-idle")
    host.start()
    #expect(host.registry.layout.order == ["campus", "clipboard", "network", "awake", "resources", "scenes"])
    #expect(
        host.registry.quickModules.map(\.descriptor.id) == ["campus", "network", "awake", "resources", "scenes"])
    #expect(store.read(ToolLayout.self) == old)
    let network = try #require(host.registry.module("network") as? NetworkTool)
    let awake = try #require(host.registry.module("awake") as? AwakeTool)
    #expect(!network.running && network.report == nil && !awake.isEnabled)
    host.togglePin("network", value: false)
    let next = CatToolbox.Host(directory: root, mock: "network-idle")
    #expect(next.registry.layout.visible == ["campus", "awake", "resources", "scenes"])
    #expect(next.registry.layout.order == host.registry.layout.order)
}

@Test @MainActor func presentationAndRulesSurviveReopening() throws {
    try withHost { host, tool in
        #expect(host.preferences.theme == .system && host.preferences.animate)
        #expect(tool.rules == SwitchRules())
        var destination: Destination?
        host.show = { destination = $0 }
        tool.openDetails()
        #expect(destination == .tool("clipboard"))
        host.setAppearance(.light)
        host.setAnimate(false)
        let otherPinned = host.registry.quickModules.map(\.descriptor.id).filter { $0 != "clipboard" }
        host.togglePin("clipboard", value: false)
        tool.changeDirection(control: true, enabled: false)
        tool.change {
            $0.checkEvery = 5
            $0.recoveryDelay = 15
        }
        let next = CatToolbox.Host(directory: host.directory, mock: "ready")
        let restored = try #require(next.registry.module("clipboard") as? ClipboardTool)
        #expect(next.preferences.theme == .light && !next.preferences.animate)
        #expect(next.registry.quickModules.map(\.descriptor.id) == otherPinned)
        #expect(restored.rules.enabled && !restored.rules.whenControlling && restored.rules.whenControlled)
        #expect(restored.rules.checkEvery == 5 && restored.rules.recoveryDelay == 15)
    }
}

@Test @MainActor func disablingBothDirectionsHasAReversibleMasterSwitch() throws {
    try withHost { _, tool in
        tool.changeDirection(control: true, enabled: false)
        tool.changeDirection(control: false, enabled: false)
        #expect(!tool.isEnabled)
        tool.setEnabled(true)
        #expect(tool.isEnabled && tool.rules.whenControlling && tool.rules.whenControlled)
        tool.changeDirection(control: false, enabled: false)
        tool.setEnabled(false)
        tool.setEnabled(true)
        #expect(tool.rules.whenControlling && !tool.rules.whenControlled)
    }
}

#if DEBUG
    @Test @MainActor func quickPauseOptionsShareOneModel() throws {
        try withHost { _, tool in
            #expect(tool.availableForPause)
            for seconds in [900, 3600] {
                let start = Date()
                tool.manualPause(seconds: seconds)
                let end = try #require(tool.report.hold.deadline)
                #expect(abs(end.timeIntervalSince(start) - Double(seconds)) < 1)
                #expect(tool.summary.health == .paused)
                tool.endPause()
                #expect(!tool.manual && tool.summary.health == .active)
            }
            tool.manualPause(seconds: nil)
            #expect(tool.report.hold == .indefinite)
            #expect(tool.report.hold.deadline == nil)
            tool.endPause()
            #expect(tool.availableForPause)
        }
    }
    @Test @MainActor func quickPanelLayoutUsesTheSameModulesAsTheSidebar() throws {
        try withHost("few") { host, tool in
            let ids = host.registry.modules.map(\.descriptor.id)
            let pinned = host.registry.modules.filter(\.descriptor.pinByDefault).map(\.descriptor.id)
            #expect(host.registry.quickModules.map(\.descriptor.id) == pinned)
            #expect(ids.suffix(2) == ["example-1", "example-2"])
            var expected = ids
            expected.swapAt(ids.count - 3, ids.count - 2)
            host.registry.move("example-1", by: -1)
            host.togglePin("example-2", value: false)
            let restored = CatToolbox.Host(directory: host.directory, mock: "few")
            let visible = expected.filter { $0 != "example-2" && pinned.contains($0) }
            #expect(restored.registry.quickModules.map(\.descriptor.id) == visible)
            #expect(restored.registry.orderedModules.map(\.descriptor.id) == expected)
            #expect(restored.registry.modules.count == CatToolbox.Host.registrations.count + 2)
            #expect(tool.isEnabled)
        }
    }
    @Test @MainActor func actualConnectionAndStandbyHaveDistinctLabels() throws {
        try withHost { _, tool in
            #expect(tool.remoteLabel == "未连接")
            tool.loadFixture("controlled")
            #expect(tool.remoteLabel == "本机被控中")
            tool.loadFixture("paused")
            #expect(tool.remoteLabel == "本机主控中")
            tool.loadFixture("missing")
            #expect(!tool.availableForPause && tool.summary.health == .needsAttention)
            tool.loadFixture("offline")
            #expect(tool.summary.health == .standby)
            tool.loadFixture("unknown")
            #expect(tool.summary.health == .needsAttention)
        }
    }
#endif
