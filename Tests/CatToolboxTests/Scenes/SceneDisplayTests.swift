import Foundation
import Testing
import ToolboxKit

@testable import CatToolbox

@MainActor struct SceneDisplayTests {
    @Test func realDeadlinePathRequestsExactlyOnceAndConfirmsDisplayOff() async throws {
        let f = SceneHarness()
        defer { f.cleanup() }
        var waits = [Double]()
        var io = f.screen
        f.state.idle = 300
        io.wait = { seconds in
            waits.append(seconds)
            try await Task.sleep(for: .milliseconds(20))
            if seconds == 3 { f.state.asleep = true }
        }
        let display = SceneDisplay(io: io, now: { .now }, report: { Issue.record("Unexpected failure") })
        display.configure(minutes: 5)
        try await f.wait { display.status == .asleep }
        #expect(waits == [300, 3] && f.sends == 1)
        display.changed(asleep: false)
        #expect(display.status == .armed)
        display.configure(minutes: nil)
        try await Task.sleep(for: .milliseconds(50))
        #expect(f.sends == 1 && display.status == .off)
    }

    @Test func neverDisplaySleepSettingDoesNotDisableCustomIdleTimer() async throws {
        let f = SceneHarness()
        defer { f.cleanup() }
        let tool = try await f.launch()
        #expect(f.policy.ac.display == 0)
        for minutes in ScenePreferences.displayOptions {
            tool.change(\.displayMinutes, to: minutes)
            let start = f.sends
            f.state.idle = Double(minutes * 60) - 0.5
            await tool.display.checkIdle()
            #expect(f.sends == start && tool.display.status == .armed)
            f.state.idle = Double(minutes * 60)
            await tool.display.checkIdle()
            #expect(f.sends == start + 1 && tool.display.status == .requesting)
            f.callback?(.display(true))
            await tool.display.checkIdle()
            #expect(tool.display.status == .asleep && f.active && f.sends == start + 1)
            f.callback?(.display(false))
            #expect(tool.display.status == .armed && f.active)
        }
        #expect(f.changes.isEmpty && f.policy.ac.display == 0)
        await tool.stop()
    }

    @Test func videoRemoteControlLidUnknownOrNewInputVetoAutomaticRequests() async throws {
        let f = SceneHarness()
        defer { f.cleanup() }
        let tool = try await f.launch()
        f.state.idle = 700
        f.state.prevented = true
        await tool.display.checkIdle()
        #expect(tool.display.status == .veto)
        f.state.prevented = nil
        await tool.display.checkIdle()
        #expect(tool.display.status == .unknown)
        f.state.prevented = false
        f.state.lidClosed = true
        await tool.display.checkIdle()
        #expect(tool.display.status == .closed)
        f.state.lidClosed = false
        f.safe = false
        await tool.display.checkIdle()
        #expect(tool.display.status == .remote)
        f.safe = true
        f.preflight = { f.state.idle = 0 }
        await tool.display.checkIdle()
        #expect(tool.display.status == .armed && f.sends == 0)
        f.state.idle = 800
        f.preflight = { f.state.prevented = true }
        await tool.display.checkIdle()
        #expect(tool.display.status == .veto && f.sends == 0)
        f.state.prevented = false
        f.preflight = { f.unplug() }
        await tool.display.checkIdle()
        #expect(tool.display.status == .off && f.sends == 0 && f.active)
        f.plug()
        f.preflight = { tool.restore() }
        await tool.display.checkIdle()
        #expect(tool.display.status == .off && f.sends == 0 && !f.active)
        await tool.stop()
    }

    @Test func unconfirmedScreenOffDoesNotHammerTheDisplay() async throws {
        let f = SceneHarness()
        defer { f.cleanup() }
        let tool = try await f.launch()
        f.state.idle = 360
        await tool.display.checkIdle()
        tool.display.confirm()
        #expect(tool.display.status == .failed && f.sends == 1 && f.active)
        for _ in 0..<5 {
            f.now = f.now.advanced(by: .seconds(60))
            f.state.idle! += 60
            await tool.display.checkIdle()
        }
        #expect(f.sends == 1 && tool.summary.health == .needsAttention)
        f.state.idle = 2
        await tool.display.checkIdle()
        f.state.idle = 360
        await tool.display.checkIdle()
        #expect(f.sends == 2)
        tool.display.changed(asleep: true)
        f.state.asleep = false
        tool.display.reconcile()
        #expect(tool.display.status == .armed && f.active)
        await tool.stop()
    }

    @Test func manualDisplayDuringSceneDoesNotStackAnUntimedHold() {
        let f = SceneHarness()
        defer { f.cleanup() }
        let action = ScreenOff(
            awake: nil, hold: IdleMustNotRun(),
            send: {
                f.sends += 1
                return true
            },
            isAsleep: { true }, feedback: { _ in })
        action.request(keepAwake: false)
        action.displayChanged(asleep: true)
        #expect(action.state == .asleep && f.sends == 1)
        action.displayChanged(asleep: false)
        #expect(action.state == .idle)
    }
}

@MainActor private final class IdleMustNotRun: SystemSleepHold {
    func acquire() -> Bool {
        Issue.record("Acquired an extra hold")
        return false
    }
    func release() -> Bool {
        Issue.record("Released an unowned hold")
        return false
    }
}
