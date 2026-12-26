import Foundation
import Testing
import ToolboxKit

@testable import CatToolbox

@MainActor
private final class AwakeFixture: DisplayPower {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    var now = Date(timeIntervalSince1970: 1_800_000_000)
    var ticks = ContinuousClock.now
    var acquired = [TimeInterval]()
    var released = 0
    var allowStart = true
    var allowStop = true
    func acquire(seconds: TimeInterval) -> Bool {
        acquired.append(seconds)
        return allowStart
    }
    func release() -> Bool {
        released += 1
        return allowStop
    }
    func make() -> AwakeTool {
        let context = ToolContext(
            descriptor: AwakeTool.info, root: root, journal: ActivityJournal(directory: root), present: { _ in })
        return AwakeTool(context: context, power: self, now: { self.now }, instant: { self.ticks })
    }
    func cleanup() { try? FileManager.default.removeItem(at: root) }
}

@MainActor
struct AwakeToolTests {
    @Test func startOnceAndReopenWithOnlyThePreferredDuration() async throws {
        let f = AwakeFixture()
        defer { f.cleanup() }
        let tool = f.make()
        tool.begin(.minutes(8))
        #expect(f.acquired.isEmpty && !tool.isEnabled)
        tool.start()
        tool.start()
        tool.begin(.minutes(43))
        tool.begin(.minutes(2))
        tool.setEnabled(true)
        #expect(f.acquired == [2580])
        #expect(tool.isEnabled && tool.toolEnabledBinding.wrappedValue)
        tool.finish()
        tool.finish()
        #expect(f.released == 1 && !tool.isEnabled)
        tool.begin(.minutes(11))
        await tool.stop()
        await tool.stop()
        #expect(f.released == 2)
        tool.begin(.minutes(55))
        #expect(f.acquired == [2580, 660])
        let restored = f.make()
        restored.start()
        #expect(restored.lastMinutes == 11 && !restored.isEnabled)
        restored.setEnabled(true)
        #expect(f.acquired == [2580, 660, 660])
        await restored.stop()
        #expect(f.released == 3)
    }

    @Test func wakeReleasesExpiredSessionOnce() async throws {
        let f = AwakeFixture()
        defer { f.cleanup() }
        let tool = f.make()
        tool.start()
        tool.begin(.minutes(5))
        f.now.addTimeInterval(299)
        f.ticks = f.ticks.advanced(by: .seconds(299))
        tool.refresh(.presentation)
        #expect(tool.isEnabled && f.released == 0)
        f.ticks = f.ticks.advanced(by: .seconds(1))
        tool.refresh(.wake)
        tool.refresh(.wake)
        #expect(!tool.isEnabled && f.released == 1 && tool.notice == "计时已结束")
        tool.begin(.until(hour: 22, minute: 10))
        f.now = try #require(tool.session?.end)
        tool.refresh(.systemChange)
        #expect(!tool.isEnabled && f.released == 2)
        #expect(tool.lastMinutes == 5)
        await tool.stop()
    }

    @Test func errorsAreVisibleAndRetryable() async throws {
        let f = AwakeFixture()
        defer { f.cleanup() }
        let tool = f.make()
        tool.start()
        tool.begin(.minutes(0))
        #expect(!tool.isEnabled && f.acquired.isEmpty)
        f.allowStart = false
        tool.begin(.minutes(12))
        #expect(!tool.isEnabled && tool.problem != nil && tool.lastMinutes == 30 && f.released == 0)
        f.allowStart = true
        tool.begin(.minutes(12))
        #expect(tool.isEnabled && tool.problem == nil)
        f.allowStop = false
        tool.finish()
        #expect(tool.isEnabled && tool.problem != nil)
        f.allowStop = true
        tool.finish()
        #expect(!tool.isEnabled && tool.problem == nil && f.released == 2)
        await tool.stop()
    }

    @Test func readOnlyPreferencesDoNotPreventAnExplicitStop() async throws {
        let f = AwakeFixture()
        defer { f.cleanup() }
        try Data([0]).write(to: f.root)
        let tool = f.make()
        tool.start()
        tool.begin(.minutes(7))
        #expect(tool.isEnabled && tool.saveFailed)
        tool.finish()
        #expect(!tool.isEnabled && f.released == 1)
        await tool.stop()
    }

    #if DEBUG
        @Test func previewOnlySimulatesAndPinningIsIndependent() async throws {
            let f = AwakeFixture()
            defer { f.cleanup() }
            let mock = f.make()
            mock.loadFixture("awake")
            mock.start()
            #expect(mock.isEnabled && f.acquired.isEmpty)
            mock.finish()
            #expect(!mock.isEnabled && f.released == 0)
            let host = CatToolbox.Host(directory: f.root, mock: "ready")
            let tool = try #require(host.registry.module("awake") as? AwakeTool)
            tool.begin(.minutes(120))
            host.togglePin("awake", value: false)
            #expect(tool.isEnabled)
            #expect(!host.registry.quickModules.contains { $0.descriptor.id == "awake" })
            #expect(tool.summary.health == .active)
            await tool.stop()
            #expect(!tool.isEnabled)
        }
    #endif
}
