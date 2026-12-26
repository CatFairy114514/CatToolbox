import Foundation
import Testing

@testable import CatToolbox

@Test func dashboardUnitsDoNotConfuseUnknownZeroAndCapacity() {
    #expect(DashboardValue.percent(nil) == "—")
    #expect(DashboardValue.percent(.nan) == "—")
    #expect(DashboardValue.percent(0) == "0%")
    #expect(DashboardValue.percent(0.991) == "99%")
    #expect(DashboardValue.rate(0) == "0 B/s")
    #expect(DashboardValue.rate(20_500) == "20.5 KB/s")
    #expect(DashboardValue.rate(2_800_000) == "2.8 MB/s")
    #expect(DashboardValue.rate(999_999) == "1 MB/s")
    #expect(DashboardValue.rate(-1) == "—")
    #expect(DashboardValue.rate(.infinity) == "—")
    #expect(DashboardValue.memory(17_179_869_184) == "16 GiB")
    #expect(DashboardValue.storage(245_107_195_904) == "245.1 GB")
    #expect(DashboardValue.storage(2_500_000_000_000) == "2.5 TB")
    #expect(DashboardValue.uptime(93610) == "1 天 2 小时")
}

@Test func dashboardHoverAndScaleUseActualTimesWithoutBridgingGaps() throws {
    var history = DashboardHistory()
    func add(_ seconds: Int) {
        let reading = DashboardSnapshot(
            date: Date(timeIntervalSince1970: Double(seconds)), uptime: Double(seconds),
            ticks: .init(user: UInt32(seconds), system: 2, idle: UInt32(seconds), nice: 0),
            memory: .init(used: 3, total: 4), swap: 2, disk: .init(used: 7, total: 10),
            traffic: [1: .init(received: UInt64(seconds * 12), sent: UInt64(seconds * 95))])
        history.add(reading, interval: 2)
    }
    add(0)
    add(2)
    let warm = DashboardSeries(history, metric: .network, range: .minute)
    #expect(warm.span == 8)
    #expect(warm.nearest(0.3) == nil)
    let last = try #require(warm.nearest(1))
    #expect(warm.x(last) == 1)
    #expect(warm.normalized(last, upload: true) == 0.95)
    #expect(warm.normalized(last) == 0.12)
    #expect(warm.rangeDescription.contains("95 B/s"))
    for seconds in stride(from: 4, through: 40, by: 2) { add(seconds) }
    history.invalidateBaseline()
    for seconds in stride(from: 60, through: 80, by: 2) { add(seconds) }
    let cpu = DashboardSeries(history, metric: .cpu, range: .minute)
    #expect(cpu.span == 60 && cpu.data.first?.uptime == 20)
    #expect(cpu.nearest(0.5) == nil)
    #expect(cpu.nearest(0.0)?.uptime == 20)
    #expect(cpu.nearest(0.99)?.uptime == 80)
    #expect(cpu.nearest(-1) == nil)
    #expect(cpu.nearest(.nan) == nil)
    let full = DashboardSeries(history, metric: .memory, range: .five)
    #expect(full.span == 80 && full.data.count == 32)
    #expect(full.nearest(0.625) == nil)
    #expect(full.normalized(last) == 0.75)
    #expect(cpu.normalized(last) == 0.5)
    #expect(DashboardSeries(history, metric: .disk, range: .minute).normalized(last) == 0.7)
}

@Test @MainActor func dashboardHostRespectsVisibilityAndKeepsModuleState() async throws {
    let dir = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let model = DashboardModel(read: {
        DashboardSnapshot(
            date: .now, uptime: 100, ticks: nil, memory: nil, swap: nil, disk: nil, traffic: nil)
    })
    let host = CatToolbox.Host(directory: dir, mock: "ready", dashboard: model)
    let original = host.registry.layout
    #expect(host.destination == .dashboard && !model.sampling)
    host.popoverVisible = true
    #expect(model.sampling)
    host.windowVisible = true
    host.destination = .settings
    #expect(model.sampling)
    host.destination = .dashboard
    host.popoverVisible = false
    #expect(model.sampling)
    let watch = try #require(host.registry.module("resources") as? ResourceWatchTool)
    let network = try #require(host.registry.module("network") as? NetworkTool)
    let config = watch.settings
    let report = network.report
    model.metric = .memory
    for next in [Destination.settings, .activity] + original.order.map({ .tool($0) }) {
        host.destination = next
        #expect(!model.sampling)
        host.destination = .dashboard
        host.refreshPresentation()
        #expect(model.sampling)
    }
    model.togglePause()
    host.windowVisible = false
    host.windowVisible = true
    #expect(!model.sampling && model.paused && model.metric == .memory)
    #expect(config == watch.settings && watch.sampleCount == 0)
    #expect(report == network.report && !network.running)
    #expect(host.registry.layout == original)
    host.windowVisible = false
}
