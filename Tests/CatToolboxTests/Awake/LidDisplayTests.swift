import Foundation
import Testing
import ToolboxKit

@testable import CatToolbox

@MainActor private final class LidRig: LidDriver, DisplayPower {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    var context: ToolContext {
        ToolContext(
            descriptor: AwakeTool.info, root: root, journal: ActivityJournal(directory: root), present: { _ in })
    }

    func make(delay: Duration = .milliseconds(8)) -> LidDisplay {
        LidDisplay(context: context, driver: self, debounce: delay, verification: .milliseconds(6))
    }
    func acquire(seconds: TimeInterval) -> Bool { true }
    func release() -> Bool { true }

    var state = LidSnapshot(
        closed: false, ac: true, sleepDisabled: true, onlyInternal: true, displayAsleep: false)
    var starts = 0
    var stops = 0
    var probes = 0
    var requests = 0
    var onRequest: (() -> Void)?
    var onProbe: (() -> Void)?
    var canWatch = true
    var idle = true
    var result = true
    var observer: (@MainActor (LidEvent) -> Void)?
    func start(_ event: @escaping @MainActor (LidEvent) -> Void) -> Bool {
        starts += 1
        if canWatch { observer = event }
        return canWatch
    }
    func stop() {
        stops += 1
        observer = nil
    }
    func snapshot() -> LidSnapshot { state }
    func remoteIdle() async -> Bool {
        probes += 1
        onProbe?()
        return idle
    }
    func requestDisplaySleep() -> Bool {
        requests += 1
        onRequest?()
        return result
    }
    func lid(_ closed: Bool) {
        state.closed = closed
        observer?(.lid(closed))
    }
    func clean() { try? FileManager.default.removeItem(at: root) }
}

@MainActor struct LidDisplayTests {
    @Test func menuAndDetailsShareTheSavedSwitchAndCancelPendingClose() async throws {
        let rig = LidRig()
        defer { rig.clean() }
        let tool = AwakeTool(context: rig.context, power: rig, lid: rig.make(delay: .milliseconds(32)))
        tool.start()
        let menu = tool.lidBinding
        let details = tool.lidBinding
        let minutes = tool.lastMinutes
        menu.wrappedValue = true
        #expect(details.wrappedValue && !tool.isEnabled && tool.lastMinutes == minutes)
        rig.lid(true)
        details.wrappedValue = false
        try await Task.sleep(for: .milliseconds(70))
        #expect(!menu.wrappedValue && rig.requests == 0 && rig.observer == nil)
        rig.lid(false)
        tool.begin(.minutes(45))
        let active = try #require(tool.session)
        menu.wrappedValue = true
        #expect(details.wrappedValue && tool.session == active)
        await tool.stop()
        let next = AwakeTool(context: rig.context, power: rig, lid: rig.make())
        next.start()
        #expect(next.lidBinding.wrappedValue && !next.isEnabled && next.lastMinutes == 45)
        next.lidBinding.wrappedValue = false
        #expect(!rig.make().enabled && rig.requests == 0)
        await next.stop()
    }

    @Test func defaultOffAndIndependentOfSavedDuration() async throws {
        let rig = LidRig()
        defer { rig.clean() }
        try rig.context.storage.write(["minutes": 42])
        let tool = AwakeTool(context: rig.context, power: rig, lid: rig.make())
        tool.start()
        #expect(rig.starts == 0 && tool.lastMinutes == 42 && !tool.lid.enabled)
        tool.lid.setEnabled(true)
        tool.lid.setEnabled(true)
        #expect(rig.starts == 1 && tool.lid.enabled && !tool.isEnabled)
        #expect(tool.summary.label == "接电合盖熄屏" && tool.summary.health == .standby)
        tool.begin(.minutes(22))
        #expect(tool.lid.detail == "本次常亮结束后生效")
        rig.lid(true)
        tool.finish()
        try await Task.sleep(for: .milliseconds(40))
        #expect(rig.requests == 0 && !tool.isEnabled && tool.lid.enabled)
        await tool.stop()
        let next = AwakeTool(context: rig.context, power: rig, lid: rig.make())
        next.start()
        #expect(next.lastMinutes == 22 && !next.isEnabled && next.lid.enabled)
        rig.lid(true)
        try await Task.sleep(for: .milliseconds(40))
        #expect(rig.requests == 0)
        next.lid.setEnabled(false)
        #expect(rig.stops == 2 && !rig.make().enabled)
        await next.stop()
    }

    @Test func onlyFreshEdgesAndOneRequestPerClosure() async throws {
        let rig = LidRig()
        defer { rig.clean() }
        rig.state.closed = true
        let model = rig.make()
        model.start()
        model.setEnabled(true)
        rig.lid(true)
        rig.observer?(.power)
        try await Task.sleep(for: .milliseconds(30))
        #expect(rig.probes == 0 && rig.requests == 0)
        rig.lid(false)
        rig.onRequest = { [weak rig] in rig?.state.displayAsleep = true }
        rig.lid(true)
        rig.lid(true)
        try await Task.sleep(for: .milliseconds(50))
        #expect(rig.requests == 1 && model.status == "屏幕已休眠")
        rig.state.displayAsleep = false
        rig.observer?(.display)
        rig.lid(true)
        try await Task.sleep(for: .milliseconds(35))
        #expect(rig.requests == 1)
        rig.lid(false)
        #expect(model.detail?.contains("上次合盖已确认熄屏") == true)
        rig.lid(true)
        try await Task.sleep(for: .milliseconds(35))
        #expect(rig.requests == 2)
        model.stop()
    }

    @Test func requireACPolicyAndSingleAwakeBuiltInDisplay() async throws {
        let rig = LidRig()
        defer { rig.clean() }
        let model = rig.make()
        model.start()
        model.setEnabled(true)
        let ready = rig.state
        for change: (inout LidSnapshot) -> Void in [
            { $0.ac = false }, { $0.sleepDisabled = false }, { $0.onlyInternal = false },
            { $0.displayAsleep = nil }, { $0.displayAsleep = true },
        ] {
            rig.state = ready
            rig.lid(false)
            change(&rig.state)
            rig.lid(true)
            rig.state = ready
            rig.state.closed = true
            rig.observer?(.power)
            try await Task.sleep(for: .milliseconds(24))
        }
        #expect(rig.probes == 0 && rig.requests == 0)
        rig.lid(false)
        rig.idle = false
        rig.lid(true)
        try await Task.sleep(for: .milliseconds(45))
        #expect(rig.probes == 1 && rig.requests == 0)
        rig.lid(false)
        #expect(model.detail?.contains("远控") == true)
        model.stop()
    }

    @Test func onlyConfirmedDisplayEventsAreReportedAfterReopening() async throws {
        let rig = LidRig()
        defer { rig.clean() }
        let lid = LidDisplay(
            context: rig.context, driver: rig, debounce: .milliseconds(6), verification: .seconds(1))
        lid.start()
        lid.setEnabled(true)
        rig.lid(true)
        try await Task.sleep(for: .milliseconds(50))
        #expect(rig.requests == 1 && lid.status == "正在确认熄屏")
        rig.observer?(.displaySlept)
        rig.lid(false)
        #expect(lid.detail?.contains("上次合盖已确认熄屏") == true)
        rig.lid(true)
        try await Task.sleep(for: .milliseconds(50))
        rig.lid(false)
        rig.observer?(.displaySlept)
        rig.observer?(.display)
        #expect(rig.requests == 2 && lid.detail?.contains("上次未确认熄屏") == true)
        rig.state.ac = false
        rig.lid(true)
        rig.lid(false)
        #expect(lid.detail?.contains("上次未接电") == true)
        lid.setEnabled(false)
        #expect(lid.detail == nil)
        lid.stop()
    }

    @Test func cancelOnReopenUnplugTimerSleepDisableAndQuit() async throws {
        let rig = LidRig()
        defer { rig.clean() }
        let lid = rig.make()
        lid.start()
        lid.setEnabled(true)
        for action in 0...6 {
            rig.lid(false)
            rig.lid(true)
            switch action {
            case 0: rig.lid(false)
            case 1:
                rig.state.ac = false
                rig.observer?(.power)
                rig.state.ac = true
                rig.observer?(.power)
            case 2:
                lid.timerChanged(active: true)
                lid.timerChanged(active: false)
            case 3:
                rig.observer?(.suspend)
                rig.observer?(.resume)
            case 4:
                rig.state.onlyInternal = false
                rig.observer?(.display)
                rig.state.onlyInternal = true
            case 5:
                lid.setEnabled(false)
                lid.setEnabled(true)
            default: lid.stop()
            }
            try await Task.sleep(for: .milliseconds(25))
        }
        #expect(rig.probes == 0 && rig.requests == 0 && rig.observer == nil)
    }

    @Test func verifyAgainAfterRemoteProbeAndNeverRetry() async throws {
        let rig = LidRig()
        defer { rig.clean() }
        let lid = rig.make()
        lid.start()
        lid.setEnabled(true)
        rig.onProbe = { [weak rig] in rig?.state.onlyInternal = false }
        rig.lid(true)
        try await Task.sleep(for: .milliseconds(45))
        #expect(rig.probes == 1 && rig.requests == 0)
        rig.state.onlyInternal = true
        rig.lid(false)
        rig.onProbe = { [weak rig] in rig?.lid(false) }
        rig.lid(true)
        try await Task.sleep(for: .milliseconds(45))
        #expect(rig.probes == 2 && rig.requests == 0)
        rig.onProbe = nil
        rig.lid(true)
        try await Task.sleep(for: .milliseconds(55))
        #expect(lid.status?.contains("暂未确认") == true && rig.requests == 1)
        rig.lid(false)
        rig.result = false
        rig.lid(true)
        try await Task.sleep(for: .milliseconds(55))
        #expect(lid.status?.contains("未能请求") == true && rig.requests == 2)
        lid.stop()
    }

    @Test func missingPermissionOrStorageFailsClosed() throws {
        let rig = LidRig()
        defer { rig.clean() }
        let lid = rig.make()
        lid.start()
        try Data([1]).write(to: rig.root)
        lid.setEnabled(true)
        #expect(!lid.enabled && lid.problem != nil && rig.starts == 0)
        try FileManager.default.removeItem(at: rig.root)
        rig.canWatch = false
        lid.setEnabled(true)
        #expect(lid.problem != nil && rig.observer == nil)
        lid.stop()
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["CAT_TEST_LID"] == "1"))
    func localMonitorIsReadOnly() async throws {
        let live = SystemLidDriver()
        for _ in 0..<3 {
            try #require(live.start { _ in })
            let state = live.snapshot()
            #expect(state.closed != nil)
            print("Read-only lid check", state)
            live.stop()
        }
        print("Read-only remote idle", await live.remoteIdle())
    }
}
