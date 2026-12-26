import Darwin
import Foundation
import Testing

@testable import CatToolbox

@Test func processDeltasGuardReusedPIDsAndCounterResets() {
    let id = ProcessID(pid: 77, start: 900)
    let previous = ProcessCounter(id: id, ticks: 200, footprint: 500, read: 5, written: 8)
    func row(_ who: ProcessID, _ ticks: UInt64, _ bytes: UInt64, interval: UInt64 = 100) -> MonitorProcess {
        let current = ProcessCounter(id: who, ticks: ticks, footprint: 450, read: bytes, written: 50)
        return MonitorProcess(current, previous: previous, elapsed: interval, seconds: 2)
    }
    let healthy = row(id, 440, 63)
    #expect(healthy.fraction == 2.4)
    #expect(healthy.cpuLabel == "240%" && healthy.io == 50)
    let reused = row(ProcessID(pid: 77, start: 1200), 440, 63)
    #expect(reused.fraction == nil && reused.io == nil && reused.memory == 450)
    let reset = row(id, 0, 2)
    #expect(reset.fraction == nil && reset.io == nil)
    #expect(row(id, 220, 63, interval: 0).fraction == nil)
}

@Test func processSummaryKeepsRankingsSeparateAndSupportsAnonymizing() {
    let rows = (1...4).map { index -> MonitorProcess in
        let id = ProcessID(pid: Int32(index), start: 17)
        let old = ProcessCounter(id: id, ticks: 0, footprint: 0)
        let point = ProcessCounter(
            id: id, ticks: UInt64(index), footprint: Int64(50 - index),
            written: index == 2 ? 1024 : 0)
        var row = MonitorProcess(point, previous: old, elapsed: 10, seconds: 1)
        row.name = "Example"
        return row
    }
    let summary = ProcessSummary(total: 9, readable: 4, leaders: rows)
    #expect(summary.ranked(by: .cpu, count: 1).first?.id.pid == 4)
    #expect(summary.ranked(by: .memory, count: 2).map(\.id.pid) == [1, 2])
    #expect(summary.ranked(by: .io, count: 1).first?.id.pid == 2)
    #expect(summary.ranked(by: .io, count: -1).isEmpty)
    #expect(summary.anonymized.leaders.allSatisfy { $0.name == nil })
}

@Test func optionalGraphicsReportsRealZerosAndNeverSubstitutesMissingValues() throws {
    #expect(GraphicsReading.fraction(nil) == nil)
    #expect(GraphicsReading.fraction(NSNumber(value: false)) == nil)
    #expect(GraphicsReading.fraction(NSNumber(value: 0)) == 0)
    #expect(GraphicsReading.fraction(NSNumber(value: 100)) == 1)
    #expect(GraphicsReading.fraction(NSNumber(value: 101)) == nil)
    #expect(GraphicsReading.fraction(NSNumber(value: -1)) == nil)
    let values: [Double?] = [0, 0.2, nil, 0.75, 0.25]
    var history = DashboardHistory()
    for (i, value) in values.enumerated() {
        history.add(
            DashboardSnapshot(
                date: .init(timeIntervalSince1970: Double(i)), uptime: Double(i),
                ticks: nil, memory: nil, swap: nil, disk: nil, traffic: nil,
                detail: .init(graphics: .init(usage: value, renderer: 0.2, tiler: 0.35, cores: 8))), interval: 1)
    }
    let series = DashboardSeries(history, metric: .gpu, range: .minute)
    #expect(series.primary.count == 4 && series.primary.seconds == 2)
    #expect(abs((try #require(series.primary.average)) - 0.30) < 0.000001)
    #expect(DashboardSeries(history, metric: .gpu, range: .minute, trace: .renderer).primary.maximum == 0.2)
    #expect(DashboardSeries(history, metric: .gpu, range: .minute, trace: .tiler).primary.minimum == 0.35)
    #expect(!DashboardTrace.renderer.compatible(with: .cpu))
}

@Test @MainActor func dashboardsShareHistoryWhileDetailNavigationKeepsAnOverview() throws {
    let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let host = CatToolbox.Host(directory: root, mock: "ready")
    host.inspect(.gpu, trace: .renderer)
    #expect(host.inspecting)
    host.openActivity(source: "network")
    host.goBack()
    #expect(host.inspecting && host.dashboard.metric == .gpu && host.dashboard.trace == .renderer)
    host.goBack()
    #expect(!host.inspecting && host.destination == .dashboard)
    host.goForward()
    #expect(host.inspecting)
    host.showOverview()
    #expect(!host.inspecting)
    let prefs = host.preferences
    host.setProcessPrivacy(true)
    let reopened = CatToolbox.Host(directory: root, mock: "ready")
    #expect(reopened.dashboard.hideProcessNames)
    #expect(reopened.preferences.theme == prefs.theme && reopened.preferences.arrangement == prefs.arrangement)
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["CAT_TEST_DASHBOARD"] == "1"))
@MainActor func desktopOnlySamplingAndNamePrivacy() async throws {
    let folder = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let model = DashboardModel()
    let host = CatToolbox.Host(directory: folder, mock: "ready", dashboard: model)
    defer {
        host.monitorVisible = false
        host.windowVisible = false
        host.popoverVisible = false
    }
    host.setProcessPrivacy(true)
    host.popoverVisible = true
    try await eventuallyDashboard { model.history.points.count >= 2 }
    #expect(model.history.points.count >= 2 && model.machine == nil)
    host.monitorVisible = true
    host.popoverVisible = false
    try await eventuallyDashboard {
        model.machine?.processes?.leaders.contains { ($0.fraction ?? 0) > 0 } == true
    }
    let machine = try #require(model.machine)
    let summary = try #require(machine.processes)
    let gpu = model.displayedPoint?.detail.graphics
    #expect(summary.total >= summary.readable && summary.readable > 0)
    #expect(!summary.leaders.isEmpty && summary.leaders.allSatisfy { $0.name == nil })
    #expect(summary.leaders.count <= 3 * ProcessSampler.limit)
    #expect(summary.leaders.contains { ($0.fraction ?? 0) > 0 })
    #expect(machine.load.count == 3 && machine.hardware.logical > 0)
    if let ratio = gpu?.usage { #expect((0...1).contains(ratio)) }
    print(
        "Telemetry: logical cores", machine.hardware.logical, "GPU available", gpu?.usage != nil,
        "physical power", machine.power?.source.rawValue ?? "—",
        "display", machine.display?.pixels ?? "—", "load samples", machine.load.count, "processes",
        summary.readable, "/", summary.total)
    host.windowVisible = true
    host.monitorVisible = false
    #expect(model.sampling && model.machine != nil)
    model.suspend(.display, true)
    #expect(!model.sampling && model.machine == nil)
    model.suspend(.display, false)
    host.setProcessPrivacy(false)
    try await eventuallyDashboard {
        model.machine?.processes?.leaders.contains { $0.name != nil } == true
    }
    #expect(model.machine?.processes?.leaders.contains { $0.name != nil } == true)
    model.togglePause()
    host.setProcessPrivacy(true)
    #expect(model.machine?.processes?.leaders.allSatisfy { $0.name == nil } == true)
    host.popoverVisible = true
    host.windowVisible = false
    #expect(model.machine == nil)
    model.togglePause()
    try await eventuallyDashboard { !model.priming && model.displayedPoint != nil }
    #expect(model.sampling && model.machine == nil && model.displayedPoint?.detail.graphics == nil)
    host.popoverVisible = false
    #expect(!model.sampling && model.machine == nil)
}
