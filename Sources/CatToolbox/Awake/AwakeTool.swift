import Foundation
import Observation
import ToolboxKit

@MainActor
@Observable
final class AwakeTool {
    static let info = ToolDescriptor(id: "awake", name: "屏幕管理", symbol: "display")
    let descriptor = AwakeTool.info
    let context: ToolContext
    let lid: LidDisplay
    let remote: RemoteDisplay

    private let power: any DisplayPower
    private let now: () -> Date
    private let instant: () -> ContinuousClock.Instant
    private(set) var session: AwakeSession?
    private(set) var problem: String?
    private(set) var saveFailed = false
    private(set) var lastMinutes: Int
    private(set) var notice: String?
    @ObservationIgnored private var started = false
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private var clockObserver: NSObjectProtocol?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var preview = false
    @ObservationIgnored private var yieldedForScreenOff = false

    private struct Settings: Codable {
        let minutes: Int
    }

    init(
        context: ToolContext, power: any DisplayPower = DisplayAssertion(), lid: LidDisplay? = nil,
        displayMonitor: (any RemoteDisplayWatching)? = nil,
        now: @escaping () -> Date = { .now }, instant: @escaping () -> ContinuousClock.Instant = { .now }
    ) {
        self.context = context
        self.lid = lid ?? LidDisplay(context: context)
        self.remote = RemoteDisplay(context: context, monitor: displayMonitor)
        self.power = power
        self.now = now
        self.instant = instant
        let saved = context.storage.read(Settings.self)?.minutes ?? 30
        lastMinutes = AwakeSchedule.limits.contains(saved) ? saved : 30
    }

    var isEnabled: Bool { session != nil }
    var summary: ToolSummary {
        if let problem { return ToolSummary(.needsAttention, problem) }
        if let session { return ToolSummary(.active, "常亮至 " + session.timeLabel(now: now(), instant: instant())) }
        if lid.problem != nil { return ToolSummary(.needsAttention, "合盖设置需检查") }
        if remote.warning { return ToolSummary(.needsAttention, "UU 镜像需检查") }
        if remote.enabled && remote.status.ready {
            return ToolSummary(.active, remote.status == .mirrored ? "内建屏镜像 UU" : "UU 虚拟主屏")
        }
        if lid.enabled { return ToolSummary(.standby, "接电合盖熄屏") }
        return ToolSummary(.inactive, notice ?? "跟随系统")
    }

    func start() {
        guard !started, !preview else { return }
        started = true
        lid.start()
        remote.start()
        clockObserver = NotificationCenter.default.addObserver(
            forName: .NSSystemClockDidChange, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.refresh(.systemChange) }
        }
    }

    func setEnabled(_ value: Bool) {
        if value { begin(.minutes(lastMinutes)) } else { finish() }
    }

    func begin(_ schedule: AwakeSchedule) {
        guard started || preview, session == nil else { return }
        guard let next = AwakeSession(schedule: schedule, now: now(), instant: instant()) else {
            problem = "请检查常亮时间"
            return
        }
        guard preview || power.acquire(seconds: next.length) else {
            problem = "系统未允许常亮，请重试"
            context.record("未能启用屏幕常亮。", kind: .warning)
            return
        }
        session = next
        lid.timerChanged(active: true)
        problem = nil
        notice = nil
        if case .minutes(let minutes) = schedule, lastMinutes != minutes || saveFailed {
            lastMinutes = minutes
            do {
                try context.storage.write(Settings(minutes: minutes))
                saveFailed = false
            } catch {
                saveFailed = true
                context.record("常亮已生效，但未能保存常用时长。", kind: .warning)
            }
        }
        let label = next.timeLabel(now: now(), instant: instant())
        context.record("已开启屏幕常亮，\(label) 结束。", kind: .setting)
        scheduleExpiry(next)
    }

    func refresh(_ reason: RefreshReason) {
        if reason == .presentation || reason == .wake { lid.refresh() }
        guard let session, started || preview else { return }
        scheduleExpiry(session)
    }

    private func scheduleExpiry(_ active: AwakeSession) {
        generation &+= 1
        timer?.cancel()
        let remaining = active.remaining(at: now(), instant: instant())
        guard remaining > 0 else {
            end(.expired)
            return
        }
        let token = generation
        timer = Task { [weak self] in
            do {
                try await Task.sleep(for: .seconds(remaining), tolerance: .milliseconds(50), clock: .continuous)
            } catch { return }
            guard let self, self.generation == token, !Task.isCancelled else { return }
            self.refresh(.manual)
        }
    }

    func finish() { end(.manual) }

    /// A manual screen-off takes precedence without resetting the original deadline.
    func yieldForScreenOff() -> Bool {
        guard session != nil, !yieldedForScreenOff else { return true }
        guard preview || power.release() else { return false }
        yieldedForScreenOff = true
        return true
    }

    func resumeAfterScreenOff() {
        guard yieldedForScreenOff, let session else { return }
        let remaining = session.remaining(at: now(), instant: instant())
        guard remaining > 0 else { return end(.expired) }
        guard preview || power.acquire(seconds: remaining) else { return end(.restoreFailed) }
        yieldedForScreenOff = false
        scheduleExpiry(session)
    }

    private enum Finish { case expired, manual, quit, restoreFailed }
    private func end(_ why: Finish) {
        guard session != nil else { return }
        guard preview || yieldedForScreenOff || power.release() else {
            problem = "未能释放常亮，请重试结束"
            context.record("未能释放常亮请求，系统仍有限时保护。", kind: .warning)
            return
        }
        generation &+= 1
        timer?.cancel()
        timer = nil
        yieldedForScreenOff = false
        session = nil
        lid.timerChanged(active: false)
        problem = why == .restoreFailed ? "未能恢复屏幕常亮，请重新开启" : nil
        notice = why == .expired ? "计时已结束" : nil
        let message =
            switch why {
            case .expired: "屏幕常亮已到期。"
            case .manual: "已提前结束屏幕常亮。"
            case .quit: "已在退出时结束屏幕常亮。"
            case .restoreFailed: "未能恢复屏幕常亮，已结束本次计时。"
            }
        context.record(message, kind: why == .restoreFailed ? .warning : .info)
    }

    func stop() async {
        started = false
        remote.stop()
        lid.stop()
        if let clockObserver { NotificationCenter.default.removeObserver(clockObserver) }
        clockObserver = nil
        timer?.cancel()
        timer = nil
        end(.quit)
    }

    #if DEBUG
        @ObservationIgnored private(set) var showClockFixture = false

        func loadFixture(_ fixture: String) {
            guard !started, session == nil else { return }
            preview = true
            lid.loadFixture(fixture == "lid")
            remote.loadFixture(fixture)
            showClockFixture = fixture == "clock"
            if fixture == "awake" { begin(.minutes(60)) }
        }
    #endif
}
