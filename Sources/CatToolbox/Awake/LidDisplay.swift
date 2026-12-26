import Foundation
import Observation
import ToolboxKit

/// The tool only requests display idle. The user's existing power policy must
/// already keep the computer awake. An unknown input always blocks the request.
struct LidSnapshot: Equatable, Sendable {
    var closed: Bool?
    var ac: Bool
    var sleepDisabled: Bool
    var onlyInternal: Bool
    var displayAsleep: Bool?

    var ready: Bool {
        closed == true && ac && sleepDisabled && onlyInternal && displayAsleep == false
    }

    var note: String {
        if closed == nil { return "未检测到笔记本上盖" }
        if !ac { return "等待接通电源" }
        if !onlyInternal { return "仅在单独使用内建屏幕时生效" }
        if !sleepDisabled { return "尚未确认接电防休眠，已暂停熄屏" }
        if displayAsleep == nil { return "无法确认显示器状态" }
        if displayAsleep == true { return "屏幕已休眠" }
        return closed == true ? "等待下次合盖" : "已就绪，等待合盖"
    }
}

@MainActor
protocol LidDriver: AnyObject {
    func start(_ event: @escaping @MainActor (LidEvent) -> Void) -> Bool
    func stop()
    func snapshot() -> LidSnapshot
    func remoteIdle() async -> Bool
    func requestDisplaySleep() -> Bool
}

enum LidEvent {
    case lid(Bool)
    case power, suspend, resume, display, displaySlept
}

@MainActor @Observable
final class LidDisplay {
    private struct Options: Codable { let enabled: Bool }
    private let context: ToolContext
    private let store: SettingsStore
    private let driver: any LidDriver
    private let debounce: Duration
    private let verification: Duration
    @ObservationIgnored private var pending: Task<Void, Never>?
    private var lastClosed: Bool?
    @ObservationIgnored private var verifying = false
    @ObservationIgnored private var watching = false
    @ObservationIgnored private var suspended = false
    @ObservationIgnored private var preview = false
    @ObservationIgnored private var running = false
    @ObservationIgnored private var activeTimer = false
    @ObservationIgnored private var generation = 0
    private(set) var enabled: Bool
    private(set) var status: String?
    private(set) var problem: String?
    // One in-memory result, so the user can check after reopening the lid.
    private var lastResult: String?
    var detail: String? {
        if let problem { return problem }
        guard let status, lastClosed == false, let lastResult else { return status }
        return status + " · " + lastResult
    }

    init(
        context: ToolContext, driver: any LidDriver = SystemLidDriver(),
        debounce: Duration = .seconds(2), verification: Duration = .seconds(1)
    ) {
        self.context = context
        self.driver = driver
        self.debounce = debounce
        self.verification = verification
        store = SettingsStore(file: context.directory.appendingPathComponent("lid.json"))
        enabled = store.read(Options.self)?.enabled == true
    }

    func start() {
        guard !running, !preview else { return }
        running = true
        if enabled { listen() }
    }

    func setEnabled(_ value: Bool) {
        guard running || preview, value != enabled else { return }
        if !value { detach() }
        problem = nil
        do {
            if !preview { try store.write(Options(enabled: value)) }
        } catch {
            if !value { enabled = false }
            problem = value ? "未能保存设置，合盖熄屏未开启。" : "本次已关闭，但未能保存。重启后请检查开关。"
            return
        }
        enabled = value
        if value {
            if preview { refresh() } else { listen() }
        }
        context.record(value ? "已开启接电合盖熄屏。" : "已关闭接电合盖熄屏。", kind: .setting)
    }

    func timerChanged(active: Bool) {
        activeTimer = active
        if active { cancel() }
        refresh()
    }

    private func listen() {
        guard !watching else { return }
        watching = driver.start { [weak self] event in self?.receive(event) }
        guard watching else {
            problem = "未能监听合盖，当前不会熄屏。可关闭后重新开启。"
            return
        }
        // Opening the tool, logging in or turning on the option with the lid
        // already shut is never interpreted as a new close.
        lastClosed = driver.snapshot().closed
        refresh()
    }

    func refresh() {
        if preview {
            if enabled { status = activeTimer ? "本次常亮结束后生效" : "已就绪，等待合盖" }
            return
        }
        guard watching else { return }
        let current = driver.snapshot()
        if verifying && current.displayAsleep == true { confirmSleep() }
        if !current.ready { cancel() }
        if pending != nil, current.ready { return }
        status = activeTimer ? "本次常亮结束后生效" : current.note
    }

    private func receive(_ event: LidEvent) {
        guard watching, enabled, running else { return }
        switch event {
        case .suspend:
            suspended = true
            cancel()
        case .resume:
            suspended = false
            lastClosed = driver.snapshot().closed
            cancel()
            refresh()
        case .power, .display:
            refresh()
        case .displaySlept:
            if verifying { confirmSleep() }
            cancel()
            status = "屏幕已休眠"
        case .lid(let closed):
            let previous = lastClosed
            lastClosed = closed
            guard closed != previous else { return }
            cancel()
            refresh()
            guard previous == false, closed else { return }
            lastResult = nil
            guard canSleep else {
                let state = driver.snapshot()
                if activeTimer {
                    lastResult = "上次因定时常亮跳过"
                } else if !state.ac {
                    lastResult = "上次未接电，已跳过"
                } else if !state.onlyInternal {
                    lastResult = "上次未单独使用内屏，已跳过"
                } else if !state.sleepDisabled {
                    lastResult = "上次未确认防休眠，已跳过"
                } else if state.displayAsleep == true {
                    lastResult = "上次屏幕已休眠"
                } else {
                    lastResult = "上次状态不明，已跳过"
                }
                return
            }
            schedule()
        }
    }

    private var canSleep: Bool {
        watching && running && enabled && !suspended && !activeTimer
            && lastClosed == true && driver.snapshot().ready
    }

    private func schedule() {
        let token = generation
        status = "即将熄屏"
        pending = Task { [weak self, debounce, driver] in
            defer {
                if let self, self.generation == token {
                    self.pending = nil
                    self.verifying = false
                }
            }
            do { try await Task.sleep(for: debounce, clock: .continuous) } catch { return }
            guard self?.generation == token, !Task.isCancelled else { return }
            guard self?.canSleep == true else {
                self?.refresh()
                return
            }
            let idle = await driver.remoteIdle()
            // The CLI probe may race reopening the lid, unplugging, user
            // switching or connecting a display. Re-read all gates at launch.
            guard let self, !Task.isCancelled, generation == token else { return }
            guard canSleep else {
                refresh()
                return
            }
            guard idle else {
                status = "远控中或状态未知，已跳过"
                lastResult = "上次因远控或状态未知跳过"
                return
            }
            verifying = true
            status = "正在确认熄屏"
            lastResult = "上次未确认熄屏"
            guard driver.requestDisplaySleep() else {
                lastResult = "上次未能请求熄屏"
                report("未能请求熄屏，本次不再重试。")
                return
            }
            do { try await Task.sleep(for: verification, clock: .continuous) } catch { return }
            guard !Task.isCancelled, generation == token else { return }
            let reading = driver.snapshot()
            if reading.displayAsleep == true {
                confirmSleep()
            } else if reading.ready {
                report("暂未确认屏幕已休眠，本次不再重试。")
            } else {
                refresh()
            }
        }
    }

    private func confirmSleep() {
        lastResult = "上次合盖已确认熄屏"
        status = "屏幕已休眠"
    }

    private func report(_ message: String) {
        status = message
        context.record(message, kind: .warning)
    }

    private func cancel() {
        generation &+= 1
        verifying = false
        pending?.cancel()
        pending = nil
    }

    private func detach() {
        cancel()
        if watching { driver.stop() }
        watching = false
        suspended = false
        lastClosed = nil
        status = nil
        lastResult = nil
    }

    func stop() {
        running = false
        detach()
    }

    #if DEBUG
        func loadFixture(_ on: Bool) {
            guard !running else { return }
            preview = true
            enabled = on
            status = on ? "已就绪，等待合盖" : nil
        }
    #endif
}
