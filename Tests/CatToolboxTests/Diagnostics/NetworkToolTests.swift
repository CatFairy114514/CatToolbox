import Foundation
import Testing
import ToolboxKit

@testable import CatToolbox

@MainActor
private final class ProbeFixture {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    var route = NetworkRoute(ipv4: "en0", ipv6: nil, kind: .wifi, proxies: [])
    var calls = 0
    var captures = 0
    var age: TimeInterval = 0
    var pending: [CheckedContinuation<Void, Never>] = []

    func create(lineOperations: LineOperations? = nil) -> NetworkTool {
        let context = ToolContext(
            descriptor: NetworkTool.info, root: root, journal: ActivityJournal(directory: root), present: { _ in }
        )
        return NetworkTool(
            context: context,
            source: DiagnosticSource(
                capture: { [self] _, _ in await capture() },
                check: { [self] input in await check(input) }),
            lineOperations: lineOperations)
    }

    func capture() -> NetworkSnapshot {
        captures += 1
        return NetworkSnapshot(route: route, access: .unapproved, link: nil, interface: nil)
    }

    func check(_ input: NetworkSnapshot) async -> NetworkReport {
        calls += 1
        let number = calls
        await withCheckedContinuation { pending.append($0) }
        return NetworkReport(
            route: input.route, campus: .noAccess,
            pages: NetworkProbe.sites.map { PageSample(id: $0, check: .passed, milliseconds: number) },
            date: .now.addingTimeInterval(-age))
    }

    func cleanup() {
        for continuation in pending { continuation.resume() }
        pending.removeAll()
        try? FileManager.default.removeItem(at: root)
    }
}

@MainActor
struct NetworkToolTests {
    private func waitUntil(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while !condition(), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        try #require(condition())
    }

    @Test func passiveChangesDoNotConnectOrInitiateLogin() async throws {
        let fixture = ProbeFixture()
        defer { fixture.cleanup() }
        let tool = fixture.create()
        tool.toggle()
        #expect(!tool.running)
        tool.start()
        tool.start()
        tool.refresh(.wake)
        tool.refresh(.presentation)
        try await waitUntil { tool.route != nil }
        #expect(fixture.calls == 0)
        fixture.route = NetworkRoute(ipv4: "en5", ipv6: nil, kind: .iphone, proxies: [])
        tool.refreshConfiguration()
        try await waitUntil { tool.route?.kind == .iphone }
        #expect(tool.summary.label.contains("iPhone USB"))
        #expect(fixture.calls == 0)
        await tool.stop()
        tool.refresh(.manual)
        #expect(!tool.running && tool.route == nil)
    }

    @Test func quickLinesDoNotTriggerProbesOrInterruptADiagnosis() async throws {
        let fixture = ProbeFixture()
        defer { fixture.cleanup() }
        let start = try LineStatus(LinesFixture().read())
        let lines = try LinesFixture().read(start.lines.preferring("phone"))
        let changed = LineStatus(lines, receipt: .init(original: start.lines.order, applied: lines.order))
        let tool = fixture.create(
            lineOperations: .init(
                load: { start }, change: { _ in changed }))
        let token = UUID()
        tool.start()
        tool.lines.setVisible(true, for: .quick(token))
        try await waitUntil { tool.route != nil && tool.lines.status != nil }
        #expect(fixture.calls == 0 && tool.activeRoute.contains("Wi-Fi"))
        tool.diagnose()
        try await waitUntil { !fixture.pending.isEmpty }
        tool.applyQuickLine(.prefer("phone"), before: start, from: token)
        #expect(tool.running && !tool.lines.applying)
        fixture.pending.removeFirst().resume()
        try await waitUntil { tool.report != nil }
        tool.applyQuickLine(.prefer("phone"), before: start, from: token)
        tool.diagnose()
        #expect(tool.lines.applying && !tool.running)
        tool.lines.setVisible(false, for: .quick(token))
        try await waitUntil { !tool.lines.applying }
        #expect(tool.report == nil && fixture.calls == 1 && tool.lines.status == changed)
        // A disconnected preferred phone must not replace the actual Wi-Fi route.
        #expect(tool.activeRoute.contains("Wi-Fi") && !tool.activeRoute.contains("iPhone"))
        #expect(ActivityJournal(directory: fixture.root).items.count == 2)
        await tool.stop()
    }

    @Test func previousRequestCannotReplaceNewerResults() async throws {
        let fixture = ProbeFixture()
        defer { fixture.cleanup() }
        let tool = fixture.create()
        tool.start()
        tool.diagnose()
        tool.diagnose()
        try await waitUntil { fixture.pending.count == 1 }
        tool.cancel()
        #expect(!tool.running && tool.report == nil)
        tool.refresh(.manual)
        try await waitUntil { fixture.pending.count == 2 }
        fixture.pending.removeLast().resume()
        try await waitUntil { tool.report != nil }
        fixture.pending.removeFirst().resume()
        try await Task.sleep(for: .milliseconds(20))
        #expect(tool.report?.pages.first?.milliseconds == 2)
        #expect(fixture.calls == 2)
        let journal = ActivityJournal(directory: fixture.root)
        #expect(journal.items.count == 1 && journal.items.first?.source == "network")
        #expect(journal.items.first?.message == "完成网络诊断，系统网页通过 3/3 项。")
        tool.refresh(.wake)
        #expect(tool.report == nil)
        await tool.stop()
    }

    @Test func concurrentPresentationDoesNotRaceTheScanPreflight() async throws {
        let fixture = ProbeFixture()
        defer { fixture.cleanup() }
        let tool = fixture.create()
        tool.start()
        tool.diagnose()
        tool.refresh(.presentation)
        tool.refreshConfiguration()
        try await waitUntil { !fixture.pending.isEmpty }
        #expect(fixture.captures == 1)
        fixture.pending.removeFirst().resume()
        try await waitUntil { tool.report != nil }
        #expect(fixture.captures == 2 && fixture.calls == 1)
        await tool.stop()
    }

    @Test func changedPathAndOldResultsExpire() async throws {
        let fixture = ProbeFixture()
        defer { fixture.cleanup() }
        let tool = fixture.create()
        tool.start()
        tool.diagnose()
        try await waitUntil { !fixture.pending.isEmpty }
        fixture.route.fingerprint += 1
        fixture.pending.removeFirst().resume()
        try await waitUntil { !tool.running }
        #expect(tool.report == nil && tool.notice?.contains("变化") == true)
        #expect(ActivityJournal(directory: fixture.root).items.isEmpty)
        fixture.age = 301
        tool.diagnose()
        try await waitUntil { !fixture.pending.isEmpty }
        fixture.pending.removeFirst().resume()
        try await waitUntil { tool.report != nil }
        tool.refreshConfiguration()
        try await waitUntil { tool.report == nil }
        #expect(tool.notice?.contains("过期") == true)
        tool.diagnose()
        try await waitUntil { !fixture.pending.isEmpty }
        await tool.stop()
        fixture.pending.removeFirst().resume()
        try await Task.sleep(for: .milliseconds(20))
        #expect(tool.report == nil && !tool.running)
    }

    @Test func campusLinksToTheSharedReadOnlyModule() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let host = CatToolbox.Host(directory: dir, mock: "network-idle")
        host.start()
        let campus = try #require(host.registry.module("campus") as? CampusTool)
        let tool = try #require(host.registry.module("network") as? NetworkTool)
        #expect(tool.campus === campus && campus.diagnostics === tool)
        let before = campus.settings
        host.show = { [weak host] d in if let d { host?.destination = d } }
        campus.diagnostics?.context.openDetails()
        #expect(host.destination == .tool("network"))
        host.refreshPresentation()
        tool.toggle()
        #if DEBUG
            #expect(tool.report?.pages.count == 3)
            #expect(tool.report?.campus == .noAccess)
        #endif
        tool.campus?.openDetails()
        #expect(host.destination == .tool("campus"))
        #expect(campus.settings == before && campus.status == .off)
        #expect(!campus.showAccount && !campus.hasPendingAttempt && !campus.authorized)
        #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("Tools/campus").path))
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["CAT_TEST_LINES"] == "1"))
    func visibleQuickPanelReadsLocalLinesWithoutProbingOrSaving() async throws {
        let fixture = ProbeFixture()
        defer { fixture.cleanup() }
        let journal = ActivityJournal(directory: fixture.root)
        let context = ToolContext(
            descriptor: NetworkTool.info, root: fixture.root, journal: journal,
            present: { _ in Issue.record("Unexpected navigation") })
        let tool = NetworkTool(context: context)
        let panel = UUID()
        tool.start()
        tool.lines.setVisible(true, for: .quick(panel))
        tool.refreshRoute()
        try await waitUntil { tool.route != nil && tool.lines.status != nil && !tool.lines.reading }
        let status = try #require(tool.lines.status)
        #expect(tool.activeRoute == NetworkRoute.current().outletDescription(in: status.lines))
        #expect(try status.lines.sameConfiguration(as: LineInventory.read()))
        #expect(!tool.running && !tool.lines.applying && tool.report == nil && journal.items.isEmpty)
        #expect(
            !FileManager.default.fileExists(
                atPath: context.directory.appendingPathComponent("order-restore.json").path))
        tool.lines.setVisible(false, for: .quick(panel))
        await tool.stop()
    }

    // Explicit, read-only network smoke test. No campus service, Wi-Fi name or credentials.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["CAT_TEST_DIAGNOSTIC"] == "1"))
    func localSystemProbe() async throws {
        let fixture = ProbeFixture()
        defer { fixture.cleanup() }
        let context = ToolContext(
            descriptor: NetworkTool.info, root: fixture.root,
            journal: ActivityJournal(directory: fixture.root), present: { _ in })
        let tool = NetworkTool(context: context)
        tool.start()
        try await waitUntil { tool.route != nil }
        try await Task.sleep(for: .milliseconds(300))
        tool.diagnose()
        let limit = ContinuousClock.now.advanced(by: .seconds(14))
        while tool.running && ContinuousClock.now < limit { try await Task.sleep(for: .milliseconds(50)) }
        let report = try #require(tool.report)
        #expect(report.campus == .noAccess && report.pages.count == 3)
        #expect(report.pages.allSatisfy { $0.milliseconds > 0 })
        print(
            "只读实测", report.route.label, "代理", report.route.proxyLabel, "系统网页", report.passed, "/",
            report.pages.count, report.pages.map(\.check.label))
        await tool.stop()
    }
}
