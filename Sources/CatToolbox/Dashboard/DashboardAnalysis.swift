import Foundation

/// The selected trace is transient. Switching the main metric always returns to
/// the aggregate so an old core, disk mode or missing interface cannot leak across tabs.
enum DashboardTrace: Hashable, Sendable {
    case all
    case core(Int)
    case renderer, tiler
    case user, system, anonymous, wired, compressed, swap, io
    case interface(InterfaceLabel)

    func compatible(with metric: DashboardMetric) -> Bool {
        switch self {
        case .all: true
        case .core, .user, .system: metric == .cpu
        case .renderer, .tiler: metric == .gpu
        case .anonymous, .wired, .compressed, .swap: metric == .memory
        case .io: metric == .disk
        case .interface: metric == .network
        }
    }

    func title(for metric: DashboardMetric) -> String {
        switch self {
        case .all: metric.title
        case .core(let i): "核心 \(i + 1)"
        case .system: "系统 CPU"
        case .renderer: "GPU 渲染器"
        case .tiler: "GPU 分块处理"
        case .user: "用户 CPU"
        case .anonymous: "应用内存"
        case .wired: "锁定内存"
        case .compressed: "压缩内存"
        case .swap: "交换空间"
        case .io: "磁盘读写"
        case .interface(let label): label.title
        }
    }

    func value(_ point: DashboardPoint, metric: DashboardMetric, secondary: Bool = false) -> Double? {
        switch self {
        case .all:
            if metric != .network { return metric.fraction(point) }
            return secondary ? point.rate?.upload : point.rate?.download
        case .core(let index):
            guard point.detail.cores.indices.contains(index) else { return nil }
            return point.detail.cores[index]
        case .renderer: return point.detail.graphics?.renderer
        case .tiler: return point.detail.graphics?.tiler
        case .user: return point.detail.processor?.user
        case .system: return point.detail.processor?.system
        case .anonymous: return point.detail.memory.map { Double($0.anonymous) }
        case .wired: return point.detail.memory.map { Double($0.wired) }
        case .compressed: return point.detail.memory.map { Double($0.compressed) }
        case .swap: return point.swap.map(Double.init)
        case .io: return secondary ? point.detail.io?.write : point.detail.io?.read
        case .interface(let label):
            let rate = point.detail.interfaces[label]
            return secondary ? rate?.upload : rate?.download
        }
    }
}

enum DashboardUnit: Equatable {
    case fraction, bytes, rate
    init(_ metric: DashboardMetric, _ trace: DashboardTrace) {
        if metric == .network || trace == .io {
            self = .rate
        } else if metric == .memory && trace != .all {
            self = .bytes
        } else {
            self = .fraction
        }
    }

    func format(_ value: Double?) -> String {
        guard let value, value.isFinite, value >= 0 else { return "—" }
        switch self {
        case .rate: return DashboardValue.rate(value)
        case .fraction: return DashboardValue.percent(value)
        case .bytes: return DashboardValue.ramSize(value)
        }
    }
}

/// Use only the overlap with observed intervals. CPU and transfer rates describe
/// the preceding period. For instantaneous capacity readings use a trapezoid only
/// between two adjacent valid points. Never integrate through a gap or a reset.
struct DashboardStats: Equatable {
    let count: Int
    let seconds: Double
    let minimum: Double?
    let maximum: Double?
    let average: Double?
    let amount: Double?

    init(
        _ data: [DashboardPoint], since start: Date, instantaneous: Bool, preceding: DashboardPoint? = nil,
        value: (DashboardPoint) -> Double?
    ) {
        var count = 0
        var seconds: Double = 0
        var sum = 0.0
        var low: Double?
        var high: Double?
        var previous = preceding.flatMap(value)
        if let reading = previous, !reading.isFinite || reading < 0 { previous = nil }
        for point in data {
            guard let reading = value(point), reading.isFinite, reading >= 0 else {
                previous = nil
                continue
            }
            count += 1
            low = min(low ?? reading, reading)
            high = max(high ?? reading, reading)
            let elapsed =
                point.startsSegment ? 0 : min(point.detail.duration, point.date.timeIntervalSince(start))
            if elapsed > 0 && elapsed.isFinite {
                if !instantaneous {
                    sum += reading * elapsed
                    seconds += elapsed
                } else if let previous {
                    // At a clipped left edge interpolate only the part that falls inside the chart.
                    let first = reading + (previous - reading) * elapsed / point.detail.duration
                    sum += (first + reading) / 2 * elapsed
                    seconds += elapsed
                }
            }
            previous = reading
        }
        self.count = count
        self.seconds = seconds
        minimum = low
        maximum = high
        average = seconds > 0 ? sum / seconds : nil
        amount = seconds > 0 && !instantaneous ? sum : nil
    }
}

extension DashboardValue {
    static func ramSize(_ value: Double) -> String {
        guard value.isFinite, value >= 0 else { return "—" }
        if value == 0 { return "0 B" }
        if value < 1024 { return number(value, digits: 0) + " B" }
        if value < 1_048_576 { return number(value / 1024, digits: 1) + " KiB" }
        if value < 1_073_741_824 { return number(value / 1_048_576, digits: 1) + " MiB" }
        return number(value / 1_073_741_824, digits: 2) + " GiB"
    }

}

extension DashboardSeries {
    var title: String { trace.title(for: metric) }
    var hint: String {
        if trace == .io { return "系统块存储设备合计读写速度，包含外接存储。" }
        if case .interface(let label) = trace { return "仅显示" + label.title + "的收发速率，不会切换上网线路。" }
        if case .core = trace { return "两次读数之间该逻辑核心的平均使用率。" }
        return metric.hint
    }
    var dual: Bool { unit == .rate }
    var labels: (String, String) { trace == .io ? ("读取", "写入") : ("下载", "上传") }

    func reading(_ point: DashboardPoint?, secondary: Bool = false) -> String {
        unit.format(point.flatMap { trace.value($0, metric: metric, secondary: secondary) })
    }
}
