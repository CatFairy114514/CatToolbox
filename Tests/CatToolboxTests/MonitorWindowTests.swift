import AppKit
import Testing

@testable import CatToolbox

@Test @MainActor func deviceArtUsesModelWhenPowerReadingsAreUnavailable() {
    #expect(DevicePortrait(product: "MacBook Air (13-inch, M4)", battery: false).notebook)
    #expect(!DevicePortrait(product: "Mac mini", battery: true).notebook)
    #expect(DevicePortrait(product: nil, battery: true).notebook)
    #expect(!DevicePortrait(product: nil, battery: false).notebook)
}

@Test func desktopFitsShortLargeAndPortraitScreens() {
    for (width, height) in [
        (960, 550), (1024, 620), (1280, 654), (1440, 802), (1728, 954), (1920, 1000),
        (2560, 1350), (800, 1190), (600, 990), (3840, 2110),
    ] {
        let board = BoardLayout(size: CGSize(width: width, height: height), monitor: true)
        #expect(board.boardHeight <= CGFloat(height))
        #expect(CGFloat(height) - board.boardHeight < 1)
        #expect(board.primaryWidth >= 190 && board.primaryHeight >= 153)
        #expect(board.transferWidth >= 287 && board.transferHeight >= 124)
        #expect(board.processSize.width >= 378 && board.processSize.height >= 156)
        #expect(board.statusSize.height >= 156)
        #expect(board.rail == (width >= 1140 && height >= 675))
        #expect(board.stacked == (width < 960))
        #expect(board.detailHeight(in: CGSize(width: width, height: height)) >= 112)
    }
    let small = BoardLayout(size: CGSize(width: 510, height: 400), monitor: true)
    #expect(small.stacked && small.primaryWidth >= 160 && small.boardHeight > 400)
}

@Test func adaptiveBoardUsesTheAvailableAreaWithoutClippedRows() {
    for width in [510, 548, 599, 600, 640, 706, 810, 959, 960, 1024, 1139, 1140, 1220, 1440, 1920, 2560, 3840] {
        for height in [510, 550, 597, 598, 620, 642, 674, 675, 720, 762, 849, 850, 930, 1190, 1800] {
            let rect = CGSize(width: width, height: height)
            let plan = BoardLayout(size: rect, monitor: true)
            let primary = plan.size(for: .cpu)
            let transfer = plan.size(for: .network)
            #expect(abs(primary.width * 3 + 2 - plan.dataWidth) < 0.01)
            #expect(plan.size(for: .gpu) == primary && plan.size(for: .memory) == primary)
            #expect(plan.size(for: .disk) == transfer)
            if plan.rail {
                #expect(abs(transfer.height * 2 + 1 - plan.processSize.height) < 0.01)
                #expect(transfer.width + plan.gap + plan.processSize.width == plan.dataWidth)
                #expect(plan.dataWidth + plan.gap + plan.statusSize.width == plan.width)
            } else {
                #expect(transfer.width * 2 + 1 == plan.width)
                if plan.stacked {
                    #expect(plan.processSize.width == plan.width && plan.statusSize.width == plan.width)
                } else {
                    #expect(plan.processSize.width + plan.gap + plan.statusSize.width == plan.width)
                }
            }
            if height >= 550 && (!plan.stacked || height >= 850) {
                #expect(plan.boardHeight == rect.height)
            }
        }
    }
}

@Test @MainActor func monitorRestoresInsideDesktopOnAnotherDisplay() {
    let screen = CGRect(x: -1920, y: 39, width: 1920, height: 1000)
    let other = CGRect(x: 210, y: 620, width: 970, height: 720)
    let moved = MonitorWindow.restoredFrame(other, inside: screen)
    #expect(moved.size == other.size && screen.contains(moved))
    #expect(!MonitorWindow.fills(moved, available: screen))
    #expect(MonitorWindow.fills(screen.insetBy(dx: 1, dy: 1), available: screen))
    let standard = MonitorWindow.restoredFrame(nil, inside: screen)
    #expect(MonitorWindow.restoredFrame(.zero, inside: screen) == standard)
    #expect(!MonitorWindow.fills(standard, available: screen))
    let small = CGRect(x: 0, y: 0, width: 960, height: 576)
    let result = MonitorWindow.restoredFrame(other, inside: small)
    #expect(MonitorWindow.fills(result, available: small))
    #expect(screen.contains(MonitorWindow.restoredFrame(standard, inside: screen)))
}

@Test func overviewCursorUsesRealSharedSampleAndHonorsPauseGaps() throws {
    var history = DashboardHistory()
    for step in [0, 1, 2, 17, 18, 19] {
        history.add(
            .init(
                date: Date(timeIntervalSince1970: Double(step)), uptime: Double(step),
                ticks: nil, memory: nil, swap: nil, disk: nil, traffic: nil,
                detail: .init(graphics: .init(usage: Double(step) / 25))), interval: 1)
    }
    let gpu = DashboardSeries(history, metric: .gpu, range: .minute)
    #expect(BoardPointer.target(0.5, in: gpu) == nil)
    #expect(BoardPointer.target(nil, in: gpu) == nil)
    #expect(BoardPointer.target(.nan, in: gpu) == nil)
    let chosen = try #require(BoardPointer.target(0.95, in: gpu))
    #expect(chosen.source == .gpu && chosen.date == Date(timeIntervalSince1970: 18))
    for metric in DashboardMetric.allCases {
        let other = DashboardSeries(history, metric: metric, range: .minute)
        #expect(BoardPointer.target(0.95, in: other)?.date == chosen.date)
    }
}
