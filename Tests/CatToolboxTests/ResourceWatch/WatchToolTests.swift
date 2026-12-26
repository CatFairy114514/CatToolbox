import Foundation
import Testing
import ToolboxKit

@testable import CatToolbox

@MainActor
private final class LocalNoticeSink: WatchNotifying {
    var access = WatchPermission.allowed
    var fail = false
    var asked = 0
    var sent: [WatchNotice] = []
    func permission() async -> WatchPermission { access }
    func request() async -> WatchPermission {
        asked += 1
        access = .denied
        return access
    }
    func deliver(_ notice: WatchNotice) async throws {
        if fail { throw SampleIssue.temporary }
        sent.append(notice)
    }
}

@MainActor
private final class WatchHarness {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let sink = LocalNoticeSink()
    var requested = 0
    var sample = WatchFixture.sample()
    var tick: Double = 0
    var block = false
    var pending: [CheckedContinuation<Void, Never>] = []
    var destinations: [String] = []

    func build() -> ResourceWatchTool {
        let context = ToolContext(
            descriptor: ResourceWatchTool.info, root: root, journal: ActivityJournal(directory: root)
        ) { [weak self] in self?.destinations.append($0) }
        let source = WatchSource(
            sample: { [self] in await next() },
            now: { [self] in WatchFixture.start.addingTimeInterval(tick) }, tick: { [self] in tick },
            interval: nil, observeSleep: false)
        return ResourceWatchTool(context: context, source: source, notifier: sink)
    }

    func next() async -> ResourceSample {
        let data = sample
        requested += 1
        if block { await withCheckedContinuation { pending.append($0) } }
        return data
    }

    func cleanup() {
        for reply in pending { reply.resume() }
        pending.removeAll()
        try? FileManager.default.removeItem(at: root)
    }
}

@MainActor
struct WatchToolTests {
    typealias F = WatchFixture

    private func waitUntil(_ condition: () -> Bool) async throws {
        let end = ContinuousClock.now.advanced(by: .seconds(2))
        while !condition(), ContinuousClock.now < end { try await Task.sleep(for: .milliseconds(5)) }
        try #require(condition())
    }

    @Test func protectedBackgroundProcessesKeepMonitoringWithHonestCoverage() async throws {
        let h = WatchHarness()
        defer { h.cleanup() }
        let exited = ProcessReading(pid: 6, start: nil, name: nil, footprint: nil, issue: .exited)
        let readable = F.process(3, 4_000_000)
        let protected = F.process(4, nil)
        h.sample = F.sample(rows: [readable, protected, exited])
        let tool = h.build()
        tool.start()
        tool.setEnabled(true)
        try await waitUntil { tool.sampleCount == 1 }
        let point = try #require(tool.point)
        #expect(point.incomplete && point.focusComplete && point.focusLabel == "未运行")
        #expect(point.readable == 1 && point.count == 2 && point.denied == 1)
        #expect(point.coverageLabel.contains("1/2") && point.coverageLabel.contains("1 个权限受限"))
        #expect(tool.stateText == "监测中" && tool.riskText == "可读指标未见异常")
        #expect(tool.summary.health == .active && tool.symbol == WatchLevel.clear.symbol)
        #expect(tool.hint.contains("可读进程") && tool.book.items.isEmpty)

        let unknown = ProcessReading(pid: 5, start: nil, name: nil, footprint: nil, issue: .denied)
        let cases: [(ResourceSample, String)] = [
            (F.sample(rows: [readable, F.service(1, nil)]), "重点服务受限"),
            (F.sample(rows: [readable, unknown]), "重点服务受限"),
            (F.sample(rows: [protected]), "进程待复测"),
            (F.sample(rows: nil), "进程待复测"),
            (F.sample(disk: nil), "磁盘待复测"),
            (F.sample(swap: nil), "交换待复测"),
            (F.sample(swap: nil, rows: nil), "部分指标不可用"),
            (F.sample(disk: nil, swap: nil, rows: nil), "采样失败"),
            (F.sample(rows: [readable, protected]), "监测中"),
        ]
        for (index, test) in cases.enumerated() {
            h.tick += 60
            h.sample = test.0
            tool.measure()
            try await waitUntil { tool.sampleCount == index + 2 }
            #expect(tool.stateText == test.1)
            #expect(tool.summary.health == (test.1 == "监测中" ? .active : .standby))
            #expect(tool.book.items.isEmpty && h.sink.sent.isEmpty && h.sink.asked == 0)
        }
        await tool.stop()
    }

    @Test func protectedRowsNeverClearARealUnresolvedWarning() async throws {
        let h = WatchHarness()
        defer { h.cleanup() }
        let tool = h.build()
        let readable = F.process(3, 3_000_000)
        let protected = F.process(4, nil)
        h.sample = F.sample(rows: [readable, protected, F.service(1, 3 * F.gb)])
        tool.start()
        tool.setEnabled(true)
        try await waitUntil { tool.sampleCount == 1 }
        #expect(tool.level == .yellow && tool.summary.health == .needsAttention)
        let original = try #require(tool.book.active)
        #expect(original.incomplete)
        h.tick = 60
        h.sample = F.sample(rows: [readable, protected, F.service(1, nil)])
        tool.measure()
        try await waitUntil { tool.sampleCount == 2 }
        #expect(tool.book.active?.id == original.id && tool.book.active?.unknown == true)
        #expect(tool.riskText == "上次异常，当前未知" && tool.stateText == "重点服务受限")
        #expect(tool.summary.health == .needsAttention)
        await tool.stop()
    }

    @Test func t06PermissionIsOptInAndUnavailableBannersDoNotHideIncidents() async throws {
        let h = WatchHarness()
        defer { h.cleanup() }
        h.sink.access = .undecided
        let tool = h.build()
        tool.start()
        tool.start()
        #expect(!tool.isEnabled && h.requested == 0 && tool.point == nil)
        #expect(tool.stateText == "已关闭" && !tool.settings.notifications)
        tool.setEnabled(true)
        #expect(tool.riskText == "风险待确认")
        try await waitUntil { tool.sampleCount == 1 }
        #expect(h.sink.asked == 0 && h.sink.sent.isEmpty)
        tool.setNotifications(true)
        try await waitUntil { tool.permission == .denied }
        tool.setNotifications(false)
        tool.setNotifications(true)
        h.tick = 60
        h.sample = F.sample(disk: F.gb, swap: nil, rows: nil)
        tool.measure()
        try await waitUntil { tool.notificationNote != nil }
        #expect(tool.level == .red && h.sink.asked == 1 && h.sink.sent.isEmpty)
        #expect(tool.stateText == "部分指标不可用" && tool.book.items.count == 1)
        h.tick = 151
        #expect(tool.stale && tool.stateText == "数据已过期")
        #expect(tool.level == .clear && tool.riskText.contains("未知"))
        await tool.stop()
    }

    @Test func t06PrivateMergedNoticeAndClickRouting() async throws {
        let h = WatchHarness()
        defer { h.cleanup() }
        let tool = h.build()
        tool.start()
        tool.setNotifications(true)
        h.sample = F.sample(disk: 4 * F.gb, swap: 10 * F.gb, rows: [F.service(1, 3 * F.gb)])
        tool.setEnabled(true)
        try await waitUntil { h.sink.sent.count == 1 }
        let event = try #require(tool.book.active)
        let notice = try #require(h.sink.sent.first)
        #expect(notice.title.contains("红色紧急") && notice.title.contains("4.00 GB"))
        #expect(!notice.body.contains(ResourceReader.targets[0]))
        #expect(!notice.body.contains(ResourceReader.targets[1]))
        let route = try #require(WatchRoute(notice.route.identifier))
        #expect(route == .event(event.id))
        #expect(WatchRoute("other." + event.id.uuidString) == nil)
        #expect(WatchRoute("resource-watch.bad") == nil)
        let router = WatchAlertRouter()
        router.open = { tool.show($0) }
        router.handle(route)
        #expect(tool.page == .detail(event.id) && h.destinations == ["resources"])
        tool.page = .history
        router.handle(route)
        #expect(tool.page == .detail(event.id) && h.destinations.count == 2)
        #expect(tool.book.items.first?.causes.count == 3)
        tool.sendTest()
        try await waitUntil { h.sink.sent.count == 2 }
        #expect(h.sink.sent.last == .test && WatchNotice.test.title.contains("测试"))
        #expect(tool.book.items.count == 1)
        router.handle(.test)
        #expect(tool.page == nil && h.destinations.count == 3)
        h.sink.fail = true
        tool.sendTest()
        try await waitUntil { tool.notificationNote?.contains("未能") == true }
        tool.setNotifications(false)
        tool.sendTest()
        #expect(h.sink.sent.count == 2 && tool.isEnabled)
        await tool.stop()
    }

    @Test func t07StopWakeReopenAndDeduplication() async throws {
        let h = WatchHarness()
        defer { h.cleanup() }
        h.sample = F.sample(disk: 3 * F.gb)
        let original = h.build()
        original.start()
        original.setNotifications(true)
        original.setEnabled(true)
        try await waitUntil { h.sink.sent.count == 1 }
        let id = try #require(original.book.active?.id)
        await original.stop()
        let reopened = h.build()
        reopened.start()
        try await waitUntil { reopened.sampleCount == 1 }
        #expect(reopened.book.active?.id == id && h.sink.sent.count == 1)
        reopened.refresh(.presentation)
        reopened.prepareForSleep()
        #expect(reopened.sleeping && reopened.stale)
        h.tick += 600
        reopened.refresh(.wake)
        reopened.refresh(.wake)
        try await waitUntil { reopened.sampleCount == 2 }
        #expect(h.requested == 3 && reopened.point?.windowCount == 1 && reopened.level == .red)
        #expect(h.sink.sent.count == 1)
        reopened.clearHistory()
        #expect(reopened.book.active?.id == id)
        reopened.setEnabled(false)
        #expect(reopened.point == nil && reopened.settings.notifications)
        reopened.clearHistory()
        #expect(reopened.book.items.isEmpty)
        await reopened.stop()
        let off = h.build()
        off.start()
        #expect(!off.isEnabled && off.sampleCount == 0 && off.book.items.isEmpty)
        await off.stop()
    }

    @Test func t07LateMeasurementsCannotWriteAfterStop() async throws {
        let h = WatchHarness()
        defer { h.cleanup() }
        h.block = true
        h.sample = F.sample(disk: 1_000_000)
        let tool = h.build()
        tool.start()
        tool.setNotifications(true)
        tool.setEnabled(true)
        tool.refresh(.manual)
        tool.measure()
        try await waitUntil { h.pending.count == 1 }
        tool.setEnabled(false)
        h.block = false
        h.sample = F.sample()
        tool.setEnabled(true)
        try await waitUntil { tool.sampleCount == 1 }
        h.pending.removeFirst().resume()
        try await Task.sleep(for: .milliseconds(25))
        #expect(tool.point?.disk == 30 * F.gb && tool.sampleCount == 1)
        #expect(h.sink.sent.isEmpty && tool.book.items.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: tool.book.file.path))
        await tool.stop()
        tool.measure()
        #expect(h.requested == 2)
    }

    @Test func t07PreviewStatusAndLegacyLayout() throws {
        let h = WatchHarness()
        defer { h.cleanup() }
        let host = CatToolbox.Host(directory: h.root, mock: "watch-urgent")
        host.start()
        let watch = try #require(host.registry.module("resources") as? ResourceWatchTool)
        #if DEBUG
            #expect(watch.preview && watch.level == .red && watch.point?.disk == 4_380_000_000)
            #expect(watch.book.items.count == 1)
            #expect(host.registry.quickAlert != nil)
            host.togglePin("resources", value: false)
            #expect(host.registry.quickAlert == nil)
            host.togglePin("resources", value: true)
            #expect(host.registry.quickAlert != nil)
            watch.setEnabled(false)
            #expect(host.registry.quickAlert == nil)
        #endif
        watch.sendTest()
        #expect(!FileManager.default.fileExists(atPath: watch.book.file.path))
        #expect(!FileManager.default.fileExists(atPath: watch.context.storage.file.path))
    }

    @Test func upgradeFromFourToolsPreservesPersonalLayoutWithoutOptingIn() throws {
        let h = WatchHarness()
        defer { h.cleanup() }
        let storage = SettingsStore(file: h.root.appendingPathComponent("layout.json"))
        var existing = ToolLayout()
        existing.merge([ClipboardTool.info, CampusTool.info, NetworkTool.info, AwakeTool.info])
        existing.shift("network", by: -1)
        existing.show("awake", false)
        existing.show("campus", false)
        try storage.write(existing)
        let host = CatToolbox.Host(directory: h.root, mock: "ready")
        let watch = try #require(host.registry.module("resources") as? ResourceWatchTool)
        #expect(host.registry.layout.order == existing.order + ["resources", "scenes"])
        #expect(host.registry.layout.visible == existing.visible + ["resources", "scenes"])
        #expect(host.registry.quickAlert == nil)
        #expect(!watch.isEnabled && !watch.settings.notifications && watch.sampleCount == 0)
        #expect(!FileManager.default.fileExists(atPath: watch.context.directory.path))
        #expect(storage.read(ToolLayout.self) == existing)
        host.togglePin("resources", value: false)
        let next = CatToolbox.Host(directory: h.root, mock: "ready")
        #expect(next.registry.layout.visible == existing.visible + ["scenes"])
    }

    @Test func t06UnwritableSettingsAndHistoryStillPermitInMemoryWarning() async throws {
        let h = WatchHarness()
        defer { h.cleanup() }
        // A regular file at our temporary root makes child writes fail without filling any volume.
        try Data([1]).write(to: h.root)
        let watch = h.build()
        watch.start()
        h.sample = F.sample(disk: 2 * F.gb, swap: nil, rows: nil)
        watch.setNotifications(true)
        watch.setEnabled(true)
        try await waitUntil { h.sink.sent.count == 1 }
        #expect(watch.book.failed && watch.settingFailed && watch.level == .red)
        #expect(watch.book.writeAttempts == 1 && watch.book.items.count == 1)
        #expect(h.sink.sent[0].title.contains("2.00 GB"))
        #expect(!h.sink.sent[0].body.contains("交换"))
        watch.setEnabled(false)
        h.tick = 1500
        await watch.stop()
        #expect(watch.book.writeAttempts == 1 && watch.point == nil)
        #expect(try Data(contentsOf: h.root) == Data([1]))
    }
}
