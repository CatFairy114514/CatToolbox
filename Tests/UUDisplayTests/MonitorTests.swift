import AppKit
import Testing

@testable import UUDisplay

@MainActor
private final class DisplayRig: DisplayDriver {
    var reading = DisplayDecision.report(.idle)
    var result = DisplayApplyResult.submitted
    var states: [UUDisplayStatus] = []
    var plans: [DisplayPlan] = []
    var reads = 0
    var instant = ContinuousClock.now
    lazy var monitor = UUDisplayMonitor(driver: self, now: { self.instant })

    func inspect() -> DisplayDecision {
        reads += 1
        return reading
    }

    func apply(_ plan: DisplayPlan) -> DisplayApplyResult {
        plans.append(plan)
        return result
    }

    func start() { monitor.start { [weak self] in self?.states.append($0) } }
    func tick(_ reading: DisplayDecision, seconds: Int = 3) {
        self.reading = reading
        instant += .seconds(seconds)
        monitor.check()
    }

    func adjust(_ id: UInt32 = 3, panel: UInt32? = 1) -> DisplayDecision {
        .configure(
            DisplayPlan(
                uu: id, panel: panel, detachUU: false, promote: true, mirrorPanel: panel != nil, changeMode: true)
        )
    }
}

@MainActor
struct MonitorTests {
    @Test func startupAlreadyControlledLatePanelAndRepeatedChecks() {
        let rig = DisplayRig()
        defer { rig.monitor.stop() }
        rig.reading = .report(.primary)
        rig.start()
        rig.start()
        #expect(rig.reads == 1)
        rig.tick(.report(.primary))
        #expect(rig.plans.isEmpty && rig.states == [.primary])
        rig.tick(rig.adjust())
        #expect(rig.plans.isEmpty)
        rig.tick(rig.adjust())
        #expect(rig.plans.count == 1 && rig.plans.first?.panel == 1)
        #expect(rig.states.last == .settling)
        rig.tick(.report(.mirrored))
        for _ in 0..<10 { rig.tick(.report(.mirrored)) }
        #expect(rig.plans.count == 1 && rig.states == [.primary, .settling, .mirrored])
    }

    @Test func obsoleteDisplayAndEndedSessionAreNeverApplied() {
        let rig = DisplayRig()
        defer { rig.monitor.stop() }
        rig.start()
        rig.tick(.report(.waiting))
        rig.tick(rig.adjust())
        rig.tick(.report(.idle))
        rig.tick(rig.adjust())
        rig.tick(.report(.unknown))
        rig.tick(rig.adjust(99))
        rig.tick(rig.adjust(200, panel: nil))
        #expect(rig.plans.isEmpty)
        rig.tick(rig.adjust(200, panel: nil))
        #expect(rig.plans.map(\.uu) == [200])
        #expect(rig.plans.first?.panel == nil)
        rig.tick(.report(.primary))
        #expect(rig.states.last == .primary)
    }

    @Test func stopAndOverlappingSleepOrInactiveSessionCancelWork() {
        let rig = DisplayRig()
        rig.reading = rig.adjust()
        rig.start()
        rig.monitor.receive(NSWorkspace.willSleepNotification)
        rig.monitor.receive(NSWorkspace.sessionDidResignActiveNotification)
        rig.monitor.receive(NSWorkspace.didWakeNotification)
        rig.tick(rig.adjust())
        rig.tick(rig.adjust())
        #expect(rig.plans.isEmpty && rig.reads == 1 && rig.states.last == .suspended)
        rig.monitor.receive(NSWorkspace.sessionDidBecomeActiveNotification)
        rig.tick(rig.adjust())
        #expect(rig.plans.isEmpty)
        rig.monitor.stop()
        rig.monitor.receive(NSApplication.didChangeScreenParametersNotification)
        rig.tick(rig.adjust())
        #expect(rig.plans.isEmpty && rig.reads == 2)
    }

    @Test func failureAndUnconfirmedSuccessAreBothBounded() {
        for result in [DisplayApplyResult.failed, .submitted] {
            let rig = DisplayRig()
            defer { rig.monitor.stop() }
            rig.result = result
            rig.start()
            for _ in 0..<30 {
                rig.monitor.receive(NSApplication.didChangeScreenParametersNotification)
                rig.tick(rig.adjust())
                rig.tick(rig.adjust())
            }
            #expect(rig.plans.count == 3 && rig.states.last == .failed)
            rig.tick(.report(.idle))
            rig.tick(rig.adjust(61))
            rig.tick(rig.adjust(61))
            #expect(rig.plans.last?.uu == 61 && rig.plans.count == 4)
        }
    }

    @Test func staleConfigurationNeedsTwoNewSamplesAndUnsupportedModeNeverReportsSuccess() {
        let rig = DisplayRig()
        defer { rig.monitor.stop() }
        rig.result = .stale
        rig.start()
        rig.tick(rig.adjust())
        rig.tick(rig.adjust())
        rig.tick(rig.adjust())
        #expect(rig.plans.count == 1 && rig.states.last == .settling)
        rig.result = .unsupported
        rig.tick(rig.adjust())
        #expect(rig.states.last == .unsupported)
        rig.tick(.report(.idle))
        #expect(rig.states.allSatisfy { !$0.ready })
    }

    @Test func changingUserOrClosingDuringRealDebounceCancelsPendingWork() async throws {
        let rig = DisplayRig()
        rig.reading = rig.adjust()
        rig.start()
        rig.monitor.stop()
        try await Task.sleep(for: .milliseconds(850))
        #expect(rig.reads == 1 && rig.plans.isEmpty)
        rig.start()
        defer { rig.monitor.stop() }
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while rig.plans.isEmpty && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(50)) }
        #expect(rig.plans.count == 1)
    }
}
