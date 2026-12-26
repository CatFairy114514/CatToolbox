import AppKit

/// No CLI invocation or capture. A display change prompts a fresh check, and
/// the low-frequency check also catches sessions that reuse an existing display.
@MainActor
package final class UUDisplayMonitor {
    package typealias Update = @MainActor (UUDisplayStatus) -> Void
    private let driver: any DisplayDriver
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var task: Task<Void, Never>?
    private var update: Update?
    private var previous: UUDisplayStatus?
    private var candidate: DisplayPlan?
    private var lastTarget: UInt32?
    private var attempts = 0
    private var stableSince: ContinuousClock.Instant?
    private var suspended = Set<Notification.Name>()
    private var lastAttempt: ContinuousClock.Instant?
    private let now: () -> ContinuousClock.Instant

    package convenience init(canRun: @escaping @MainActor () -> Bool = { true }) {
        self.init(driver: SystemDisplays(canRun: canRun))
    }

    init(driver: any DisplayDriver, now: @escaping () -> ContinuousClock.Instant = { .now }) {
        self.driver = driver
        self.now = now
    }

    package static func diagnostic() -> String { SystemDisplays.diagnostic() }

    private static let pairs = [
        NSWorkspace.willSleepNotification: NSWorkspace.didWakeNotification,
        NSWorkspace.screensDidSleepNotification: NSWorkspace.screensDidWakeNotification,
        NSWorkspace.sessionDidResignActiveNotification: NSWorkspace.sessionDidBecomeActiveNotification,
    ]

    package func start(_ update: @escaping Update) {
        guard self.update == nil else { return }
        self.update = update
        let screen = NSApplication.didChangeScreenParametersNotification
        for name in Array(Self.pairs.keys) + Array(Self.pairs.values) + [screen] {
            let center = name == screen ? NotificationCenter.default : NSWorkspace.shared.notificationCenter
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.receive(name) }
            }
            observers.append((center, token))
        }
        check()
    }

    func receive(_ name: Notification.Name) {
        guard update != nil else { return }
        if let resume = Self.pairs[name] { suspended.insert(resume) }
        suspended.remove(name)
        candidate = nil
        if suspended.isEmpty {
            schedule(.milliseconds(350))
        } else {
            task?.cancel()
            publish(.suspended)
        }
    }

    private func schedule(_ delay: Duration) {
        task?.cancel()
        task = Task { [weak self] in
            do { try await Task.sleep(for: delay, tolerance: .milliseconds(100)) } catch { return }
            if !Task.isCancelled { self?.check() }
        }
    }

    private func publish(_ status: UUDisplayStatus) {
        if previous != status {
            previous = status
            update?(status)
        }
    }

    func check() {
        guard update != nil, suspended.isEmpty else { return }
        var delay = Duration.seconds(3)
        let current = now()
        let status: UUDisplayStatus
        switch driver.inspect() {
        case .report(let result):
            candidate = nil
            if result.ready {
                if stableSince == nil { stableSince = current }
            } else {
                stableSince = nil
            }
            if result == .idle || stableSince.map({ current - $0 >= .seconds(15) }) == true {
                attempts = 0
                lastAttempt = nil
            }
            status = result
        case .configure(let plan):
            stableSince = nil
            if plan.uu != lastTarget {
                lastTarget = plan.uu
                attempts = 0
                lastAttempt = nil
            }
            if attempts >= 3 {
                status = .failed
            } else if candidate != plan || lastAttempt.map({ current - $0 < .seconds(2) }) == true {
                // Require two matching observations before each write. Never
                // reconfigure synchronously from a display notification.
                candidate = plan
                delay = .milliseconds(650)
                status = .settling
            } else {
                switch driver.apply(plan) {
                case .unsupported:
                    status = .unsupported
                case .stale:
                    candidate = nil
                    status = .settling
                    delay = .milliseconds(650)
                case .submitted, .failed:
                    attempts += 1
                    lastAttempt = current
                    candidate = nil
                    delay = .seconds(1)
                    status = .settling
                }
            }
        }
        publish(status)
        if update != nil { schedule(delay) }
    }

    package func stop() {
        update = nil
        task?.cancel()
        task = nil
        for (center, token) in observers { center.removeObserver(token) }
        observers.removeAll()
        suspended.removeAll()
        previous = nil
        candidate = nil
        lastTarget = nil
        attempts = 0
        lastAttempt = nil
        stableSince = nil
    }

    isolated deinit { stop() }
}
