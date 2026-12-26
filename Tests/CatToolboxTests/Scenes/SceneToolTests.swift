import Foundation
import Testing
import ToolboxKit

@testable import CatToolbox

@MainActor struct SceneToolTests {
    @Test func repeatedEntryKeepsOriginalReceiptAndQuitRestoresOnlyOwnedSettings() async throws {
        let f = SceneHarness()
        defer { f.cleanup() }
        let tool = f.make()
        tool.setEnabled(true)
        tool.turnOffDisplay()
        #expect(f.manual == 0 && !f.active && f.reads == 0)
        tool.start()
        tool.start()
        tool.setEnabled(true)
        tool.setEnabled(true)
        try await f.wait { tool.isEnabled && tool.phase == .idle && f.asks == 1 }
        let original = try #require(f.receipt.read(SceneReceipt.self))
        #expect(original.baseline == f.policy && f.requests == 1 && f.changes.isEmpty)
        #expect(original.baseline.globalSleepDisabled == true)
        f.policy.ac.display = 27
        f.policy.ac.sleep = 44
        f.policy.battery.lowPower = false
        f.policy.globalSleepDisabled = false
        tool.setEnabled(true)
        tool.refresh(.wake)
        #expect(f.receipt.read(SceneReceipt.self) == original)
        tool.visible(detail: true, quick: true)
        #expect(tool.monitor.interval == 5)
        tool.visible(detail: false, quick: false)
        #expect(tool.monitor.interval == 60 && tool.holding && f.active)
        tool.turnOffDisplay()
        f.callback?(.display(true))
        #expect(tool.display.status == .asleep && f.active && f.manual == 1)
        f.callback?(.sessionInactive(true))
        #expect(f.active && tool.isEnabled && tool.monitor.interval == 60)
        f.callback?(.sessionInactive(false))
        f.callback?(.display(false))
        #expect(tool.display.status == .armed && f.requests == 1)
        f.callback?(.sleeping(true))
        #expect(tool.monitor.interval == nil && tool.display.status == .off)
        f.callback?(.sleeping(false))
        #expect(tool.monitor.interval == 60 && f.active)
        let callback = f.callback
        await tool.stop()
        callback?(.power)
        tool.setEnabled(true)
        tool.turnOffDisplay()
        #expect(f.manual == 1 && !tool.isEnabled && f.callback == nil && f.releases == 1)
        #expect(!f.active && tool.monitor.interval == nil && !tool.recovery.pending)
        #expect(!FileManager.default.fileExists(atPath: f.receipt.file.path))
        #expect(f.changes.isEmpty && f.policy.ac.display == 27 && f.policy.ac.sleep == 44)
        #expect(f.policy.globalSleepDisabled == false && f.policy.battery.lowPower == false)
    }

    @Test func manySwitchesRecaptureCurrentStateAndKeepPreferences() async throws {
        let f = SceneHarness()
        defer { f.cleanup() }
        let tool = f.make()
        tool.start()
        for round in 1...25 {
            f.policy.ac.display = round
            tool.toolEnabledBinding.wrappedValue = true
            try await f.wait { tool.phase == .idle }
            #expect(tool.holding && tool.profile.id == "mc")
            #expect(tool.recovery.receipt?.baseline.ac.display == round)
            tool.toolEnabledBinding.wrappedValue = false
            try await f.wait { tool.phase == .idle }
            #expect(!f.active && !tool.recovery.pending && tool.profile == .work)
        }
        #expect(f.requests == 25 && f.releases == 25 && f.changes.isEmpty)
        tool.change(\.displayMinutes, to: 1)
        tool.change(\.graceMinutes, to: 30)
        tool.change(\.displayMinutes, to: -1)
        tool.change(\.graceMinutes, to: Int.max)
        let other = f.make()
        #expect(other.preferences == .init(displayMinutes: 1, graceMinutes: 30))
        #expect(!other.isEnabled && other.server.minimumCharge == 20 && other.server.suggestedLimit == 80)
        await tool.stop()
    }

    @Test func unplugBufferHasHardDeadlineAndReconnectRearms() async throws {
        let f = SceneHarness()
        defer { f.cleanup() }
        let tool = try await f.launch()
        f.unplug(20)
        let end = f.now.advanced(by: .seconds(600))
        #expect(f.active && f.deadline == end && tool.remaining() == 10)
        #expect(tool.display.status == .off && tool.isEnabled)
        f.now = f.now.advanced(by: .seconds(599))
        f.unplug(20)
        #expect(f.deadline == end && f.active && tool.remaining() == 1)
        try await f.wait { f.posts == ["scenes.power"] }
        f.now = end
        f.callback?(.power)
        try await f.wait { f.posts.last == "scenes.pause" }
        #expect(!f.active && tool.isEnabled && tool.outage.state == .paused(.expired))
        #expect(tool.power.globalSleepDisabled == true)
        tool.change(\.graceMinutes, to: 60)
        #expect(!f.active)
        f.plug()
        #expect(f.active && f.deadline == nil && tool.display.status == .armed)
        f.unplug(77)
        f.now = f.now.advanced(by: .seconds(119))
        f.plug()
        #expect(f.active && f.deadline == nil && tool.outage.state == .connected)
        f.unplug(19)
        #expect(!f.active && tool.outage.state == .paused(.low))
        f.unplug(22)
        #expect(!f.active)
        f.plug()
        #expect(f.active && tool.holding && f.changes.isEmpty)
        await tool.stop()
    }

    @Test func batteryLaunchUnknownReadAndShorterBufferNeverExtendDeadline() async throws {
        let f = SceneHarness()
        defer { f.cleanup() }
        f.unplug()
        let tool = try await f.launch()
        #expect(!f.active && tool.isEnabled && tool.outage.state == .paused(.waiting))
        f.plug()
        f.unplug()
        let start = f.now
        f.now = start.advanced(by: .seconds(80))
        f.source.percent = nil
        f.callback?(.power)
        #expect(!f.active && tool.outage.state == .paused(.unknown))
        f.unplug()
        #expect(f.deadline == start.advanced(by: .seconds(600)))
        tool.change(\.graceMinutes, to: 1)
        #expect(!f.active && tool.outage.state == .paused(.expired))
        await tool.stop()
    }

    @Test func unavailableAssertionAndReleaseFailureAreNotReportedAsSuccess() async throws {
        let f = SceneHarness()
        defer { f.cleanup() }
        f.granted = false
        f.listenerOK = false
        let tool = try await f.launch()
        #expect(tool.summary.health == .needsAttention && !tool.holding && tool.slowPowerEvents)
        #expect(tool.display.status == .off)
        f.granted = true
        f.callback?(.power)
        #expect(f.active && tool.holding && tool.holdProblem == nil)
        f.releasable = false
        tool.restore()
        try await f.wait { tool.phase == .idle }
        #expect(tool.holdProblem != nil && f.active && !tool.canSwitch)
        f.releasable = true
        tool.restore()
        try await f.wait { tool.phase == .idle }
        #expect(!f.active && tool.holdProblem == nil && tool.canSwitch)
        await tool.stop()
    }

    @Test func cableLossUpdatesAddressAndNotifiesOnceEvenIfWifiWorks() async throws {
        let f = SceneHarness()
        defer { f.cleanup() }
        let tool = try await f.launch()
        #expect(tool.summary.health == .active)
        f.link = SceneNetwork(outlet: "Wi-Fi", wired: false, address: "192.168.10.29")
        f.callback?(.network)
        f.callback?(.network)
        try await f.wait { f.posts == ["scenes.cable"] }
        #expect(tool.network == f.link && tool.isEnabled && tool.summary.health == .needsAttention)
        f.link = SceneNetwork(outlet: "Wi-Fi", wired: true, address: "192.168.10.29", wiredAddress: "192.168.2.2")
        tool.refresh(.manual)
        try await f.wait { tool.network == f.link }
        #expect(tool.network.wiredAddress == "192.168.2.2" && tool.network.outlet == "Wi-Fi")
        #expect(f.posts == ["scenes.cable"])
        let entries = ActivityJournal(directory: f.root).items
        #expect(entries.allSatisfy { $0.source == "scenes" && !$0.message.contains("192.168") })
        await tool.stop()
    }

    @Test func offlineAndNotificationDenialDoNotBlockScene() async throws {
        let f = SceneHarness()
        defer { f.cleanup() }
        f.link = SceneNetwork(outlet: "无默认出口", wired: false)
        f.access = .denied
        let tool = try await f.launch()
        f.unplug()
        try await f.wait { tool.alerts.permission == .denied }
        #expect(f.posts.isEmpty && tool.isEnabled && f.active)
        #expect(ActivityJournal(directory: f.root).items.contains { $0.message.contains("断开外接电源") })
        await tool.stop()
    }

    @Test func timedOutageEndsWithoutAdditionalSensorEvents() async throws {
        let f = SceneHarness()
        defer { f.cleanup() }
        f.listenerOK = false
        let tool = try await f.launch()
        #expect(tool.slowPowerEvents && tool.summary.health == .needsAttention)
        tool.change(\.graceMinutes, to: 1)
        // Simulate the first 59.5 seconds without slowing the suite. The actual
        // deadline task performs the transition, with no heartbeat or power event.
        f.now = ContinuousClock.now.advanced(by: .milliseconds(-59_500))
        f.unplug()
        #expect(f.active && tool.holding)
        f.now = f.now.advanced(by: .seconds(60))
        try await f.wait { !f.active && f.posts.last == "scenes.pause" }
        #expect(!tool.holding && tool.isEnabled && tool.outage.state == .paused(.expired))
        f.plug()
        #expect(f.active && f.deadline == nil)
        await tool.stop()
        #expect(f.callback == nil && !f.active)
    }

    @Test func dailyWorkOnlyObservesVisibleSurfacesAndDoesNotRequestAccess() async throws {
        let f = SceneHarness()
        defer { f.cleanup() }
        let tool = f.make()
        tool.start()
        #expect(f.callback == nil && f.reads == 0 && f.asks == 0)
        tool.visible(detail: false, quick: true)
        try await f.wait { tool.network.wired == true }
        #expect(tool.monitor.interval == nil && f.reads == 0)
        tool.visible(detail: true, quick: false)
        try await f.wait { tool.recovery.settings == f.policy && tool.monitor.updated != nil }
        #expect(tool.monitor.interval == 5 && f.asks == 0 && f.requests == 0)
        tool.visible(detail: false, quick: false)
        #expect(tool.monitor.interval == nil && f.callback == nil && f.changes.isEmpty)
        await tool.stop()
    }

    /// The public event path sees 10,080 synthetic minute samples. Only the
    /// clock and hardware are replaced, with a temporary on-disk journal.
    @Test func sevenDaysOfPowerAndResourceEventsKeepTheInitialSnapshot() async throws {
        let f = SceneHarness()
        defer { f.cleanup() }
        let tool = try await f.launch()
        try await f.wait { tool.monitor.updated != nil }
        let receipt = try #require(f.receipt.read(SceneReceipt.self))
        let start = f.now
        for day in 0..<7 {
            let reconnect = day.isMultiple(of: 2) ? 135 : 125
            for minute in 1...1440 {
                f.now = start.advanced(by: .seconds(60 * (1440 * day + minute)))
                if minute == 30 { f.callback?(.display(true)) }
                if minute == 40 { f.callback?(.display(false)) }
                if (120..<reconnect).contains(minute) {
                    f.unplug(52)
                } else if minute == reconnect {
                    f.plug()
                } else {
                    f.callback?(.power)
                }
                let expired = minute >= 130 && minute < reconnect
                if !tool.isEnabled || f.active == expired || tool.holding != f.active {
                    Issue.record("Unexpected hold on day \(day + 1), minute \(minute)")
                    break
                }
                var sample = f.sample
                sample.pressure = (250..<255).contains(minute) ? .warning : .normal
                sample.thermal = (600..<670).contains(minute) ? .serious : .nominal
                if (2...4).contains(day) { sample.available = 18_000_000_000 }
                tool.monitor.accept(sample)
            }
            let elapsedDays = day + 1
            let expected = 3 * elapsedDays + (elapsedDays + 1) / 2 + (day >= 2 ? 1 : 0)
            try await f.wait { f.posts.count == expected }
            #expect(tool.monitor.interval == 60 && f.receipt.read(SceneReceipt.self) == receipt)
        }
        #expect(tool.elapsed() == "7 天 0 小时")
        #expect(f.posts.filter { $0 == "scenes.disk" }.count == 1)
        #expect(f.posts.filter { $0 == "scenes.memory" }.count == 7)
        #expect(f.posts.filter { $0 == "scenes.heat" }.count == 7)
        #expect(f.posts.filter { $0 == "scenes.power" }.count == 7)
        #expect(f.posts.filter { $0 == "scenes.pause" }.count == 4)
        #expect(tool.monitor.warnings.isEmpty && f.asks == 1)
        await tool.stop()
        #expect(f.requests == 15 && f.releases == 5 && f.changes.isEmpty)
        #expect(!f.active && !tool.recovery.pending && f.callback == nil)
    }

    #if DEBUG
        @Test func previewCoexistsWithOriginalToolsAndIsSideEffectFree() async throws {
            let f = SceneHarness()
            defer { f.cleanup() }
            let host = CatToolbox.Host(directory: f.root, mock: "ready")
            host.start()
            let tool = try #require(host.registry.module("scenes") as? SceneTool)
            let clipboard = try #require(host.registry.module("clipboard") as? ClipboardTool)
            let campus = try #require(host.registry.module("campus") as? CampusTool)
            campus.loadFixture("controls")
            clipboard.loadFixture("controlled")
            #expect(campus.isEnabled && clipboard.isPaused)
            let (rules, automatic) = (clipboard.rules, campus.isEnabled)
            var requests = 0
            host.turnOffDisplay = { requests += 1 }
            tool.toolEnabledBinding.wrappedValue = true
            tool.turnOffDisplay()
            host.windowVisible = true
            host.destination = .tool("scenes")
            host.togglePin("scenes", value: false)
            host.windowVisible = false
            host.refreshPresentation()
            #expect(requests == 1 && tool.isEnabled && tool.monitor.interval == nil)
            #expect(clipboard.rules == rules && campus.isEnabled == automatic)
            #expect(clipboard.isPaused && campus.summary.health == .active)
            #expect(!FileManager.default.fileExists(atPath: f.receipt.file.path))
            tool.restore()
            #expect(!tool.isEnabled && tool.profile == .work)
        }

        @Test func recoveryPreviewBlocksNewSessionsAndNeverTouchesTheReceiptStore() throws {
            let f = SceneHarness()
            defer { f.cleanup() }
            for preserve in [true, false] {
                let host = CatToolbox.Host(directory: f.root, mock: "scenes-recovery")
                let tool = try #require(host.registry.module("scenes") as? SceneTool)
                #expect(tool.needsRecovery && !tool.canSwitch && !tool.isEnabled)
                #expect(tool.recovery.receipt?.baseline.ac.lowPower == true)
                #expect(tool.power.lowPower == false && tool.quickAlert() != nil)
                tool.setEnabled(true)
                #expect(!tool.isEnabled)
                if preserve { tool.keepCurrentSettings() } else { tool.restore() }
                #expect(!tool.needsRecovery && tool.canSwitch && tool.power.lowPower == !preserve)
                #expect(!FileManager.default.fileExists(atPath: f.receipt.file.path))
            }
        }
    #endif
}
