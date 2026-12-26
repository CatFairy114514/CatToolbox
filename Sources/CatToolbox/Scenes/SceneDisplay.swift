import AppKit
import ClipboardCore
import IOKit.pwr_mgt
import Observation

@MainActor protocol SceneHolding: AnyObject {
    func ensure(until: ContinuousClock.Instant?) -> Bool
    func release() -> Bool
}

@MainActor final class SceneHold: SceneHolding {
    static let name = "CatToolbox.Scenes.MC"
    private var current: IdleSleepAssertion?
    private var deadline: ContinuousClock.Instant?

    func ensure(until: ContinuousClock.Instant?) -> Bool {
        if let current, deadline == until, current.verified { return true }
        // Acquire the timed replacement first to avoid a sleep gap during unplug.
        let next = IdleSleepAssertion(
            name: Self.name, timeout: until.map { ContinuousClock.now.duration(to: $0).sceneSeconds })
        guard next.acquire(), next.verified else {
            _ = next.release()
            _ = release()
            return false
        }
        guard release() else {
            _ = next.release()
            return false
        }
        deadline = until
        current = next
        return true
    }

    func release() -> Bool {
        guard current?.release() != false else { return false }
        current = nil
        deadline = nil
        return true
    }
}

struct SceneDisplayReading: Sendable {
    var idle: Double?
    var asleep: Bool?
    var lidClosed: Bool?
    var prevented: Bool?
    var onAC: Bool

    static func system() -> Self {
        let display = CGMainDisplayID()
        let asleep =
            display == kCGNullDirectDisplay || CGDisplayIsOnline(display) == 0
            ? nil : CGDisplayIsAsleep(display) != 0
        let idle = CGEventType(rawValue: UInt32.max).map {
            CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0)
        }
        var raw: Unmanaged<CFDictionary>?
        var prevented: Bool?
        if IOPMCopyAssertionsStatus(&raw) == kIOReturnSuccess,
            let table = raw?.takeRetainedValue() as? [String: NSNumber],
            let value = table["PreventUserIdleDisplaySleep"]
        {
            prevented = value.boolValue || table["InternalPreventDisplaySleep"]?.boolValue == true
        }
        return Self(
            idle: idle, asleep: asleep, lidClosed: SceneSensors.rootFlag(kAppleClamshellStateKey),
            prevented: prevented, onAC: SceneSensors.power().source == .ac)
    }
}

@MainActor struct SceneDisplayIO {
    var read: () -> SceneDisplayReading = SceneDisplayReading.system
    var remoteSafe: () async -> Bool = {
        func running() -> Bool {
            !NSRunningApplication.runningApplications(withBundleIdentifier: "com.netease.uuremote").isEmpty
        }
        let initial = running()
        let safe = await RemoteState.safeToDim(uu: initial ? .running : .stopped)
        return safe && initial == running()
    }
    var send: () -> Bool = DisplaySleepRequest.send
    var wait: (Double) async throws -> Void = { delay in
        try await Task.sleep(for: .seconds(delay), tolerance: .milliseconds(200))
    }
}

/// A single deadline, then a fresh guard against IO activity and display assertions.
/// No event taps, fake input or changes to screensaver, lock or display preferences.
@MainActor @Observable final class SceneDisplay {
    enum Status: String {
        case off = "跟随系统"
        case armed = "等待空闲"
        case veto = "其他应用正在保持常亮"
        case remote = "远控中或状态未知，已暂缓"
        case closed = "合盖期间暂停"
        case unknown = "无法核实空闲或防熄屏状态"
        case requesting = "正在请求熄屏"
        case asleep = "屏幕已休眠"
        case failed = "未确认熄屏，请检查后重试"
    }
    private(set) var status: Status = .off
    private let io: SceneDisplayIO
    private let now: () -> ContinuousClock.Instant
    private let report: () -> Void
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var interval: TimeInterval?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var failedAt: ContinuousClock.Instant?

    init(io: SceneDisplayIO, now: @escaping () -> ContinuousClock.Instant, report: @escaping () -> Void) {
        self.io = io
        self.now = now
        self.report = report
    }

    func configure(minutes: Int?, reset: Bool = false) {
        let next = minutes.map { Double($0 * 60) }
        guard reset || interval != next else { return }
        invalidate()
        interval = next
        failedAt = nil
        guard let next else {
            status = .off
            return
        }
        if io.read().asleep == true {
            status = .asleep
            return
        }
        status = .armed
        schedule(next)
    }

    func changed(asleep: Bool) {
        guard let interval else { return }
        invalidate()
        failedAt = nil
        status = asleep ? .asleep : .armed
        if !asleep { schedule(interval) }
    }

    private func invalidate() {
        task?.cancel()
        task = nil
        generation &+= 1
    }

    private func schedule(_ seconds: Double, confirming: Bool = false) {
        let ticket = generation
        task = Task { [weak self, io] in
            do { try await io.wait(seconds) } catch { return }
            guard let self, ticket == generation, !Task.isCancelled else { return }
            // The deadline has fired. Invalidating the old timer inside checkIdle
            // must not cancel the task that performs the remote-control preflight.
            task = nil
            if confirming { confirm() } else { await checkIdle() }
        }
    }

    /// Only called by a deadline or an isolated test. Re-evaluate every veto
    /// after the async UU probe so a late result cannot blank an active screen.
    func checkIdle() async {
        guard let interval, status != .asleep, status != .requesting else { return }
        invalidate()
        let ticket = generation
        guard eligible(io.read(), interval) else { return }
        let safe = await io.remoteSafe()
        guard generation == ticket, !Task.isCancelled else { return }
        guard safe else {
            status = .remote
            schedule(30)
            return
        }
        guard eligible(io.read(), interval) else { return }
        status = .requesting
        guard io.send() else {
            fail()
            return
        }
        if status == .requesting { schedule(3, confirming: true) }
    }

    private func eligible(_ reading: SceneDisplayReading, _ interval: Double) -> Bool {
        if reading.asleep == true {
            status = .asleep
            return false
        }
        guard reading.onAC, reading.asleep == false, let closed = reading.lidClosed,
            let idle = reading.idle, idle.isFinite, idle >= 0, let prevented = reading.prevented
        else {
            status = .unknown
            schedule(30)
            return false
        }
        if let failedAt, idle >= failedAt.duration(to: now()).sceneSeconds {
            status = .failed
            schedule(30)
            return false
        }
        failedAt = nil
        if idle < interval {
            status = .armed
            schedule(max(1, interval - idle))
            return false
        }
        if closed {
            status = .closed
            schedule(30)
            return false
        }
        if prevented {
            status = .veto
            schedule(20)
            return false
        }
        return true
    }

    func confirm() {
        guard status == .requesting else { return }
        if io.read().asleep == true { changed(asleep: true) } else { fail() }
    }

    private func fail() {
        status = .failed
        failedAt = now()
        report()
        schedule(30)
    }

    /// Fallback for missed display notifications while another session was active.
    func reconcile() {
        guard interval != nil else { return }
        if let asleep = io.read().asleep, asleep != (status == .asleep) { changed(asleep: asleep) }
    }

    deinit { task?.cancel() }
}
