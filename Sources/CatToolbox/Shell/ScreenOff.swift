import CoreGraphics
import Foundation
import IOKit.pwr_mgt

@MainActor protocol SystemSleepHold: AnyObject {
    func acquire() -> Bool
    func release() -> Bool
}

/// Unlike the timed display assertion, this lets all displays go dark. The OS
/// also releases the assertion if the owning process exits unexpectedly.
@MainActor
final class IdleSleepAssertion: SystemSleepHold {
    static let name = "CatToolbox.ScreenOff"
    private var handle: IOPMAssertionID?
    private let reason: String
    private let timeout: TimeInterval?

    init(name: String = IdleSleepAssertion.name, timeout: TimeInterval? = nil) {
        reason = name
        self.timeout = timeout
    }

    var verified: Bool {
        guard let handle, let details = IOPMAssertionCopyProperties(handle)?.takeRetainedValue() as? [String: Any]
        else { return false }
        return (details["AssertLevel"] as? NSNumber)?.intValue == kIOPMAssertionLevelOn
            && details["AssertName"] as? String == reason
    }

    func acquire() -> Bool {
        guard handle == nil else { return false }
        var id = IOPMAssertionID(0)
        let status: IOReturn
        if let timeout {
            guard timeout.isFinite, timeout > 0 else { return false }
            status = IOPMAssertionCreateWithDescription(
                kIOPMAssertPreventUserIdleSystemSleep as CFString, reason as CFString, nil, nil, nil,
                timeout.rounded(.up), kIOPMAssertionTimeoutActionTurnOff as CFString, &id)
        } else {
            status = IOPMAssertionCreateWithName(
                kIOPMAssertPreventUserIdleSystemSleep as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn),
                reason as CFString, &id)
        }
        guard status == kIOReturnSuccess, id != 0 else { return false }
        handle = id
        return true
    }

    func release() -> Bool {
        guard let id = handle else { return true }
        guard IOPMAssertionRelease(id) == kIOReturnSuccess else { return false }
        handle = nil
        return true
    }

    deinit {
        if let id = handle { IOPMAssertionRelease(id) }
    }
}

/// One capability shared by the menu and sidebar, independent of whether
/// the timed display tool is pinned. No work runs before an explicit click.
@MainActor
final class ScreenOff {
    enum State { case idle, requesting, asleep, releasing }
    private(set) var state: State = .idle

    private let awake: AwakeTool?
    private let hold: any SystemSleepHold
    private let send: () -> Bool
    private let isAsleep: () -> Bool?
    private let feedback: (String?) -> Void
    private let confirmationDelay: Duration
    private let checkInterval: Duration
    private var check: Task<Void, Never>?
    private var ownsHold = false

    init(
        awake: AwakeTool?, hold: any SystemSleepHold = IdleSleepAssertion(),
        send: @escaping () -> Bool = DisplaySleepRequest.send,
        isAsleep: @escaping () -> Bool? = {
            let display = CGMainDisplayID()
            guard display != kCGNullDirectDisplay, CGDisplayIsOnline(display) != 0 else { return nil }
            return CGDisplayIsAsleep(display) != 0
        },
        confirmationDelay: Duration = .seconds(3), checkInterval: Duration = .seconds(30),
        feedback: @escaping (String?) -> Void
    ) {
        self.awake = awake
        self.hold = hold
        self.send = send
        self.isAsleep = isAsleep
        self.feedback = feedback
        self.confirmationDelay = confirmationDelay
        self.checkInterval = checkInterval
    }

    func request(keepAwake: Bool = true) {
        guard state == .idle else { return }
        feedback(nil)
        guard !keepAwake || hold.acquire() else {
            feedback("未能防止电脑闲置睡眠，已取消熄屏。")
            return
        }
        ownsHold = keepAwake
        state = .requesting
        guard awake?.yieldForScreenOff() != false else {
            finish(problem: "未能暂停屏幕常亮，已取消熄屏。")
            return
        }
        guard send() else {
            finish(problem: "系统未能执行熄屏，请重试。")
            return
        }
        if state == .requesting { scheduleCheck(after: confirmationDelay) }
    }

    func displayChanged(asleep: Bool) {
        guard state == .requesting || state == .asleep else { return }
        guard asleep else { return finish() }
        state = .asleep
        scheduleCheck(after: checkInterval)
    }

    func stop(quitting: Bool = false) {
        finish(quitting: quitting)
    }

    private func finish(problem: String? = nil, quitting: Bool = false) {
        guard state != .idle else { return }
        check?.cancel()
        check = nil
        if !quitting, state != .releasing { awake?.resumeAfterScreenOff() }
        if let problem { feedback(problem) }
        if !ownsHold || hold.release() {
            ownsHold = false
            if state == .releasing { feedback(nil) }
            state = .idle
        } else {
            if state != .releasing { feedback("未能解除防闲置睡眠，正在重试。") }
            state = .releasing
            if !quitting { scheduleCheck(after: .seconds(2)) }
        }
    }

    /// Notifications are the primary path. Verify an unconfirmed request and
    /// recover from a missed wake without sampling anything during normal use.
    private func scheduleCheck(after duration: Duration) {
        check?.cancel()
        check = Task { [weak self] in
            do { try await Task.sleep(for: duration) } catch { return }
            guard let self, !Task.isCancelled else { return }
            switch state {
            case .requesting:
                if isAsleep() == true {
                    displayChanged(asleep: true)
                } else {
                    finish(problem: "未确认屏幕已熄灭，请重试。")
                }
            case .asleep:
                if isAsleep() == false { finish() } else { scheduleCheck(after: checkInterval) }
            case .releasing:
                finish()
            case .idle:
                break
            }
        }
    }
}
