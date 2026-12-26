import Darwin
import Foundation
import Observation
import ToolboxKit

struct SceneMetrics: Equatable, Sendable {
    enum Pressure: String, Sendable {
        case normal = "正常"
        case warning = "较高"
        case critical = "严重"
        case unknown = "未知"

        static func current() -> Self {
            var raw: Int32 = 0
            var size = MemoryLayout.size(ofValue: raw)
            guard sysctlbyname("kern.memorystatus_vm_pressure_level", &raw, &size, nil, 0) == 0,
                size == MemoryLayout<Int32>.size
            else { return .unknown }
            switch raw {
            case 1: return .normal
            case 2: return .warning
            case 4: return .critical
            default: return .unknown
            }
        }
    }

    var ticks: ProcessorTicks?
    var memory: DashboardCapacity?
    var available: Int64?
    var pressure = Pressure.unknown
    var thermal: ProcessInfo.ThermalState?
    var heat: String {
        switch thermal {
        case .nominal: "正常"
        case .fair: "温热"
        case .serious: "严重"
        case .critical: "危急"
        default: "未知"
        }
    }

    @concurrent static func read() async -> Self {
        let port = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, port) }
        return Self(
            ticks: DashboardReader.processor(port), memory: DashboardReader.memory(port),
            available: try? SystemSpace.dataSpace().get().available, pressure: .current(),
            thermal: ProcessInfo.processInfo.thermalState)
    }
}

enum SceneNotice: String, CaseIterable, Sendable {
    case power, pause, cable, heat, memory, disk
    var identifier: String { "scenes." + rawValue }
    init?(identifier: String) {
        guard identifier.hasPrefix("scenes.") else { return nil }
        self.init(rawValue: String(identifier.dropFirst("scenes.".count)))
    }

    var title: String {
        switch self {
        case .power: "已断开外接电源"
        case .pause: "断电保护"
        case .cable: "有线网络已断开"
        case .heat: "系统热状态严重"
        case .memory: "内存压力持续偏高"
        case .disk: "启动盘可用空间不足 20 GB"
        }
    }
}

struct SceneRisks {
    private var pressureSince: ContinuousClock.Instant?
    private(set) var active: Set<SceneNotice> = []
    private var sent: [SceneNotice: ContinuousClock.Instant] = [:]

    mutating func update(_ metrics: SceneMetrics, at now: ContinuousClock.Instant) -> [SceneNotice] {
        var next = active
        if let bytes = metrics.available {
            if bytes < 20_000_000_000 { next.insert(.disk) } else { next.remove(.disk) }
        }
        if let thermal = metrics.thermal {
            if thermal == .serious || thermal == .critical { next.insert(.heat) } else { next.remove(.heat) }
        }
        switch metrics.pressure {
        case .warning, .critical:
            if pressureSince == nil { pressureSince = now }
            if let pressureSince, pressureSince.duration(to: now) >= .seconds(180) { next.insert(.memory) }
        case .normal:
            pressureSince = nil
            next.remove(.memory)
        case .unknown:
            pressureSince = nil
        }
        defer { active = next }
        return next.subtracting(active).filter { risk in
            if let previous = sent[risk], previous.duration(to: now) < .seconds(1800) { return false }
            sent[risk] = now
            return true
        }.sorted { $0.rawValue < $1.rawValue }
    }
}

@MainActor @Observable final class SceneMonitor {
    private let capture: @Sendable () async -> SceneMetrics
    private let now: () -> ContinuousClock.Instant
    private let pulse = ToolPulse()
    private var risks = SceneRisks()
    private(set) var metrics = SceneMetrics()
    private(set) var cpu: Double?
    private(set) var interval: Int?
    private(set) var updated: Date?
    private(set) var warnings = [SceneNotice]()
    @ObservationIgnored private var reporting = false
    @ObservationIgnored var alert: (SceneNotice) -> Void = { _ in }

    init(capture: @escaping @Sendable () async -> SceneMetrics, now: @escaping () -> ContinuousClock.Instant) {
        self.capture = capture
        self.now = now
    }

    func configure(active: Bool, visible: Bool, suspended: Bool = false, reset: Bool = false) {
        let seconds: Int? = suspended ? nil : visible ? 5 : active ? 60 : nil
        guard reset || seconds != interval || active != reporting else { return }
        pulse.stop()
        if !active || suspended {
            risks = SceneRisks()
            warnings = []
        }
        reporting = active
        interval = seconds
        cpu = nil
        metrics.ticks = nil
        guard let seconds else { return }
        pulse.start(every: .seconds(seconds)) { [weak self, capture] in
            let result = await capture()
            guard !Task.isCancelled else { return }
            self?.accept(result)
        }
    }

    func accept(_ next: SceneMetrics) {
        cpu = metrics.ticks.flatMap { next.ticks?.utilization(since: $0) }
        metrics = next
        updated = .now
        guard reporting else { return }
        let due = risks.update(next, at: now())
        warnings = SceneNotice.allCases.filter { risks.active.contains($0) }
        for alertID in due { alert(alertID) }
    }
}
