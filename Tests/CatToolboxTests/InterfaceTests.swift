import Foundation
import SwiftUI
import Testing
import ToolboxKit

@testable import CatToolbox

@Test func panelBoundsLeaveSpaceForCommands() {
    #expect(ToolMetrics.quickWidth - ToolMetrics.quickInset * 2 == 331)
    for height: CGFloat in [300, 560, 720, 860, 1440] {
        let available = ToolMetrics.popoverHeight(screen: height)
        let viewport = ToolMetrics.quickViewport(available: available)
        #expect(viewport + ToolMetrics.quickHeader + ToolMetrics.quickFooter <= available)
        let tall = ToolMetrics.quickSize(naturalHeight: 2250, available: available)
        #expect(tall.width == ToolMetrics.quickWidth && tall.height == available)
        #expect(tall.height < height)
        let small = ToolMetrics.quickSize(naturalHeight: 202.5, available: available)
        #expect(small.height == 203)
    }
}

@Test func detailInsetsPreserveRoomForToolContent() {
    for width: CGFloat in [508, 562, 694, 760, 964, 1276] {
        let inset = ToolMetrics.detailInset(for: width)
        #expect((22...34).contains(inset))
        let body = min(ToolMetrics.detailWidth, width - 2 * inset)
        #expect((460...726).contains(body))
    }
}

#if DEBUG
    @Test @MainActor func toolViewsShareOneBindingAcrossSurfacesAndPins() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let host = CatToolbox.Host(directory: directory, mock: "few")
        let module = try #require(host.registry.module("example-1"))
        let first = module.toolEnabledBinding
        let second = module.toolEnabledBinding
        #expect(!first.wrappedValue && !second.wrappedValue)
        first.wrappedValue = true
        #expect(second.wrappedValue && module.isEnabled)
        host.togglePin(module.descriptor.id, value: false)
        #expect(!host.registry.quickModules.contains { $0.descriptor.id == module.descriptor.id })
        #expect(second.wrappedValue && module.isEnabled)
        second.wrappedValue = false
        #expect(!first.wrappedValue)
        await module.stop()
    }

    @Test @MainActor func emptyPanelFixtureHidesAllToolsWithoutDisablingThem() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let host = CatToolbox.Host(directory: directory, mock: "empty")
        #expect(host.registry.quickModules.isEmpty)
        #expect(host.registry.modules.count == CatToolbox.Host.registrations.count)
        #expect(host.registry.module("clipboard")?.isEnabled == true)
    }
#endif
