import Foundation

enum WatchLimits {
    static let gb: Int64 = 1_000_000_000
    static let focus = 2 * gb
    static let focusClear: Int64 = 1_600_000_000
    static let growth = gb
    static let rises = 8
    static let swap = 8 * gb
    static let swapClear = 7 * gb
    static let low = 15 * gb
    static let lowClear = 17 * gb
    static let urgent = 5 * gb
    static let urgentClear = 6 * gb
    static let period: TimeInterval = 60
    static let stale: TimeInterval = 90
    static let window = 11
    static let span: ClosedRange<TimeInterval> = 540...660
    static let recovery = 2
    static let calmWindows = 3
}

enum WatchLevel: Int, Comparable, Codable, Sendable {
    case clear, yellow, orange, red
    static func < (l: Self, r: Self) -> Bool { l.rawValue < r.rawValue }
    var title: String {
        switch self {
        case .clear: "未见异常"
        case .yellow: "黄色提醒"
        case .orange: "橙色预警"
        case .red: "红色紧急"
        }
    }
    var symbol: String {
        switch self {
        case .clear: "checkmark.circle"
        case .yellow: "exclamationmark.circle.fill"
        case .orange: "exclamationmark.triangle.fill"
        case .red: "exclamationmark.octagon.fill"
        }
    }
}

struct TargetReading: Codable, Equatable, Sendable {
    let name: String
    var count = 0
    var readable = 0
    var bytes: Int64 = 0
}

struct WatchPoint: Codable, Equatable, Sendable {
    var disk: Int64?
    var swap: Int64?
    var diskIssue: SampleIssue?
    var swapIssue: SampleIssue?
    var censusIssue: SampleIssue?
    var targets = ResourceReader.targets.map { TargetReading(name: $0) }
    var count = 0
    var readable = 0
    var denied = 0
    var unknownNames = 0
    var diskChange: Int64?
    var swapChange: Int64?
    var focusChange: Int64?
    var windowCount = 0
    var evaluatedProcesses: Int?
    var recheck: Bool?
    var hasData: Bool { disk != nil || swap != nil || readable > 0 || focusComplete }
    var incomplete: Bool {
        disk == nil || swap == nil || censusIssue != nil || readable < count || unknownNames > 0
    }
    // Keep the exact coverage for history and alert bounds. System-protected
    // unrelated processes alone do not disable a monitoring source.
    enum Source: String {
        case disk = "磁盘"
        case swap = "交换"
        case processes = "进程"
        case services = "重点服务"
    }
    var missingSources: [Source] {
        var result = [Source]()
        if disk == nil { result.append(.disk) }
        if swap == nil { result.append(.swap) }
        if censusIssue != nil || (count > 0 && readable == 0) {
            result.append(.processes)
        } else if !focusComplete {
            result.append(.services)
        }
        return result
    }

    var monitoringState: String {
        guard hasData else { return "采样失败" }
        let missing = missingSources
        guard let source = missing.first else { return "监测中" }
        guard missing.count == 1 else { return "部分指标不可用" }
        return source == .services ? "重点服务受限" : source.rawValue + "待复测"
    }

    var focusComplete: Bool {
        censusIssue == nil && unknownNames == 0 && targets.allSatisfy { $0.count == $0.readable }
    }
    var focusCount: Int { targets.reduce(0) { $0 + $1.count } }
    var focus: Int64? {
        guard focusComplete || targets.contains(where: { $0.readable > 0 }) else { return nil }
        return targets.reduce(0) { $0 + $1.bytes }
    }
}

enum WatchKey: Hashable, Sendable, Codable {
    case services, swap, disk
    case growth(ProcessID)
    var isGrowth: Bool {
        if case .growth = self { return true }
        return false
    }
    var title: String {
        switch self {
        case .services: "重点服务合计"
        case .swap: "已用交换偏高"
        case .disk: "启动盘空间不足"
        case .growth: "进程内存持续增长"
        }
    }
}

struct WatchCause: Codable, Equatable, Sendable, Identifiable {
    var id: WatchKey { key }
    let key: WatchKey
    let first: Date
    var level: WatchLevel
    var peak: WatchLevel
    var name: String?
    var baseline: Int64?
    var trendStart: Date?
    var firstValue: Int64?
    var firstIsBound: Bool?
    var worstAt: Date?
    var targetsAtPeak: [TargetReading]?
    var value: Int64?
    var worst: Int64
    var lowerBound = false
    var worstIsBound = false
    var uncertain = false
    var gap = false
    var ended: Date?
    var confirmedExit: Bool?
    var active: Bool { ended == nil }
}

struct WatchIncident: Codable, Equatable, Sendable, Identifiable {
    var id = UUID()
    let opened: Date
    var last: Date
    var ended: Date?
    var peak: WatchLevel = .clear
    var peakAt: Date?
    var causes: [WatchCause] = []
    var point: WatchPoint
    var minimumDisk: Int64?
    var maximumSwap: Int64?
    var incomplete = false
    var hasGap = false
    var ongoing: Bool { ended == nil }
    var level: WatchLevel {
        causes.lazy.filter { $0.active && !$0.uncertain }.map(\.level).max() ?? .clear
    }
    var unknown: Bool { causes.contains { $0.active && $0.uncertain } }
    var reasons: String {
        var names: [String] = []
        for reason in causes where !names.contains(reason.key.title) { names.append(reason.key.title) }
        return names.joined(separator: "、")
    }

    mutating func include(_ point: WatchPoint, time: Date) {
        self.point = point
        last = time
        if let disk = point.disk { minimumDisk = min(minimumDisk ?? disk, disk) }
        if let swap = point.swap { maximumSwap = max(maximumSwap ?? swap, swap) }
        incomplete = incomplete || point.incomplete
        hasGap = hasGap || unknown
        if level > peak {
            peak = level
            peakAt = time
        }
        if !causes.contains(where: \.active) { ended = time }
    }
}

struct WatchEvaluation: Sendable {
    let point: WatchPoint
    /// Either the current live event, an event that just recovered, or nil.
    let event: WatchIncident?
    let notify: Bool
    let transition: Bool
}

enum WatchValue {
    static func size(_ bytes: Int64?) -> String {
        guard let bytes else { return "不可用" }
        if bytes == 0 { return "0 MB" }
        if bytes < 10_000 { return "不足 0.01 MB" }
        if bytes < WatchLimits.gb { return String(format: "%.2f MB", Double(bytes) / 1_000_000) }
        return String(format: "%.2f GB", Double(bytes) / Double(WatchLimits.gb))
    }

    static func delta(_ bytes: Int64?) -> String {
        guard let bytes else { return "样本不足" }
        if bytes == 0 { return "持平" }
        let absolute = abs(bytes)
        return (bytes > 0 ? "增加 " : "减少 ") + size(absolute)
    }

    static func reading(_ bytes: Int64?, for key: WatchKey) -> String {
        if key == .disk { return disk(bytes) }
        guard let bytes else { return "不可用" }
        if key == .swap || key == .services {
            let limit = key == .swap ? WatchLimits.swap : WatchLimits.focus
            if bytes > limit && bytes - limit < 5_000_000 {
                return "高于 \(limit / WatchLimits.gb) GB"
            }
        }
        return size(bytes)
    }

    static func disk(_ bytes: Int64?) -> String {
        guard let bytes else { return "不可用" }
        for limit in [WatchLimits.urgent, WatchLimits.low] where bytes < limit && limit - bytes <= 5_000_000 {
            return "低于 \(limit / WatchLimits.gb) GB"
        }
        return size(bytes)
    }

    static func safeName(_ name: String?) -> String? {
        guard let name, !name.isEmpty, !name.contains("/"), !name.contains("\\"),
            name.rangeOfCharacter(from: .controlCharacters) == nil
        else { return nil }
        return String(name.prefix(80))
    }
}
