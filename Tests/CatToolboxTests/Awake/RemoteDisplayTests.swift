import Foundation
import Testing
import ToolboxKit
import UUDisplay

@testable import CatToolbox

@MainActor
private final class RemoteFixture: RemoteDisplayWatching, DisplayPower {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    lazy var journal = ActivityJournal(directory: root)
    var context: ToolContext {
        ToolContext(descriptor: AwakeTool.info, root: root, journal: journal, present: { _ in })
    }
    var update: UUDisplayMonitor.Update?
    var starts = 0
    var stops = 0
    func start(_ update: @escaping UUDisplayMonitor.Update) {
        starts += 1
        self.update = update
    }
    func stop() {
        stops += 1
        update = nil
    }
    func acquire(seconds: TimeInterval) -> Bool { true }
    func release() -> Bool { true }
    func make() -> AwakeTool { AwakeTool(context: context, power: self, displayMonitor: self) }
    func cleanup() { try? FileManager.default.removeItem(at: root) }
}

@MainActor
struct RemoteDisplayTests {
    @Test func defaultOnIndependentOfTimerAndPersistsAcrossRelaunch() async throws {
        let rig = RemoteFixture()
        defer { rig.cleanup() }
        let tool = rig.make()
        #expect(tool.remote.enabled && !tool.isEnabled && !tool.lid.enabled && rig.starts == 0)
        tool.start()
        tool.start()
        #expect(rig.starts == 1)
        rig.update?(.primary)
        #expect(tool.summary.label == "UU 虚拟主屏" && !tool.isEnabled)
        tool.begin(.minutes(17))
        let session = try #require(tool.session)
        rig.update?(.mirrored)
        #expect(tool.remote.note == UUDisplayStatus.mirrored.text && tool.session == session)
        let callback = rig.update
        tool.remoteBinding.wrappedValue = false
        #expect(!tool.remote.enabled && tool.session == session && rig.stops == 1)
        callback?(.failed)
        #expect(!tool.remote.warning && tool.remote.note == nil)
        await tool.stop()
        let next = rig.make()
        next.start()
        #expect(!next.remote.enabled && !next.isEnabled && !next.lid.enabled && next.lastMinutes == 17)
        #expect(rig.starts == 1)
        next.remoteBinding.wrappedValue = true
        #expect(rig.starts == 2 && next.remote.note == UUDisplayStatus.idle.text)
        await next.stop()
        await next.stop()
        #expect(rig.stops == 2 && rig.make().remote.enabled)
    }

    @Test func statusAndActivityOnlyReportConfirmedChangesOrProblems() async {
        let rig = RemoteFixture()
        defer { rig.cleanup() }
        let tool = rig.make()
        tool.start()
        rig.update?(.waiting)
        rig.update?(.settling)
        #expect(rig.journal.items.isEmpty)
        rig.update?(.failed)
        #expect(tool.remote.warning && tool.summary.health == .needsAttention)
        #expect(rig.journal.items.first?.kind == .warning)
        rig.update?(.mirrored)
        rig.update?(.mirrored)
        #expect(rig.journal.items.count == 2 && tool.summary.label == "内建屏镜像 UU")
        rig.update?(.idle)
        #expect(!tool.remote.warning && tool.summary.health == .inactive)
        await tool.stop()
    }

    @Test func brokenSettingsAndFailedWritesNeverForceAutomation() async throws {
        let rig = RemoteFixture()
        defer { rig.cleanup() }
        let file = rig.context.directory.appendingPathComponent("uu-display.json")
        try FileManager.default.createDirectory(at: rig.context.directory, withIntermediateDirectories: true)
        try Data("invalid".utf8).write(to: file)
        let tool = rig.make()
        tool.start()
        #expect(tool.remote.warning && !tool.remote.enabled && rig.starts == 0)
        tool.remote.setEnabled(true)
        #expect(tool.remote.enabled && !tool.remote.warning && rig.starts == 1)
        try FileManager.default.removeItem(at: file)
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
        tool.remote.setEnabled(false)
        #expect(!tool.remote.enabled && tool.remote.warning && rig.stops == 1)
        tool.remote.setEnabled(true)
        #expect(!tool.remote.enabled && tool.remote.warning && rig.starts == 1)
        await tool.stop()
    }

    #if DEBUG
        @Test func fixtureDoesNotInspectOrConfigureRealDisplays() async {
            let rig = RemoteFixture()
            defer { rig.cleanup() }
            let tool = rig.make()
            tool.loadFixture("controlled")
            tool.start()
            #expect(tool.remote.status == .mirrored)
            tool.remoteBinding.wrappedValue = false
            tool.remoteBinding.wrappedValue = true
            #expect(rig.starts == 0 && rig.stops == 0 && !FileManager.default.fileExists(atPath: rig.root.path))
            await tool.stop()
        }
    #endif
}
