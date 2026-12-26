import AppKit
import Observation
import ToolboxKit

@MainActor struct SceneEnvironment {
    var settings = SceneSettingsIO.system
    var power: () -> ScenePower = SceneSensors.power
    var network: @Sendable () async -> SceneNetwork = SceneNetwork.read
    var metrics: @Sendable () async -> SceneMetrics = SceneMetrics.read
    var events: any SceneListening = SceneEvents()
    var hold: any SceneHolding = SceneHold()
    var screen = SceneDisplayIO()
    var notifications: any SceneNotifying = SystemWatchNotifications()
    var now: () -> ContinuousClock.Instant = { .now }
}

@MainActor @Observable final class SceneTool {
    static let info = ToolDescriptor(id: "scenes", name: "情景模式", symbol: "switch.2")
    let descriptor = SceneTool.info
    let context: ToolContext
    let recovery: SceneRecovery
    let monitor: SceneMonitor
    let display: SceneDisplay
    let alerts: SceneAlerts
    private let environment: SceneEnvironment
    private let heartbeat = ToolPulse()

    enum Phase: String {
        case idle = ""
        case preparing = "正在备份"
        case restoring = "正在恢复"
    }

    private(set) var phase = Phase.idle
    private(set) var preferences: ScenePreferences
    private(set) var since: ContinuousClock.Instant?
    private(set) var outage = SceneOutage()
    private(set) var power = ScenePower()
    private(set) var network = SceneNetwork()
    private(set) var holding = false
    private(set) var holdProblem: String?
    private(set) var notice: String?
    private(set) var slowPowerEvents = false
    private(set) var manualProblem: String?
    private(set) var preview = false
    private(set) var sleeping = false
    private(set) var sessionInactive = false
    @ObservationIgnored var manualDisplay: () -> Void = {}
    @ObservationIgnored private var started = false
    @ObservationIgnored private var detail = false
    @ObservationIgnored private var quick = false
    @ObservationIgnored private var observing = false
    @ObservationIgnored private var attemptedPowerChange = false
    @ObservationIgnored private var displayAsleep = false
    @ObservationIgnored private var lastCable: Bool?
    @ObservationIgnored private var transition: Task<Void, Never>?
    @ObservationIgnored private var applying: Task<Void, Never>?
    @ObservationIgnored private var policyRead: Task<Void, Never>?
    @ObservationIgnored private var networkRead: Task<Void, Never>?
    @ObservationIgnored private var buffer: Task<Void, Never>?
    @ObservationIgnored private var retry: Task<Void, Never>?

    init(context: ToolContext, environment: SceneEnvironment = .init()) {
        self.context = context
        self.environment = environment
        preferences = context.storage.read(ScenePreferences.self)?.validated ?? .init()
        recovery = SceneRecovery(directory: context.directory, io: environment.settings)
        monitor = SceneMonitor(capture: environment.metrics, now: environment.now)
        alerts = SceneAlerts(context: context, notifier: environment.notifications)
        display = SceneDisplay(io: environment.screen, now: environment.now) {
            context.record("未能确认自动熄屏，已暂停本次空闲请求。", kind: .warning)
        }
        monitor.alert = { [weak self] risk in
            self?.alerts.notify(risk, body: "请在情景模式中查看系统资源。")
        }
    }

    var server: SceneProfile { .server(preferences) }
    var profile: SceneProfile { isEnabled ? server : .work }
    var isEnabled: Bool { since != nil }
    var needsRecovery: Bool { !isEnabled && recovery.pending }
    var canSwitch: Bool { phase == .idle && !needsRecovery && (isEnabled || holdProblem == nil) }

    var summary: ToolSummary {
        if phase != .idle { return .init(.standby, phase.rawValue) }
        if holdProblem != nil { return .init(.needsAttention, holding ? "释放待重试" : "防睡眠异常") }
        if needsRecovery { return .init(.needsAttention, "待恢复设置") }
        if !isEnabled {
            return recovery.problem == nil ? .init(.inactive, "日常工作") : .init(.needsAttention, "开启失败")
        }
        if let risk = monitor.warnings.first { return .init(.needsAttention, risk.title) }
        switch outage.state {
        case .paused(let reason): return .init(.paused, reason.rawValue)
        case .buffer: return .init(.standby, "断电缓冲中")
        case .connected: break
        }
        if recovery.writing { return .init(.standby, "核对接电设置") }
        if recovery.problem != nil || power.lowPower != false { return .init(.needsAttention, "请检查性能设置") }
        if slowPowerEvents { return .init(.needsAttention, "供电监测延迟") }
        if manualProblem != nil || display.status == .failed || display.status == .unknown {
            return .init(.needsAttention, "请检查熄屏")
        }
        if network.wired != true { return .init(.needsAttention, network.wired == nil ? "网线状态未知" : "未接有线网络") }
        if network.wiredAddress == nil { return .init(.needsAttention, "有线待分配 IP") }
        return .init(.active, "模式运行中")
    }

    func start() {
        guard !started, !preview else { return }
        started = true
        recovery.load()
        if recovery.pending { restore(allowPrompt: false) }
        syncObservation()
    }

    func setEnabled(_ enabled: Bool) {
        guard canSwitch, enabled != isEnabled else { return }
        #if DEBUG
            if preview {
                simulate(enabled)
                return
            }
        #endif
        guard started else { return }
        if !enabled {
            restore()
            return
        }
        notice = nil
        policyRead?.cancel()
        phase = .preparing
        transition = Task { [weak self] in
            guard let self else { return }
            defer { phase = .idle }
            guard await recovery.prepare(for: server) else {
                context.record(recovery.problem ?? "未能备份原有设置。", kind: .warning)
                return
            }
            guard started else { return }
            since = environment.now()
            attemptedPowerChange = false
            outage = SceneOutage()
            lastCable = network.wired
            context.record("已进入 MC 服务器模式，原有电源设置已备份。", kind: .setting)
            syncObservation()
            alerts.check(request: true)
            readNetwork()
        }
    }

    func restore(allowPrompt: Bool = true) {
        guard phase == .idle else { return }
        #if DEBUG
            if preview {
                if needsRecovery, let baseline = recovery.receipt?.baseline {
                    recovery.previewInterruption(false)
                    recovery.observe(baseline)
                    power.lowPower = baseline.ac.lowPower
                }
                simulate(false)
                return
            }
        #endif
        guard started else { return }
        phase = .restoring
        deactivate()
        transition = Task { [weak self] in
            guard let self else { return }
            await reconcile(allowPrompt: allowPrompt)
            phase = .idle
            if detail { readSettings() }
        }
    }

    private func reconcile(allowPrompt: Bool) async {
        await applying?.value
        applying = nil
        await recovery.finish(allowPrompt: allowPrompt)
        if let problem = recovery.problem {
            context.record(problem, kind: .warning)
        } else if holdProblem == nil {
            context.record(allowPrompt ? "已恢复日常工作模式，保留其他系统设置。" : "已检查上次中断的情景，确认没有待恢复的更改。", kind: .resumed)
        }
    }

    func keepCurrentSettings() {
        #if DEBUG
            if preview {
                recovery.previewInterruption(false)
                return
            }
        #endif
        guard started, phase == .idle, needsRecovery else { return }
        recovery.clear()
        if !recovery.pending { context.record("已按选择保留当前系统设置，清除待核对记录。", kind: .setting) }
    }

    private func deactivate() {
        since = nil
        policyRead?.cancel()
        buffer?.cancel()
        heartbeat.stop()
        display.configure(minutes: nil)
        alerts.stop()
        releaseHold()
        outage = SceneOutage()
        lastCable = nil
        syncObservation()
    }

    // Only a session that may have changed the AC preference can need a prompt.
    // A previously declined, pending manual recovery is never re-opened on quit.
    var needsInteractiveQuit: Bool {
        guard started, isEnabled || phase == .restoring else { return false }
        return recovery.writing || recovery.receipt?.acLowPower == .changed
    }

    func restoreBeforeUserQuit() async {
        guard needsInteractiveQuit else { return }
        if isEnabled { restore() }
        await transition?.value
    }

    func stop() async {
        guard started else { return }
        started = false
        detail = false
        quick = false
        let wasActive = isEnabled || phase == .preparing
        deactivate()
        let cleanup = Task {
            await transition?.value
            if wasActive && recovery.pending { await reconcile(allowPrompt: true) }
        }
        // The host allows eight seconds for ALL tools. Bound a stuck OS prompt
        // and leave the receipt for next launch so clipboard cleanup can run.
        let limit = Task { [transition, applying] in
            do { try await Task.sleep(for: .seconds(4)) } catch { return }
            applying?.cancel()
            transition?.cancel()
            cleanup.cancel()
        }
        await cleanup.value
        limit.cancel()
        if holdProblem != nil { releaseHold() }
        transition = nil
    }

    func change(_ key: WritableKeyPath<ScenePreferences, Int>, to minutes: Int) {
        guard started || preview else { return }
        var next = preferences
        next[keyPath: key] = minutes
        guard next.validated == next, next != preferences else { return }
        do {
            try context.storage.write(next)
            preferences = next
            notice = nil
            context.record((key == \.displayMinutes ? "自动熄屏" : "断电缓冲") + "已设为 \(minutes) 分钟。", kind: .setting)
            if isEnabled, started { updatePower() }
        } catch {
            notice = "无法保存偏好，仍使用原来的时长。"
            context.record(notice ?? "", kind: .warning)
        }
    }

    func visible(detail: Bool, quick: Bool) {
        guard detail != self.detail || quick != self.quick else { return }
        self.detail = detail
        self.quick = quick
        guard started else { return }
        syncObservation()
        if quick || detail { readNetwork() }
        if detail {
            alerts.check()
            readSettings()
        }
    }

    private func syncObservation() {
        let needed = started && (isEnabled || detail || quick)
        if needed && !observing {
            observing = true
            slowPowerEvents = !environment.events.start { [weak self] event in self?.handle(event) }
        } else if !needed {
            if observing { environment.events.stop() }
            observing = false
            networkRead?.cancel()
            policyRead?.cancel()
            heartbeat.stop()
            slowPowerEvents = false
            sleeping = false
            sessionInactive = false
            displayAsleep = false
        }
        if needed {
            updatePower()
            let seconds = slowPowerEvents ? 10 : 60
            if isEnabled || slowPowerEvents {
                if !heartbeat.running {
                    heartbeat.start(every: .seconds(seconds), immediately: false) { [weak self] in
                        guard let self, !sleeping else { return }
                        updatePower()
                        display.reconcile()
                        readNetwork()
                    }
                }
            } else {
                heartbeat.stop()
            }
        }
        syncMonitor()
    }

    private func syncMonitor(reset: Bool = false) {
        monitor.configure(
            active: isEnabled, visible: detail && !sessionInactive && !displayAsleep,
            suspended: sleeping || !started, reset: reset)
    }

    func refresh(_ reason: RefreshReason) {
        guard started, observing else { return }
        if reason == .wake {
            sleeping = false
            syncMonitor(reset: true)
        }
        updatePower()
        display.reconcile()
        readNetwork()
        if detail || reason == .manual || reason == .wake {
            readSettings()
            alerts.check()
        }
    }

    func handle(_ event: SceneEvent) {
        guard started, observing else { return }
        switch event {
        case .power:
            let previous = power
            updatePower()
            if (detail || recovery.receipt?.acLowPower == .changed)
                && (previous.lowPower != power.lowPower || previous.source != power.source)
            {
                readSettings()
            }
        case .network:
            readNetwork(settle: true)
        case .display(let asleep):
            displayAsleep = asleep
            display.changed(asleep: asleep)
            syncMonitor()
        case .sessionInactive(let inactive):
            sessionInactive = inactive
            updatePower()
            syncMonitor()
        case .sleeping(let value):
            sleeping = value
            updatePower()
            syncMonitor(reset: true)
        case .thermal:
            syncMonitor(reset: true)
        }
    }

    private func readNetwork(settle: Bool = false) {
        networkRead?.cancel()
        networkRead = Task { [weak self, environment] in
            if settle {
                do { try await Task.sleep(for: .milliseconds(550)) } catch { return }
            }
            let next = await environment.network()
            guard let self, !Task.isCancelled, started, observing else { return }
            network = next
            guard isEnabled, let wired = next.wired else { return }
            if lastCable == true && !wired {
                alerts.notify(.cable, body: "请检查拓展坞和网线，工具箱未切换线路。")
            } else if lastCable == false && wired {
                context.record("有线网络已连接。", kind: .resumed)
            }
            lastCable = wired
        }
    }

    private func readSettings() {
        guard started, phase == .idle, !recovery.writing else { return }
        policyRead?.cancel()
        policyRead = Task { [weak self, environment] in
            guard let next = await environment.settings.read(), let self, started,
                !Task.isCancelled, phase == .idle, !recovery.writing
            else { return }
            recovery.observe(next)
        }
    }

    private func updatePower() {
        let old = outage.state
        let previousSource = power.source
        power = environment.power()
        guard isEnabled else { return }
        outage.update(power, profile: profile, now: environment.now())
        let state = outage.state
        var deadline: ContinuousClock.Instant?
        if case .buffer(let until) = state { deadline = until }
        if old != state {
            buffer?.cancel()
            if let deadline {
                buffer = Task { [weak self] in
                    do {
                        try await Task.sleep(until: deadline, tolerance: .milliseconds(50), clock: .continuous)
                    } catch { return }
                    guard let self, started, isEnabled, !Task.isCancelled else { return }
                    updatePower()
                }
            }
        }
        if state.shouldHold && profile.preventIdleSleep {
            let ok = environment.hold.ensure(until: deadline)
            holding = ok
            setHoldProblem(ok ? nil : "无法确认情景的防睡眠断言，正在重试。")
        } else {
            releaseHold()
        }

        if old != state {
            switch state {
            case .connected:
                if previousSource == .battery && old != .paused(.waiting) {
                    context.record("外接电源已恢复，已重新核对防睡眠状态。", kind: .resumed)
                }
            case .buffer:
                if old == .connected {
                    alerts.notify(
                        .power,
                        body: holding
                            ? "开始 \(preferences.graceMinutes) 分钟缓冲。电量低于 20% 时提前结束。" : "未能确认防睡眠保护，请尽快接回电源。")
                }
            case .paused(let reason):
                let action = holdProblem == nil ? "已释放本模块的防睡眠限制。" : "未能释放防睡眠限制，正在重试。"
                let extra = power.globalSleepDisabled == true ? "全局禁睡仍开启。" : ""
                let loss = old == .connected && power.source == .battery ? "外接电源已断开。" : ""
                alerts.notify(.pause, body: loss + reason.rawValue + "，" + action + extra)
            }
        }

        let eligible = holding && state == .connected && !sleeping && !sessionInactive
        display.configure(minutes: eligible ? profile.displayMinutes : nil)
        guard state == .connected, !attemptedPowerChange, profile.normalPowerOnAC else { return }
        attemptedPowerChange = true
        if recovery.receipt?.baseline.ac.lowPower == true {
            policyRead?.cancel()
            applying = Task { [weak self] in
                guard let self, started, isEnabled, power.source == .ac else { return }
                await recovery.applyNormalPower()
                if let message = recovery.problem { context.record(message, kind: .warning) }
                if started && isEnabled { updatePower() }
            }
        }
    }

    private func releaseHold() {
        retry?.cancel()
        guard holding || holdProblem != nil else { return }
        if environment.hold.release() {
            holding = false
            setHoldProblem(nil)
        } else {
            setHoldProblem("未能解除情景防睡眠，正在重试。")
        }
    }

    private func setHoldProblem(_ message: String?) {
        if let message, message != holdProblem { context.record(message, kind: .warning) }
        holdProblem = message
        retry?.cancel()
        guard started, message != nil else { return }
        retry = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(5)) } catch { return }
            guard let self, started, !Task.isCancelled else { return }
            if isEnabled { updatePower() } else { releaseHold() }
        }
    }

    func elapsed() -> String {
        guard let since else { return "未运行" }
        let seconds = max(0, since.duration(to: environment.now()).sceneSeconds)
        return seconds < 60 ? "不足 1 分钟" : DashboardValue.uptime(seconds)
    }

    func remaining() -> Int? {
        guard case .buffer(let end) = outage.state else { return nil }
        return max(0, Int(ceil(environment.now().duration(to: end).sceneSeconds / 60)))
    }

    func turnOffDisplay() {
        guard started || preview else { return }
        manualDisplay()
    }
    func displayFeedback(_ problem: String?) { manualProblem = problem }

    func openSettings(notifications: Bool = false) {
        guard started, !preview else { return }
        let panel =
            notifications ? "com.apple.Notifications-Settings.extension" : "com.apple.Battery-Settings.extension"
        guard let url = URL(string: "x-apple.systempreferences:" + panel), NSWorkspace.shared.open(url) else {
            notice = "请在「系统设置」手动打开" + (notifications ? "通知。" : "电池。")
            return
        }
    }
}

#if DEBUG
    extension SceneTool {
        func loadFixture(_ name: String) {
            guard !started else { return }
            preview = true
            power = ScenePower(
                source: .ac, percent: 80, charge: .idle, lowPower: false, globalSleepDisabled: true)
            network = SceneNetwork(
                outlet: "以太网", wired: true, address: "192.168.10.24", wiredAddress: "192.168.10.24")
            monitor.accept(SceneMetrics(ticks: ProcessorTicks(user: 1, system: 1, idle: 1, nice: 0)))
            monitor.accept(
                SceneMetrics(
                    ticks: ProcessorTicks(user: 13, system: 7, idle: 83, nice: 0),
                    memory: DashboardCapacity(used: 9_341_216_768, total: 17_179_869_184),
                    available: 92_500_000_000, pressure: .normal, thermal: .nominal))
            recovery.observe(
                SceneSettings(
                    ac: .init(sleep: 0, display: 0, lowPower: false),
                    battery: .init(sleep: 1, display: 10, lowPower: false), globalSleepDisabled: true))
            if name == "scenes-recovery" {
                recovery.previewInterruption(true)
                return
            }
            if name.hasPrefix("scenes") { simulate(true) }
            if name == "scenes-outage" {
                power = ScenePower(
                    source: .battery, percent: 49, charge: .discharging, lowPower: false,
                    globalSleepDisabled: true)
                outage.update(power, profile: server, now: .now.advanced(by: .seconds(-135)))
                network = SceneNetwork(outlet: "Wi-Fi", wired: false, address: "192.168.10.35")
            }
            if name == "scenes-error" {
                holding = false
                holdProblem = "无法确认情景的防睡眠断言，正在重试。"
                network = SceneNetwork(outlet: "Wi-Fi", wired: false, address: "192.168.10.35")
            }
        }

        private func simulate(_ enabled: Bool) {
            guard preview else { return }
            since = enabled ? .now.advanced(by: .seconds(-11040)) : nil
            holding = enabled
            holdProblem = nil
            outage = SceneOutage()
            if enabled { outage.update(power, profile: server, now: .now) }
        }
    }
#endif
