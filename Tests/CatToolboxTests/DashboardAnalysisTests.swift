import Foundation
import Testing

@testable import CatToolbox

private let wifi = InterfaceLabel(device: "en0", kind: "Wi-Fi")
private let cable = InterfaceLabel(device: "en10", kind: "以太网")
private let idle = InterfaceLabel(device: "en2", kind: "以太网")

private func observation(_ time: Int, _ received: Int? = nil, withMemory: Bool = true) -> DashboardSnapshot {
    let tick = UInt32(time)
    let used = Int64(time)
    let ram =
        withMemory
        ? MemoryBreakdown(anonymousPages: used, wiredPages: 2, compressedPages: 3, page: 1024, total: 2048 * 1024)
        : nil
    let counters = received.map { DashboardCounter($0) }
    return DashboardSnapshot(
        date: Date(timeIntervalSince1970: Double(time)), uptime: Double(time),
        ticks: .init(user: tick * 2, system: tick, idle: tick * 6, nice: tick),
        memory: ram?.capacity, swap: used * 5, disk: .init(used: 25, total: 100),
        traffic: counters?.traffic,
        detail: .init(
            cores: [
                .init(user: tick, system: 0, idle: tick * 3, nice: 0),
                .init(user: 0, system: tick, idle: tick, nice: 0),
            ],
            memory: ram, pressure: .normal, heat: "正常",
            storage: [17: .init(read: UInt64(time * 64), written: UInt64(time * 80))],
            names: [1: wifi, 2: cable, 3: idle]))
}

private struct DashboardCounter {
    let traffic: TrafficCounters.Interfaces
    init(_ total: Int) {
        traffic = [
            1: .init(received: UInt64(total), sent: UInt64(total * 2)),
            2: .init(received: UInt64(total * 3), sent: 0), 3: .init(received: 17, sent: 3),
        ]
    }
}

@Test func dashboardBreakdownValidatesCountersAndPageArithmetic() throws {
    let first = ProcessorTicks(user: 1, system: 0, idle: 1, nice: 0)
    let next = ProcessorTicks(user: 3, system: 1, idle: 7, nice: 1)
    let split = try #require(ProcessorSplit(next, since: first))
    #expect(split.user == 0.3 && split.system == 0.1 && split.idle == 0.6 && split.busy == 0.4)
    #expect(ProcessorSplit(first, since: next) == nil)
    #expect(ProcessorSplit(first, since: first) == nil)
    let maximum = try #require(
        MemoryBreakdown(
            anonymousPages: 0, wiredPages: 0, compressedPages: 1,
            page: .max, total: .max))
    #expect(maximum.capacity.used == .max && maximum.capacity.available == 0)
    for (a, w, c, page, total): (Int64, Int64, Int64, Int64, Int64) in [
        (-1, 0, 0, 1, 10), (0, -1, 1, 1, 10), (0, 0, -1, 1, 10), (0, 0, 0, 0, 16), (1, 0, 0, 1, 0),
        (1, 1, 1, 4, 11), (.max, 1, 1, 2, .max), (1, .max, 1, 1, .max), (.max, 0, 1, 1, .max),
    ] {
        #expect(
            MemoryBreakdown(
                anonymousPages: a, wiredPages: w, compressedPages: c, page: page,
                total: total) == nil)
    }
    #expect(DashboardValue.amount(0) == "0 B")
    #expect(DashboardValue.amount(5_250_000) == "5.25 MB")
    #expect(DashboardValue.amount(.nan) == "—")
    #expect(DashboardValue.ramSize(5) == "5 B")
    #expect(DashboardValue.ramSize(1_048_576) == "1 MiB")
    #expect(DashboardValue.ramSize(1_073_741_824) == "1 GiB")
    #expect(DashboardValue.ramSize(-1) == "—")
}

@Test func diskCountersHandleMultipleDevicesDisconnectsAndResets() {
    let a: DiskCounters.Devices = [1: .init(read: 7, written: 3), 3: .init(read: 10, written: 5)]
    let b: DiskCounters.Devices = [1: .init(read: 17, written: 23), 3: .init(read: 20, written: 25)]
    #expect(DiskSpeed.between(a, b, elapsed: 2) == .init(read: 10, write: 20))
    #expect(DiskSpeed.between(a, a, elapsed: 1) == .init(read: 0, write: 0))
    #expect(DiskSpeed.between(b, a, elapsed: 2) == nil)
    #expect(DiskSpeed.between([:], [:], elapsed: 1) == nil)
    #expect(DiskSpeed.between(a, b.filter { $0.key == 1 }, elapsed: 1) == nil)
    for interval in [0.0, -1, .nan, .infinity, .leastNonzeroMagnitude] {
        #expect(DiskSpeed.between(a, b, elapsed: interval) == nil)
    }
}

@Test func dashboardDetailsResetOnlyAffectedChannelsAndDoNotReuseLabels() throws {
    var history = DashboardHistory()
    history.add(observation(0, 0), interval: 2)
    let first = try #require(history.current)
    #expect(first.detail.cores.isEmpty && first.detail.interfaces.isEmpty && first.detail.io == nil)
    history.add(observation(2, 20), interval: 2)
    let point = try #require(history.current)
    #expect(point.detail.cores == [0.25, 0.5] && point.detail.processor?.busy == point.cpu)
    #expect(point.detail.io == .init(read: 64, write: 80))
    #expect(point.detail.interfaces[wifi] == .init(download: 10, upload: 20))
    #expect(point.detail.interfaces[cable] == .init(download: 30, upload: 0))
    #expect(point.rate == .init(download: 40, upload: 20))
    #expect(point.detail.memory?.capacity == point.memory)
    var next = observation(4, 40)
    next.detail.names[1] = .init(device: "en1", kind: "iPhone USB")
    next.detail.storage = [:]
    next.detail.cores.removeLast()
    history.add(next, interval: 2)
    let changed = try #require(history.current)
    #expect(changed.detail.interfaces[wifi] == nil && changed.detail.interfaces.count == 2)
    #expect(changed.detail.interfaces[cable]?.download == 30 && changed.detail.cores.isEmpty)
    #expect(changed.detail.io == nil && changed.cpu != nil && changed.rate == nil)
    history.invalidateBaseline()
    history.add(observation(5, 80), interval: 2)
    let fresh = try #require(history.current)
    #expect(fresh.detail.interfaces.isEmpty && fresh.detail.io == nil && fresh.detail.duration == 0)
    #expect(fresh.memory != nil && fresh.cpu == nil && fresh.detail.cores.isEmpty)
}

@Test func dashboardWeightedRatesDoNotBridgeReopeningsOrOmissions() throws {
    var history = DashboardHistory()
    for (t, received) in [(0, 0), (2, 20), (5, 110)] { history.add(observation(t, received), interval: 2) }
    history.invalidateBaseline()
    history.add(observation(12, 600), interval: 2)
    history.add(observation(13, 610), interval: 2)
    history.add(observation(14, withMemory: false), interval: 2)
    history.add(observation(15, 1_000), interval: 2)
    let chart = DashboardSeries(history, metric: .network, range: .fifteen)
    #expect(chart.primary.seconds == 6 && chart.primary.count == 3)
    #expect(chart.primary.amount == 480 && chart.primary.average == 80)
    #expect(chart.primary.minimum == 40 && chart.primary.maximum == 120)
    #expect(chart.secondary?.amount == 240 && chart.secondary?.average == 40)
    #expect(chart.activeInterfaces == [wifi, cable] && chart.quietInterfaces == [idle])
    let net = DashboardSeries(history, metric: .network, range: .minute, trace: .interface(wifi))
    #expect(net.primary.amount == 120 && net.secondary?.amount == 240)
    let quiet = DashboardSeries(history, metric: .network, range: .minute, trace: .interface(idle))
    #expect(quiet.primary.average == 0 && quiet.primary.amount == 0)
    #expect(quiet.quietInterfaces.isEmpty && quiet.activeInterfaces == [wifi, idle, cable])
    let ram = DashboardSeries(history, metric: .memory, range: .minute, trace: .anonymous)
    #expect(ram.primary.seconds == 6 && ram.primary.count == 6)
    #expect(ram.primary.amount == nil && ram.primary.average == 25 * 1024 / 6.0)
    #expect(ram.secondary == nil && ram.unit == .bytes)
    let clip = DashboardStats(
        Array(history.points[1...2]), since: Date(timeIntervalSince1970: 1),
        instantaneous: true, preceding: history.points.first
    ) { $0.uptime }
    #expect(clip.seconds == 4 && clip.average == 3)
    let noValue = DashboardStats(history.points, since: .distantPast, instantaneous: false) { _ in .nan }
    #expect(noValue.count == 0 && noValue.average == nil && noValue.maximum == nil)
}

@Test @MainActor func metricChangeClearsIncompatibleFiltersAndAllTimeWindowsUseActualSeconds() throws {
    var history = DashboardHistory()
    for i in stride(from: 0, through: 900, by: 5) { history.add(observation(i, i * 2), interval: 5) }
    let model = DashboardModel(read: nil, history: history)
    let point = try #require(model.displayedPoint)
    for range in DashboardRange.allCases {
        let series = DashboardSeries(history, metric: .network, range: range)
        #expect(series.span == Double(range.rawValue) && series.primary.seconds == series.span)
        #expect(series.primary.amount == 8 * series.span)
    }
    let probes: [(DashboardMetric, DashboardTrace, Double)] = [
        (.cpu, .user, 0.3), (.cpu, .system, 0.1), (.cpu, .core(1), 0.5),
        (.memory, .anonymous, 900 * 1024), (.memory, .wired, 2048), (.memory, .compressed, 3072),
        (.memory, .swap, 4500), (.disk, .io, 64), (.network, .interface(cable), 6),
    ]
    for (metric, trace, expected) in probes {
        model.select(metric, trace: trace)
        let selected = DashboardSeries(history, metric: metric, range: .minute, trace: trace)
        #expect(model.trace == trace && selected.trace == trace)
        #expect(trace.value(point, metric: metric) == expected)
        let normalized = try #require(selected.normalized(point))
        #expect((0...1).contains(normalized) && selected.primary.count > 0)
        #expect(selected.reading(point) != "—")
        model.toggleTrace(trace)
        #expect(model.trace == .all)
    }
    model.select(.disk, trace: .io)
    model.metric = .cpu
    #expect(model.trace == .all)
    model.toggleTrace(.wired)
    #expect(model.trace == .all)
    #expect(DashboardTrace.core(-1).value(point, metric: .cpu) == nil)
    #expect(DashboardTrace.core(99).value(point, metric: .cpu) == nil)
    let invalid = DashboardSeries(history, metric: .network, range: .minute, trace: .swap)
    #expect(invalid.trace == .all && invalid.unit == .rate)
}
