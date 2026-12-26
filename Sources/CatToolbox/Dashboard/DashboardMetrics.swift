import Foundation

enum DashboardMetric: String, CaseIterable, Sendable {
    case network = "网络"
    case cpu = "CPU"
    case gpu = "GPU"
    case memory = "内存"
    case disk = "磁盘"

    var title: String {
        switch self {
        case .network: "网络流量"
        case .cpu: "CPU 使用率"
        case .gpu: "GPU 使用率"
        case .memory: "内存使用"
        case .disk: "磁盘空间"
        }
    }
    var symbol: String {
        switch self {
        case .network: "arrow.up.arrow.down"
        case .cpu: "cpu"
        case .gpu: "square.3.layers.3d"
        case .memory: "memorychip"
        case .disk: "internaldrive"
        }
    }
    var hint: String {
        switch self {
        case .network: "统计 Wi-Fi、以太网和 USB 等 en 接口的总流量，不重复计入 VPN 隧道。"
        case .cpu: "所有逻辑核心在两次读数之间的平均使用率。"
        case .gpu: "显示图形驱动报告的使用率。渲染器和分块处理可重叠，不能相加。"
        case .memory: "根据匿名页、锁定页和压缩页估算，扣除可清除页。交换空间单独显示。"
        case .disk: "启动磁盘数据卷的容量与当前实际可用空间，包含与其他卷共享的占用。"
        }
    }
    func fraction(_ point: DashboardPoint) -> Double? {
        switch self {
        case .network: nil
        case .cpu: point.cpu
        case .gpu: point.detail.graphics?.usage
        case .memory: point.memory?.fraction
        case .disk: point.disk?.fraction
        }
    }
}

enum DashboardRange: Int, CaseIterable, Sendable {
    case minute = 60
    case five = 300
    case fifteen = 900
    var title: String { "近 \(rawValue / 60) 分钟" }
}

enum DashboardValue {
    static func percent(_ fraction: Double?) -> String {
        guard let fraction, fraction.isFinite else { return "—" }
        return "\(Int((min(1, max(0, fraction)) * 100).rounded()))%"
    }

    static func memory(_ bytes: Int64) -> String {
        let value = Double(bytes) / 1_073_741_824
        return number(value, digits: 1) + " GiB"
    }

    static func storage(_ bytes: Int64) -> String {
        let value = Double(bytes) / 1_000_000_000
        if value >= 1000 { return number(value / 1000, digits: 2) + " TB" }
        if value < 1 { return number(value * 1000, digits: 1) + " MB" }
        return number(value, digits: 1) + " GB"
    }

    static func rate(_ bytes: Double) -> String {
        guard bytes.isFinite, bytes >= 0 else { return "—" }
        return amount(bytes) + "/s"
    }

    static func amount(_ bytes: Double?) -> String {
        guard let bytes, bytes.isFinite, bytes >= 0 else { return "—" }
        var value = bytes
        let units = ["B", "KB", "MB", "GB", "TB"]
        var index = 0
        while value >= 999.5 && index < units.count - 1 {
            index += 1
            value /= 1000
        }
        let digits = value >= 100 || index == 0 ? 0 : (value >= 10 ? 1 : 2)
        return number(value, digits: digits) + " " + units[index]
    }

    static func number(_ value: Double, digits: Int) -> String {
        let formatted = String(format: "%.*f", digits, value)
        guard formatted.contains(".") else { return formatted }
        var result = formatted
        while result.last == "0" { result.removeLast() }
        if result.last == "." { result.removeLast() }
        return result
    }

    static func uptime(_ elapsed: TimeInterval) -> String {
        let minutes = Int(elapsed / 60)
        if minutes >= 1440 { return "\(minutes / 1440) 天 \(minutes / 60 % 24) 小时" }
        if minutes >= 60 { return "\(minutes / 60) 小时 \(minutes % 60) 分" }
        return "\(minutes) 分钟"
    }

    static func clock(_ date: Date) -> String {
        date.formatted(
            .dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).second(.twoDigits)
                .locale(Locale(identifier: "zh_CN")))
    }
}

/// Keep a time-based scale as refresh frequency changes. Blank time stays blank.
struct DashboardSeries {
    let metric: DashboardMetric
    let trace: DashboardTrace
    let unit: DashboardUnit
    let span: TimeInterval
    let data: [DashboardPoint]
    let ceiling: Double
    let end: Date
    let primary: DashboardStats
    let secondary: DashboardStats?
    let activeInterfaces: [InterfaceLabel]
    let quietInterfaces: [InterfaceLabel]
    let coreCount: Int
    var start: Date { end.addingTimeInterval(-span) }

    init(
        _ history: DashboardHistory, metric: DashboardMetric, range: DashboardRange,
        trace selection: DashboardTrace = .all
    ) {
        self.metric = metric
        let trace = selection.compatible(with: metric) ? selection : .all
        self.trace = trace
        unit = DashboardUnit(metric, trace)
        let window = TimeInterval(range.rawValue)
        let date = history.points.last?.date ?? Date.now
        // Grow the time axis during warm-up. A fresh view shouldn't compress its first
        // few real samples into a one-pixel strip or invent earlier data.
        let age = history.points.first.map { date.timeIntervalSince($0.date) } ?? 0
        span = min(window, max(8, age))
        end = date
        let first =
            history.points.firstIndex { date.timeIntervalSince($0.date) <= window } ?? history.points.endIndex
        let preceding = first > 0 ? history.points[first - 1] : nil
        data = Array(history.points[first...])
        let lower = date.addingTimeInterval(-span)
        let instantaneous = metric == .memory || metric == .gpu || (metric == .disk && trace != .io)
        primary = DashboardStats(data, since: lower, instantaneous: instantaneous, preceding: preceding) {
            trace.value($0, metric: metric)
        }
        secondary =
            unit == .rate
            ? DashboardStats(data, since: lower, instantaneous: false) {
                trace.value($0, metric: metric, secondary: true)
            } : nil
        coreCount = metric == .cpu ? data.reduce(0) { max($0, $1.detail.cores.count) } : 0
        var active = Set<InterfaceLabel>()
        var all = Set<InterfaceLabel>()
        if metric == .network {
            for point in data {
                for (label, rate) in point.detail.interfaces {
                    all.insert(label)
                    if rate.download > 0 || rate.upload > 0 || trace == .interface(label) {
                        active.insert(label)
                    }
                }
            }
        }
        func ordered(_ a: InterfaceLabel, _ b: InterfaceLabel) -> Bool {
            a.device.compare(b.device, options: .numeric) == .orderedAscending
        }
        // Keep the active interfaces in a stable order when values fluctuate or the cursor moves.
        activeInterfaces = active.isEmpty ? all.sorted(by: ordered) : active.sorted(by: ordered)
        quietInterfaces = active.isEmpty ? [] : all.subtracting(active).sorted(by: ordered)
        let peak = max(primary.maximum ?? 0, secondary?.maximum ?? 0)
        if unit == .bytes {
            let size = 256.0 * 1_048_576
            ceiling = max(size, ceil(peak * 1.03 / size) * size)
        } else if unit == .rate {
            let magnitude = pow(10, floor(log10(max(peak, 1))))
            let step = [1, 1.5, 2, 2.5, 3, 4, 5, 6, 8, 10].first { $0 * magnitude >= peak } ?? 10
            ceiling = max(4, step * magnitude)
        } else {
            ceiling = 1
        }
    }

    func normalized(_ point: DashboardPoint, upload: Bool = false) -> Double? {
        trace.value(point, metric: metric, secondary: upload).map { $0 / ceiling }
    }

    func x(_ point: DashboardPoint) -> Double { point.date.timeIntervalSince(start) / span }

    var rangeDescription: String {
        let range = "近 \(Int(span)) 秒"
        guard primary.count > 0 else { return range + "，暂无读数" }
        if dual {
            return range + "，" + labels.0 + "峰值 " + unit.format(primary.maximum)
                + "，" + labels.1 + "峰值 " + unit.format(secondary?.maximum)
        }
        return range + "，最低 " + unit.format(primary.minimum) + "，最高 " + unit.format(primary.maximum)
    }

    func nearest(_ fraction: Double) -> DashboardPoint? {
        guard (0...1).contains(fraction) else { return nil }
        let date = start.addingTimeInterval(fraction * span)
        let next = data.firstIndex { $0.date >= date } ?? data.endIndex
        if next == data.endIndex { return data.last }
        let right = data[next]
        if right.date == date { return right }
        if next == 0 || right.startsSegment { return nil }
        let left = data[next - 1]
        return date.timeIntervalSince(left.date) < right.date.timeIntervalSince(date) ? left : right
    }
}
