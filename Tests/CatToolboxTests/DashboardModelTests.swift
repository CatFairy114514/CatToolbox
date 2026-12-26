import Foundation
import Testing

@testable import CatToolbox

private func sample(_ step: Int, time: Double? = nil, wall: Double? = nil, missing: Bool = false)
    -> DashboardSnapshot
{
    let seconds = time ?? Double(step)
    return DashboardSnapshot(
        date: Date(timeIntervalSince1970: wall ?? seconds), uptime: seconds,
        ticks: missing ? nil : ProcessorTicks(user: UInt32(step * 2), system: 8, idle: UInt32(step * 3), nice: 0),
        memory: .init(used: 40, total: 100), swap: 0, disk: nil,
        traffic: missing ? nil : [8: .init(received: UInt64(step * 112), sent: UInt64(step * 20))])
}

@Test func dashboardHistoryShowsGapsNotInventedReadings() throws {
    var history = DashboardHistory()
    func add(_ raw: DashboardSnapshot) throws -> DashboardPoint {
        history.add(raw, interval: 2)
        return try #require(history.points.last)
    }
    let first = try add(sample(0))
    #expect(first.startsSegment && first.cpu == nil && first.rate == nil)
    #expect(first.memory?.used == 40 && first.disk == nil)
    let normal = try add(sample(1))
    #expect(normal.cpu == 0.4 && normal.rate?.download == 112 && !normal.startsSegment)
    let missing = try add(sample(2, missing: true))
    #expect(!missing.hasProcessor && !missing.hasNetwork)
    let reset = try add(sample(3))
    #expect(reset.cpu == nil && reset.rate == nil && reset.hasProcessor && reset.hasNetwork)
    let resumed = try add(sample(4))
    #expect(resumed.rate?.upload == 20)
    history.invalidateBaseline()
    let pause = try add(sample(5))
    #expect(pause.startsSegment && pause.cpu == nil && pause.rate == nil)
    let gap = try add(sample(18))
    #expect(gap.startsSegment && gap.cpu == nil && gap.rate == nil)
    let wake = try add(sample(19, wall: 231))
    #expect(wake.startsSegment && wake.cpu == nil && wake.rate == nil)
    let resetTime = try add(sample(20, wall: 12))
    #expect(resetTime.startsSegment && history.points.count == 1)
    history.add(sample(21, time: .nan), interval: 1)
    #expect(history.points.count == 1)
    let expired = try add(sample(1000))
    #expect(expired.startsSegment && history.points.count == 1)
}

@Test func dashboardHistoryIsBoundedByTimeAndCount() {
    var history = DashboardHistory()
    for i in 0...1800 { history.add(sample(i, time: Double(i) * 0.5), interval: 1) }
    #expect(history.points.count == 901)
    for i in 451...1150 { history.add(sample(i, time: Double(i) * 2), interval: 2) }
    #expect(history.points.count == 451)
    #expect(history.points.first?.uptime == 1400 && history.points.last?.uptime == 2300)
}

private actor DashboardProbe {
    private(set) var count = 0
    private var held: CheckedContinuation<Void, Never>?
    func capture(hold: Bool = false) async -> DashboardSnapshot {
        count += 1
        let step = count
        if hold && step == 1 {
            await withCheckedContinuation { held = $0 }
        }
        return sample(step)
    }
    func release() {
        held?.resume()
        held = nil
    }
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["CAT_TEST_DASHBOARD"] == "1"))
@MainActor func dashboardLiveFirstDeltasAfterReopening() async throws {
    let model = DashboardModel()
    defer { model.setVisible(false) }
    var times: [Int] = []
    for interval in [DashboardInterval.one, .two, .five, .one, .two, .five] {
        model.setInterval(interval)
        let start = ContinuousClock.now
        let priorCount = model.history.points.count
        model.setVisible(true)
        #expect(model.displayedPoint == nil && model.priming)
        try await eventuallyDashboard { model.history.points.count >= priorCount + 2 }
        let elapsed = start.duration(to: .now).components
        times.append(Int(elapsed.seconds * 1000 + elapsed.attoseconds / 1_000_000_000_000_000))
        let first = try #require(model.history.points.dropFirst(priorCount).first)
        #expect(first.startsSegment && first.rate == nil && first.cpu == nil)
        #expect(first.memory != nil && first.disk != nil)
        #expect(model.displayedPoint?.cpu != nil && model.displayedPoint?.rate != nil && !model.priming)
        model.setVisible(false)
        #expect(!model.sampling)
    }
    print("Dashboard first live deltas (ms)", times)
    #expect(times.allSatisfy { (160..<750).contains($0) })
}

@MainActor func eventuallyDashboard(_ condition: () async -> Bool) async throws {
    for _ in 0...150 {
        if await condition() { return }
        try await Task.sleep(for: .milliseconds(10))
    }
    Issue.record("Dashboard observation did not arrive")
}

@Test @MainActor func dashboardStartsOnlyWhenVisibleAndFreezesWhenPaused() async throws {
    let probe = DashboardProbe()
    let model = DashboardModel(read: { await probe.capture() })
    defer { model.setVisible(false) }
    #expect(!model.sampling && model.interval == .two && !model.paused && model.history.points.isEmpty)
    model.setInterval(.five)
    model.setVisible(true)
    model.setVisible(true)
    try await eventuallyDashboard { model.history.points.count == 1 }
    #expect(await probe.count == 1)
    model.togglePause()
    #expect(model.paused && !model.sampling)
    model.setVisible(false)
    model.setVisible(true)
    model.setInterval(.one)
    #expect(!model.sampling && model.history.points.count == 1)
    model.togglePause()
    try await eventuallyDashboard { model.history.points.count == 2 }
    #expect(model.history.points.last?.startsSegment == true)
    model.suspend(.sleep, true)
    model.suspend(.session, true)
    model.suspend(.display, true)
    model.suspend(.sleep, false)
    model.suspend(.session, false)
    #expect(!model.sampling)
    model.suspend(.display, false)
    try await eventuallyDashboard { model.history.points.count == 3 }
    #expect(model.sampling)
    model.setInterval(.two)
    model.setInterval(.one)
    try await eventuallyDashboard { model.history.points.count == 4 }
    #expect(model.history.points.last?.cpu == 0.4)
    model.setVisible(false)
    #expect(!model.sampling)
    try await Task.sleep(for: .milliseconds(1100))
    #expect(await probe.count == 4)
}

@Test @MainActor func dashboardDiscardsCancelledInFlightRead() async throws {
    let probe = DashboardProbe()
    let model = DashboardModel(read: { await probe.capture(hold: true) })
    model.setVisible(true)
    try await eventuallyDashboard { await probe.count == 1 }
    model.setVisible(false)
    model.setVisible(true)
    try await eventuallyDashboard { model.history.points.count == 1 }
    await probe.release()
    try await Task.sleep(for: .milliseconds(75))
    model.setVisible(false)
    #expect(model.history.points.count == 1)
    #expect(model.history.points.first?.uptime == 2)
}

@Test @MainActor func quickMonitorSharesAStreamAndDoesNotShowStaleDeltas() async throws {
    let dir = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let probe = DashboardProbe()
    let model = DashboardModel(read: { await probe.capture() })
    let host = CatToolbox.Host(directory: dir, mock: "ready", dashboard: model)
    let layout = host.registry.layout
    let network = try #require(host.registry.module("network") as? NetworkTool)
    let report = network.report
    let watch = try #require(host.registry.module("resources") as? ResourceWatchTool)
    let samples = watch.sampleCount
    let settings = watch.settings
    host.destination = .settings
    host.popoverVisible = true
    try await eventuallyDashboard { model.history.points.count == 1 }
    #expect(model.displayedPoint?.startsSegment == true && model.displayedPoint?.rate == nil)
    host.windowVisible = true
    host.destination = .dashboard
    host.popoverVisible = false
    host.popoverVisible = true
    host.windowVisible = false
    try await eventuallyDashboard { model.history.points.count >= 2 }
    #expect(model.history.points.count == 2 && model.displayedPoint?.startsSegment == false)
    let last = model.displayedPoint
    model.togglePause()
    host.popoverVisible = false
    host.popoverVisible = true
    #expect(!model.sampling && model.displayedPoint == last)
    model.togglePause()
    #expect(model.sampling && model.displayedPoint == nil)
    try await eventuallyDashboard { model.displayedPoint != nil }
    #expect(model.displayedPoint?.startsSegment == true && model.displayedPoint?.cpu == nil)
    model.suspend(.display, true)
    #expect(!model.sampling && model.displayedPoint == nil)
    host.popoverVisible = false
    model.suspend(.display, false)
    #expect(!model.sampling && host.registry.layout == layout)
    #expect(!network.running && network.report == report)
    #expect(watch.settings == settings && watch.sampleCount == samples)
}
