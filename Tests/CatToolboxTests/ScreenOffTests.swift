import Foundation
import Testing
import ToolboxKit

@testable import CatToolbox

@MainActor private final class FakeSleepHold: SystemSleepHold {
    var active = false
    var available = true
    var releasable = true
    var acquisitions = 0
    var releases = 0

    func acquire() -> Bool {
        acquisitions += 1
        guard available, !active else { return false }
        active = true
        return true
    }

    func release() -> Bool {
        releases += 1
        if releasable { active = false }
        return releasable
    }
}

@MainActor private final class ScreenOffRig: DisplayPower {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let hold = FakeSleepHold()
    var ticks = ContinuousClock.now
    var durations = [TimeInterval]()
    var displayActive = false
    var canResume = true
    var canYield = true
    var requests = 0
    var canSend = true
    var asleep: Bool?
    var warnings = [String]()
    var problem: String?

    func acquire(seconds: TimeInterval) -> Bool {
        durations.append(seconds)
        if canResume { displayActive = true }
        return canResume
    }
    func release() -> Bool {
        if canYield { displayActive = false }
        return canYield
    }

    func make(
        delay: Duration = .seconds(5), interval: Duration = .seconds(30)
    ) -> (AwakeTool, ScreenOff) {
        let tool = AwakeTool(
            context: ToolContext(
                descriptor: AwakeTool.info, root: root, journal: ActivityJournal(directory: root),
                present: { _ in }),
            power: self, instant: { self.ticks })
        tool.start()
        let action = ScreenOff(
            awake: tool, hold: hold,
            send: {
                #expect(self.hold.active && !self.displayActive)
                self.requests += 1
                return self.canSend
            },
            isAsleep: { self.asleep }, confirmationDelay: delay, checkInterval: interval,
            feedback: {
                self.problem = $0
                if let warning = $0 { self.warnings.append(warning) }
            })
        return (tool, action)
    }

    func cleanup() { try? FileManager.default.removeItem(at: root) }
}

@MainActor struct ScreenOffTests {
    @Test func onlyRequestsDisplaySleepWithoutChangingPreferences() {
        let command = DisplaySleepRequest.makeCommand()
        #expect(!command.isRunning)
        #expect(command.executableURL?.path == "/usr/bin/pmset")
        #expect(command.arguments == ["displaysleepnow"])
    }

    @Test func onlyAnExplicitClickCanStartAHold() async {
        let f = ScreenOffRig()
        defer { f.cleanup() }
        let (tool, off) = f.make()
        off.displayChanged(asleep: true)
        off.displayChanged(asleep: false)
        #expect(off.state == .idle && !f.hold.active && f.requests == 0)
        off.request()
        off.request()
        #expect(f.hold.active && f.requests == 1 && f.hold.acquisitions == 1 && off.state == .requesting)
        off.displayChanged(asleep: true)
        off.request()
        #expect(off.state == .asleep && f.hold.active && f.requests == 1)
        off.displayChanged(asleep: false)
        off.displayChanged(asleep: false)
        #expect(off.state == .idle && !f.hold.active && f.hold.releases == 1)
        #expect(!tool.isEnabled && !tool.lid.enabled && f.durations.isEmpty && f.warnings.isEmpty)
        await tool.stop()
    }

    @Test func wakeRestoresOnlyTheUnelapsedPortion() async {
        let f = ScreenOffRig()
        defer { f.cleanup() }
        let (tool, off) = f.make()
        tool.begin(.minutes(3))
        let initial = tool.session
        off.request()
        off.displayChanged(asleep: true)
        f.ticks = f.ticks.advanced(by: .seconds(71))
        #expect(!f.displayActive && f.hold.active && tool.session == initial)
        off.displayChanged(asleep: false)
        #expect(f.durations == [180, 109] && f.displayActive && !f.hold.active)
        #expect(tool.session == initial && tool.lastMinutes == 3 && !tool.lid.enabled)
        await tool.stop()
    }

    @Test func elapsedOrCancelledTimersNeverRestart() async {
        let f = ScreenOffRig()
        defer { f.cleanup() }
        let (tool, off) = f.make()
        for cancel in [true, false] {
            tool.begin(.minutes(1))
            off.request()
            off.displayChanged(asleep: true)
            if cancel {
                tool.finish()
            } else {
                f.ticks = f.ticks.advanced(by: .seconds(61))
                tool.refresh(.manual)
            }
            #expect(!tool.isEnabled && f.hold.active)
            off.displayChanged(asleep: false)
            #expect(!tool.isEnabled && !f.displayActive && !f.hold.active)
        }
        #expect(f.durations == [60, 60] && f.warnings.isEmpty)
        await tool.stop()
    }

    @Test func failedPrerequisitesNeverSendAndFailedCommandRestores() async {
        let f = ScreenOffRig()
        defer { f.cleanup() }
        let (tool, off) = f.make()
        tool.begin(.minutes(1))
        f.hold.available = false
        off.request()
        #expect(f.requests == 0 && f.displayActive && !f.hold.active)
        f.hold.available = true
        f.canYield = false
        off.request()
        #expect(f.requests == 0 && f.displayActive && !f.hold.active)
        f.canYield = true
        f.canSend = false
        off.request()
        #expect(f.requests == 1 && off.state == .idle && f.displayActive && !f.hold.active)
        #expect(f.durations == [60, 60] && f.warnings.count == 3)
        await tool.stop()
    }

    @Test func unsuccessfulResumeDoesNotShowAFalseCountdown() async {
        let f = ScreenOffRig()
        defer { f.cleanup() }
        let (tool, off) = f.make()
        tool.begin(.minutes(1))
        off.request()
        f.canResume = false
        off.displayChanged(asleep: false)
        #expect(!tool.isEnabled && tool.problem != nil && !f.hold.active)
        await tool.stop()
    }

    @Test func missingDisplayEventsRecoverAndDoNotAffectANewRequest() async throws {
        let f = ScreenOffRig()
        defer { f.cleanup() }
        let (tool, off) = f.make(delay: .milliseconds(25), interval: .milliseconds(25))
        func wait(_ expected: ScreenOff.State) async throws {
            let end = ContinuousClock.now.advanced(by: .seconds(2))
            while off.state != expected && ContinuousClock.now < end {
                try await Task.sleep(for: .milliseconds(10))
            }
            try #require(off.state == expected)
        }
        off.request()
        try await wait(.idle)
        #expect(f.warnings.count == 1 && !f.hold.active)
        off.request()
        off.displayChanged(asleep: false)
        f.asleep = true
        off.request()
        try await wait(.asleep)
        f.asleep = nil
        try await Task.sleep(for: .milliseconds(70))
        #expect(f.hold.active && f.hold.releases == 2 && f.warnings.count == 1)
        f.asleep = false
        try await wait(.idle)
        #expect(!f.hold.active && f.hold.releases == 3)
        await tool.stop()
    }

    @Test func sleepAndQuitReleaseWithoutRestoringOnQuit() async {
        let f = ScreenOffRig()
        defer { f.cleanup() }
        let (tool, off) = f.make()
        tool.begin(.minutes(1))
        off.request()
        off.stop()
        #expect(off.state == .idle && f.displayActive && !f.hold.active)
        off.request()
        off.displayChanged(asleep: true)
        off.stop(quitting: true)
        await tool.stop()
        #expect(off.state == .idle && !f.displayActive && !f.hold.active)
        #expect(f.durations == [60, 60])
    }

    @Test func transientReleaseFailureDoesNotStackRequests() async throws {
        let f = ScreenOffRig()
        defer { f.cleanup() }
        let (tool, off) = f.make()
        off.request()
        f.hold.releasable = false
        off.displayChanged(asleep: false)
        off.request()
        #expect(off.state == .releasing && f.hold.active && f.requests == 1 && f.warnings.count == 1)
        f.hold.releasable = true
        let end = ContinuousClock.now.advanced(by: .seconds(5))
        while off.state != .idle && ContinuousClock.now < end {
            try await Task.sleep(for: .milliseconds(100))
        }
        #expect(off.state == .idle && !f.hold.active && f.hold.releases == 2)
        #expect(f.problem == nil)
        await tool.stop()
    }
}
