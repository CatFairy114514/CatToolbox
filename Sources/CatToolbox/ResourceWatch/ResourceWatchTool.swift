import AppKit
import Foundation
import Observation
import ToolboxKit

struct WatchConfiguration: Equatable, Codable {
    var enabled = false
    var explained = false
    var notifications = false
}

struct WatchSource {
    var sample: @Sendable () async -> ResourceSample
    var now: () -> Date = { .now }
    var tick: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    var interval: Duration? = .seconds(WatchLimits.period)
    var observeSleep = true
    static func live() -> Self {
        let reader = ResourceSampler()
        return Self(sample: { await reader.read() })
    }
}

enum WatchPage: Identifiable, Equatable {
    case history
    case detail(UUID)
    var id: String {
        switch self {
        case .history: "list"
        case .detail(let id): id.uuidString
        }
    }
}

@MainActor
@Observable
final class ResourceWatchTool {
    static let info = ToolDescriptor(id: "resources", name: "资源预警", symbol: "waveform.path.ecg")
    let descriptor = ResourceWatchTool.info
    let context: ToolContext
    @ObservationIgnored private let source: WatchSource
    @ObservationIgnored private let notifier: any WatchNotifying
    @ObservationIgnored private var rules = ResourceRules()
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private var expiry: Task<Void, Never>?
    @ObservationIgnored private var job: Task<Void, Never>?
    @ObservationIgnored private var outbound: Task<Void, Never>?
    @ObservationIgnored private var permissionTask: Task<Void, Never>?
    @ObservationIgnored private var sleepToken: NSObjectProtocol?
    @ObservationIgnored private var started = false
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var lastWake: TimeInterval?
    @ObservationIgnored private var lastTick: TimeInterval?
    private(set) var sleeping = false
    private var expired = false
    private(set) var settings: WatchConfiguration
    private(set) var book: ResourceHistory
    private(set) var point: WatchPoint?
    private(set) var lastSuccess: Date?
    private(set) var permission = WatchPermission.unknown
    private(set) var notificationNote: String?
    private(set) var settingFailed = false
    private(set) var checking = false
    private(set) var sampleCount = 0
    private(set) var preview = false
    var page: WatchPage?

    init(
        context: ToolContext, source: WatchSource = .live(),
        notifier: any WatchNotifying = SystemWatchNotifications()
    ) {
        self.context = context
        self.source = source
        self.notifier = notifier
        settings = context.storage.read(WatchConfiguration.self) ?? WatchConfiguration()
        book = ResourceHistory(directory: context.directory, now: source.now())
    }

    var isEnabled: Bool { settings.enabled }
    var stale: Bool {
        guard isEnabled, !preview else { return false }
        if sleeping || expired { return true }
        guard let lastTick, let lastSuccess else { return false }
        let elapsed = source.tick() - lastTick
        return elapsed > WatchLimits.stale || elapsed < 0
            || abs(source.now().timeIntervalSince(lastSuccess) - elapsed) > 5
    }
    var level: WatchLevel {
        guard isEnabled, !stale, point != nil else { return .clear }
        return book.active?.level ?? .clear
    }
    var stateText: String {
        if !isEnabled { return "已关闭" }
        if stale { return "数据已过期" }
        guard let point else { return "等待首次采样" }
        return point.monitoringState
    }
    var riskText: String {
        if !isEnabled { return "监测已关闭" }
        if level != .clear { return level.title }
        if book.active != nil { return "上次异常，当前未知" }
        if stale || point?.hasData != true { return "风险待确认" }
        return point?.incomplete == true ? "可读指标未见异常" : WatchLevel.clear.title
    }
    var summary: ToolSummary {
        if !isEnabled { return ToolSummary(.inactive, "已关闭") }
        if level != .clear || book.active != nil { return ToolSummary(.needsAttention, riskText) }
        let complete = !stale && point?.hasData == true && point?.missingSources.isEmpty == true
        return ToolSummary(complete ? .active : .standby, stateText)
    }

    func start() {
        guard !started, !preview else { return }
        started = true
        if isEnabled { resume() }
    }

    func setEnabled(_ value: Bool) {
        guard started || preview, value != isEnabled else { return }
        settings.enabled = value
        if value { settings.explained = true }
        save()
        if preview {
            if value { setDemo(name: "watch-normal") } else { point = nil }
            return
        }
        if value { resume() } else { deactivate() }
    }

    private func save() {
        guard !preview else { return }
        do {
            try context.storage.write(settings)
            settingFailed = false
        } catch { settingFailed = true }
    }

    private func resume() {
        rules = ResourceRules(restored: book.active)
        sleeping = false
        lastWake = nil
        observeSleep()
        measure()
        schedule()
        if settings.notifications { checkPermission() }
    }

    private func observeSleep() {
        guard source.observeSleep, sleepToken == nil else { return }
        sleepToken = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willSleepNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.prepareForSleep() }
        }
    }

    private func schedule() {
        guard timer == nil, let interval = source.interval else { return }
        timer = Task(priority: .utility) { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: interval, tolerance: .seconds(1)) } catch { return }
                guard let self, !Task.isCancelled else { return }
                self.measure()
            }
        }
    }

    func prepareForSleep() {
        guard started, isEnabled, !sleeping else { return }
        sleeping = true
        cancelSampling()
        rules.interrupt()
        book.flush(tick: source.tick())
    }

    func refresh(_ reason: RefreshReason) {
        guard started, isEnabled else { return }
        switch reason {
        case .presentation, .systemChange: return
        case .manual: measure(extra: true)
        case .wake:
            let tick = source.tick()
            guard sleeping || lastWake.map({ tick - $0 > 4 }) ?? true else { return }
            lastWake = tick
            sleeping = false
            cancelSampling()
            rules.interrupt()
            point = nil
            lastTick = nil
            lastSuccess = nil
            measure()
            schedule()
        }
    }

    func measure(extra: Bool = false) {
        guard started, isEnabled, !sleeping, job == nil else { return }
        let token = generation
        let read = source.sample
        checking = true
        job = Task(priority: .utility) { [weak self] in
            let sample = await read()
            guard !Task.isCancelled, let self, self.generation == token else { return }
            let date = self.source.now()
            let tick = self.source.tick()
            let (next, output) = await self.rules.advance(sample, at: date, tick: tick, extra: extra)
            guard !Task.isCancelled, self.generation == token, self.isEnabled, self.started else { return }
            self.rules = next
            self.receive(output, at: date, tick: tick)
            self.job = nil
            self.checking = false
        }
    }

    private func receive(_ output: WatchEvaluation, at time: Date, tick: TimeInterval) {
        sampleCount += 1
        point = output.point
        if output.point.hasData {
            expiry?.cancel()
            expiry = nil
            expired = false
            lastSuccess = time
            lastTick = tick
        } else if !preview, let lastTick, expiry == nil {
            // A failed minute must turn visibly stale at 90 s even before the next timer tick.
            let delay = max(0, WatchLimits.stale - (tick - lastTick))
            expiry = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(delay)) } catch { return }
                guard let self, !Task.isCancelled, self.lastTick == lastTick else { return }
                self.expired = true
            }
        }
        book.apply(output, now: time, tick: tick)
        if output.notify, let event = output.event, !preview { send(.risk(event)) }
    }

    private func cancelSampling() {
        generation &+= 1
        expiry?.cancel()
        expiry = nil
        expired = false
        timer?.cancel()
        timer = nil
        job?.cancel()
        job = nil
        checking = false
    }

    private func deactivate(flush: Bool = true) {
        cancelSampling()
        outbound?.cancel()
        outbound = nil
        permissionTask?.cancel()
        permissionTask = nil
        if let sleepToken { NSWorkspace.shared.notificationCenter.removeObserver(sleepToken) }
        sleepToken = nil
        sleeping = false
        point = nil
        lastSuccess = nil
        lastTick = nil
        rules = ResourceRules()
        if flush { book.flush(tick: source.tick()) }
    }

    func stop() async {
        guard started else { return }
        started = false
        deactivate(flush: isEnabled)
    }

    func clearHistory() {
        book.clearFinished(tick: source.tick(), includeOpen: !isEnabled)
        page = nil
    }

    func checkPermission() {
        guard started, permissionTask == nil else { return }
        permissionTask = Task { [weak self, notifier] in
            let access = await notifier.permission()
            guard let self, !Task.isCancelled else { return }
            self.permission = access
            self.permissionTask = nil
        }
    }

    func setNotifications(_ value: Bool) {
        guard started || preview, settings.notifications != value else { return }
        notificationNote = nil
        permissionTask?.cancel()
        permissionTask = nil
        outbound?.cancel()
        outbound = nil
        settings.notifications = value
        save()
        guard value, !preview else { return }
        permissionTask = Task { [weak self, notifier] in
            let status = await notifier.permission()
            guard !Task.isCancelled else { return }
            let result = status == .undecided ? await notifier.request() : status
            guard let self, !Task.isCancelled else { return }
            self.permission = result
            self.permissionTask = nil
        }
    }

    func sendTest() {
        if preview {
            notificationNote = "模拟预览不会发送系统通知。"
            return
        }
        send(.test)
    }

    private func send(_ notice: WatchNotice) {
        guard started, isEnabled, settings.notifications, !preview else { return }
        outbound?.cancel()
        outbound = Task { [weak self, notifier] in
            let status = await notifier.permission()
            guard !Task.isCancelled, let self, self.started, self.isEnabled, self.settings.notifications else {
                return
            }
            self.permission = status
            guard status.permitted else {
                self.notificationNote = "系统通知不可用，仍会在工具箱内显示记录。"
                return
            }
            do {
                try await notifier.deliver(notice)
                guard !Task.isCancelled else { return }
                self.notificationNote = notice.route == .test ? "已提交通知，专注模式可能隐藏横幅。" : nil
            } catch {
                if !Task.isCancelled { self.notificationNote = "系统未能接收通知，请查看通知设置。" }
            }
        }
    }

    func show(_ route: WatchRoute) {
        switch route {
        case .event(let id): page = .detail(id)
        case .test:
            page = nil
            notificationNote = "已打开测试通知。"
        }
        context.openDetails()
    }

    func openActivityMonitor() {
        guard started, !preview else { return }
        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app"))
    }

    private func setDemo(name: String) {
        #if DEBUG
            guard preview else { return }
            book = ResourceHistory(directory: context.directory, memoryOnly: true)
            rules = ResourceRules()
            let urgent = name == "watch-urgent"
            let limited = name == "watch-limited"
            let now = Date()
            for minute in 0...10 {
                let index = Int64(minute)
                let gb = WatchLimits.gb
                let missing = ProcessReading(
                    pid: 42, start: nil, name: ResourceReader.targets[1], footprint: nil, issue: .denied)
                let daemon = ProcessReading(
                    pid: 41, start: 100, name: ResourceReader.targets[0],
                    footprint: urgent ? 300_000_000 : 32_000_000, issue: nil)
                let helper = ProcessReading(
                    pid: 42, start: 200, name: ResourceReader.targets[1],
                    footprint: urgent ? 800_000_000 + index * 270_000_000 : 110_000_000, issue: nil)
                var processes = [daemon, limited ? missing : helper]
                if name == "watch-protected" {
                    processes.append(
                        ProcessReading(pid: 43, start: nil, name: "Example", footprint: nil, issue: .denied))
                }
                let data = ResourceSample(
                    disk: .success(urgent ? 5_980_000_000 - index * 160_000_000 : 30 * gb - index * 28_000_000),
                    swap: limited
                        ? .failure(.denied) : .success(urgent ? 7 * gb + index * 220_000_000 : 1_200_000_000),
                    processes: .success(processes))
                let date = now.addingTimeInterval(Double(minute - 10) * 60)
                let sample = rules.evaluate(data, at: date, tick: Double(minute * 60))
                receive(sample, at: date, tick: Double(minute * 60))
            }
        #endif
    }

    #if DEBUG
        func loadFixture(_ name: String) {
            guard !started else { return }
            preview = true
            guard name.hasPrefix("watch-") else { return }
            settings = WatchConfiguration(enabled: true, explained: true, notifications: true)
            permission = name == "watch-limited" ? .denied : .allowed
            setDemo(name: name)
        }
    #endif
}
