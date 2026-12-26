import Foundation
import IOKit.pwr_mgt
import Testing
import ToolboxKit

@testable import CatToolbox

/// Opt-in live checks do not change persistent settings or actually blank a display.
@MainActor struct SceneSystemTests {
    private func owned() throws -> [[String: Any]] {
        var raw: Unmanaged<CFDictionary>?
        try #require(IOPMCopyAssertionsByProcess(&raw) == kIOReturnSuccess)
        let table = try #require(raw?.takeRetainedValue() as? [NSNumber: [[String: Any]]])
        return (table[NSNumber(value: getpid())] ?? []).filter {
            $0["AssertName"] as? String == SceneHold.name && ($0["AssertLevel"] as? Int ?? 0) > 0
        }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["CAT_TEST_SCENES"] == "1"))
    func liveSystemSleepHoldTransitionsExpireAndDoNotStack() async throws {
        let hold = SceneHold()
        defer { _ = hold.release() }
        try #require(try owned().isEmpty)
        for _ in 0..<3 {
            try #require(hold.ensure(until: nil))
            try #require(hold.ensure(until: nil))
            let ac = try owned()
            #expect(ac.count == 1 && ac.first?["AssertType"] as? String == "PreventUserIdleSystemSleep")
            let end = ContinuousClock.now.advanced(by: .seconds(2))
            try #require(hold.ensure(until: end))
            try #require(hold.ensure(until: end))
            let limited = try owned()
            #expect(limited.count == 1 && limited.first?["TimeoutSeconds"] as? Int == 2)
        }
        try await Task.sleep(for: .milliseconds(2550))
        #expect(try owned().isEmpty)
        #expect(hold.release())
        #expect(hold.ensure(until: nil))
        #expect(hold.release())
        #expect(try owned().isEmpty)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["CAT_TEST_SCENES"] == "1"))
    func readOnlySensorsAndObserverLifetime() async throws {
        let events = SceneEvents()
        defer { events.stop() }
        for _ in 0..<5 {
            #expect(events.start { _ in })
            events.stop()
        }
        #expect(events.start { _ in })
        let settings = try #require(await SceneSettingsIO.system.read())
        #expect(settings.ac.display != nil && settings.ac.sleep != nil && settings.ac.lowPower != nil)
        #expect(settings.globalSleepDisabled == SceneSensors.power().globalSleepDisabled)
        #expect(settings.battery.sleep != nil && settings.battery.display != nil)
        let power = SceneSensors.power()
        #expect(power.percent != nil && power.source != .unknown && power.charge != .unknown)
        let display = SceneDisplayReading.system()
        #expect(
            display.asleep != nil && display.prevented != nil && display.idle != nil && display.lidClosed != nil)
        let link = await SceneNetwork.read()
        #expect(link.wired != nil)
        let metrics = await SceneMetrics.read()
        #expect(
            metrics.ticks != nil && metrics.thermal != nil && metrics.memory != nil && metrics.available != nil)
    }
}
