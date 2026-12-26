import Foundation

struct DashboardCapacity: Equatable, Sendable {
    let used: Int64
    let total: Int64
    var available: Int64 { total - used }
    var fraction: Double { Double(used) / Double(total) }

    init?(used: Int64, total: Int64) {
        guard total > 0, (0...total).contains(used) else { return nil }
        self.used = used
        self.total = total
    }
}

struct ProcessorTicks: Equatable, Sendable {
    let user: UInt32
    let system: UInt32
    let idle: UInt32
    let nice: UInt32

    func utilization(since old: Self) -> Double? {
        ProcessorSplit(self, since: old)?.busy
    }
}

struct TrafficCounters: Equatable, Sendable {
    let received: UInt64
    let sent: UInt64
    typealias Interfaces = [UInt16: Self]
}

struct TransferRate: Equatable, Sendable {
    let download: Double
    let upload: Double

    static func between(
        _ previous: TrafficCounters.Interfaces, _ current: TrafficCounters.Interfaces,
        elapsed: TimeInterval
    ) -> Self? {
        guard elapsed.isFinite, elapsed > 0, !current.isEmpty, previous.keys == current.keys else { return nil }
        var down: Double = 0
        var up: Double = 0
        for (index, next) in current {
            guard let last = previous[index], next.received >= last.received, next.sent >= last.sent else {
                return nil
            }
            down += Double(next.received - last.received)
            up += Double(next.sent - last.sent)
        }
        let rate = Self(download: down / elapsed, upload: up / elapsed)
        return rate.download.isFinite && rate.upload.isFinite ? rate : nil
    }
}

/// Raw cumulative counters are kept only in the current baseline.
struct DashboardSnapshot: Sendable {
    let date: Date
    let uptime: TimeInterval
    let ticks: ProcessorTicks?
    let memory: DashboardCapacity?
    let swap: Int64?
    let disk: DashboardCapacity?
    let traffic: TrafficCounters.Interfaces?
    var detail = DashboardRawDetails()
}

struct DashboardPoint: Equatable, Sendable {
    let date: Date
    let uptime: TimeInterval
    let cpu: Double?
    let memory: DashboardCapacity?
    let swap: Int64?
    let disk: DashboardCapacity?
    let rate: TransferRate?
    let startsSegment: Bool
    let hasProcessor: Bool
    let hasNetwork: Bool
    let detail: DashboardDetails
}

/// Bounded in time and size even when the clock changes or a source runs too fast.
struct DashboardHistory: Sendable {
    static let retention: TimeInterval = 900
    static let limit = Int(retention) + 1
    private(set) var points: [DashboardPoint] = []
    private var previous: DashboardSnapshot?

    var current: DashboardPoint? { previous == nil ? nil : points.last }

    mutating func invalidateBaseline() { previous = nil }

    mutating func add(_ next: DashboardSnapshot, interval: Int) {
        guard next.uptime.isFinite, next.uptime >= 0, next.date.timeIntervalSinceReferenceDate.isFinite else {
            invalidateBaseline()
            return
        }
        if let last = points.last, next.date <= last.date || next.uptime <= last.uptime {
            points.removeAll()
            invalidateBaseline()
        }
        if let previous {
            let elapsed = next.uptime - previous.uptime
            let wall = next.date.timeIntervalSince(previous.date)
            if elapsed > Double(interval) * 2.5 || abs(wall - elapsed) > 1 {
                invalidateBaseline()
            }
        }
        let detail = DashboardDetails(next, since: previous)
        var rate: TransferRate?
        if let previous {
            if let counters = next.traffic, let last = previous.traffic,
                next.detail.names == previous.detail.names
            {
                rate = .between(last, counters, elapsed: next.uptime - previous.uptime)
            }
        }
        points.removeAll { next.date.timeIntervalSince($0.date) > Self.retention }
        if points.count >= Self.limit { points.removeFirst(points.count - Self.limit + 1) }
        points.append(
            DashboardPoint(
                date: next.date, uptime: next.uptime, cpu: detail.processor?.busy, memory: next.memory,
                swap: next.swap,
                disk: next.disk, rate: rate, startsSegment: previous == nil, hasProcessor: next.ticks != nil,
                hasNetwork: next.traffic?.isEmpty == false, detail: detail))
        previous = next
    }
}
