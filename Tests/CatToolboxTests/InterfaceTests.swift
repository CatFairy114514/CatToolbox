import Foundation
import SwiftUI
import Testing
import ToolboxKit

@testable import CatToolbox

@Test func panelBoundsLeaveSpaceForCommands() {
    #expect(ToolMetrics.quickWidth - ToolMetrics.quickInset * 2 == 331)
    #expect(ToolMetrics.quickGap(available: 700) == 10)
    #expect(ToolMetrics.quickGap(available: 724) == 10)
    #expect(ToolMetrics.quickGap(available: 320) == 8)
    #expect(ToolMetrics.quickViewport(available: 700) == 486)
    for height: CGFloat in [300, 560, 720, 860, 1440] {
        let available = ToolMetrics.popoverHeight(screen: height)
        let viewport = ToolMetrics.quickViewport(available: available)
        let reserved =
            ToolMetrics.quickHeader(available: available) + ToolMetrics.quickFooter
            + 4 * ToolMetrics.quickGap(available: available)
        #expect(viewport + reserved <= available)
        #expect(viewport >= 60)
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

@Test @MainActor func controlCenterStaysOnItsDisplayAndExpandsDown() {
    for screen in [
        CGRect(x: 0, y: 60, width: 1470, height: 820),
        CGRect(x: -1920, y: -194, width: 1920, height: 1050),
        CGRect(x: 1470, y: 355, width: 760, height: 450),
    ] {
        let height = ToolMetrics.popoverHeight(screen: screen.height)
        for center in [screen.minX + 15, screen.midX, screen.maxX - 15] {
            let button = CGRect(x: center - 13, y: screen.maxY + 3, width: 26, height: 25)
            let frames = [576.0, 670.0, 1300.0].map { natural in
                ControlPanelWindow.position(
                    anchor: button, visible: screen,
                    size: ToolMetrics.quickSize(naturalHeight: natural, available: height))
            }
            for frame in frames {
                #expect(screen.contains(frame))
                #expect(frame.maxY == screen.maxY)
                #expect(frame.midX == frames[0].midX)
                #expect(frame.minX <= button.midX && frame.maxX >= button.midX)
            }
        }
    }
}

#if DEBUG
    @Test @MainActor func quickPanelGroupsOnlyAdjacentVisibleCompactTools() {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let host = CatToolbox.Host(directory: directory, mock: "controls")
        func rows() -> [[String]] {
            ControlRow.rows(host.registry.quickModules).map { row in
                [row.first.descriptor.id, row.second?.descriptor.id].compactMap { $0 }
            }
        }
        #expect(rows() == [["clipboard"], ["network"], ["awake"], ["resources", "campus"]])
        host.shiftTool("resources", by: -1)
        #expect(rows() == [["clipboard"], ["network"], ["resources"], ["awake"], ["campus"]])
        host.togglePin("awake", value: false)
        #expect(rows() == [["clipboard"], ["network"], ["resources", "campus"]])
        host.shiftTool("campus", by: -1)
        host.shiftTool("campus", by: -1)
        #expect(rows() == [["clipboard"], ["network"], ["campus", "resources"]])
        host.togglePin("campus", value: false)
        #expect(rows() == [["clipboard"], ["network"], ["resources"]])
        #expect(rows().flatMap { $0 } == host.registry.layout.visible)
    }

    @Test @MainActor func clipboardDisclosureBelongsToOnePanelPresentation() {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let host = CatToolbox.Host(directory: directory, mock: "controls")
        let initial = host.registry.layout
        host.popoverVisible = true
        #expect(host.expandedQuickTool == nil)
        host.expandedQuickTool = "clipboard"
        host.popoverVisible = false
        host.popoverVisible = true
        #expect(host.expandedQuickTool == nil && host.registry.layout == initial)
        host.expandedQuickTool = "clipboard"
        host.togglePin("clipboard", value: false)
        host.togglePin("clipboard", value: true)
        #expect(host.expandedQuickTool == nil && host.registry.layout == initial)
        host.popoverVisible = false
    }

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
