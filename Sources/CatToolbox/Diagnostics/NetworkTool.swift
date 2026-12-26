import Foundation
import Network
import Observation
import SwiftUI
import ToolboxKit

/// This type has only two operations: observe local configuration and run a one-shot read.
struct DiagnosticSource {
    var capture: @Sendable (NetworkSnapshot.CampusAccess, NWInterface?) async -> NetworkSnapshot
    var check: @Sendable (NetworkSnapshot) async -> NetworkReport
    var watchPaths = false

    static let live = Self(
        capture: NetworkSnapshot.capture,
        check: { input in
            await NetworkProbe().run(route: input.route) { await input.campusCheck() }
        }, watchPaths: true)
}

@MainActor
@Observable
final class NetworkTool: ToolboxModule {
    static let info = ToolDescriptor(id: "network", name: "网络诊断", symbol: "network")
    let descriptor = NetworkTool.info
    let context: ToolContext
    let lines: LineSelection
    let access = LineServiceControl()
    @ObservationIgnored weak var campus: CampusTool?
    @ObservationIgnored private let source: DiagnosticSource
    @ObservationIgnored private var monitors: [NWPathMonitor] = []
    @ObservationIgnored private var wifi: NWInterface?
    @ObservationIgnored private var scan: Task<Void, Never>?
    @ObservationIgnored private var observation: Task<Void, Never>?
    @ObservationIgnored private var settling: Task<Void, Never>?
    @ObservationIgnored private var expiry: Task<Void, Never>?
    @ObservationIgnored private var snapshot: NetworkSnapshot?
    @ObservationIgnored private var started = false
    @ObservationIgnored private var generation = 0
    private(set) var route: NetworkRoute?
    private(set) var report: NetworkReport?
    private(set) var running = false
    private(set) var notice: String?

    init(context: ToolContext, source: DiagnosticSource = .live, lineOperations: LineOperations? = nil) {
        self.context = context
        self.source = source
        lines = LineSelection(operations: lineOperations ?? .live(context.directory))
        lines.didChange = { [weak self] restored, confirmed in
            guard let self else { return }
            self.cancel()
            self.invalidate(nil)
            #if DEBUG
                if self.lines.isFixture { self.route = self.fixtureRoute }
            #endif
            if confirmed {
                self.context.record(restored ? "已恢复网络服务原顺序。" : "已更新首选上网线路。", kind: .setting)
            }
            self.refreshConfiguration()
            self.settling?.cancel()
            guard self.started else { return }
            // Committing priorities and publishing the active default routes are asynchronous.
            self.settling = Task { [weak self] in
                for _ in 0..<2 {
                    do { try await Task.sleep(for: .seconds(1)) } catch { return }
                    guard let self, self.started, !self.lines.applying else { return }
                    self.refreshConfiguration()
                }
            }
        }
    }

    var summary: ToolSummary {
        if running { return ToolSummary(.standby, "正在诊断") }
        if let notice { return ToolSummary(.standby, notice) }
        if let report { return report.conclusion.summary }
        if route?.kind == .iphone { return ToolSummary(.needsAttention, "默认出口为 iPhone USB") }
        return ToolSummary(.standby, "尚未诊断")
    }
    var isEnabled: Bool { running }
    func setEnabled(_ value: Bool) {
        if value { diagnose() } else { cancel() }
    }
    var actionTitle: String { running ? "取消" : report == nil ? "开始诊断" : "重新诊断" }
    func toggle() { setEnabled(!running) }

    var activeRoute: String {
        guard let route else { return "当前出口 · 待获取" }
        return route.outletDescription(in: lines.status?.lines)
    }

    func applyQuickLine(_ goal: LineRequest.Goal, before: LineStatus, from panel: UUID) {
        guard !running, !access.busy else { return }
        lines.applyQuick(goal, before: before, from: panel)
    }

    func start() {
        guard !started else { return }
        started = true
        if source.watchPaths {
            let queue = DispatchQueue(label: "local.fairycat.diagnostic.path", qos: .utility)
            for (monitor, isWiFi) in [
                (NWPathMonitor(), false), (NWPathMonitor(requiredInterfaceType: .wifi), true),
            ] {
                monitors.append(monitor)
                monitor.pathUpdateHandler = { [weak self, weak monitor] path in
                    let interface = path.availableInterfaces.first { $0.type == .wifi }
                    Task { @MainActor in
                        guard let self, self.started, let monitor,
                            self.monitors.contains(where: { $0 === monitor })
                        else { return }
                        if isWiFi { self.wifi = interface }
                        self.refreshConfiguration()
                    }
                }
                monitor.start(queue: queue)
            }
        }
        refreshConfiguration()
    }

    func stop() async {
        started = false
        settling?.cancel()
        settling = nil
        await lines.stop()
        cancel()
        invalidate(nil)
        for monitor in monitors { monitor.cancel() }
        monitors.removeAll()
        observation?.cancel()
        observation = nil
        wifi = nil
        route = nil
    }

    func refresh(_ reason: RefreshReason) {
        guard started else { return }
        if reason == .manual {
            diagnose()
            return
        }
        if reason == .wake {
            let old = report != nil || running
            cancel()
            if old { invalidate("已唤醒，请重新诊断") }
        }
        refreshConfiguration()
    }

    private func capture(checkCampus: Bool = true) async -> NetworkSnapshot {
        // Passive route display does not need a Wi-Fi name. Only recheck it for a current report.
        let access = checkCampus ? (campus?.diagnosticAccess ?? .unapproved) : .unapproved
        return await source.capture(access, wifi)
    }

    /// A view appearing or a path change can invalidate a sample, but never causes a web request.
    func refreshConfiguration() {
        lines.refresh()
        refreshRoute()
    }

    func refreshRoute() {
        // The scan has its own preflight and postflight. A passive sample taken during
        // preflight would lack campus access and could wrongly invalidate that scan.
        guard started, !running || snapshot != nil else { return }
        observation?.cancel()
        observation = Task { [weak self] in
            guard let self, !Task.isCancelled else { return }
            let value = await self.capture(checkCampus: self.snapshot != nil)
            guard self.started, !Task.isCancelled else { return }
            self.route = value.route
            if let old = self.snapshot, !old.sameConnection(as: value) {
                self.cancel()
                self.invalidate("网络已变化，请重新诊断")
            } else if let report = self.report, abs(report.date.timeIntervalSinceNow) >= 300 {
                self.invalidate("结果已过期，请重新诊断")
            }
        }
    }

    private func invalidate(_ message: String?) {
        expiry?.cancel()
        expiry = nil
        report = nil
        snapshot = nil
        notice = message
    }

    func cancel() {
        guard running else { return }
        generation &+= 1
        scan?.cancel()
        scan = nil
        running = false
        invalidate("已取消诊断")
    }

    func diagnose() {
        guard !running, !lines.applying else { return }
        #if DEBUG
            if let demo {
                showFixture(demo)
                return
            }
        #endif
        guard started else { return }
        generation &+= 1
        let token = generation
        observation?.cancel()
        invalidate(nil)
        running = true
        scan = Task { [weak self] in
            guard let self, !Task.isCancelled else { return }
            let before = await self.capture()
            guard self.generation == token, !Task.isCancelled else { return }
            self.route = before.route
            self.snapshot = before
            let result = await self.source.check(before)
            guard self.generation == token, !Task.isCancelled else { return }
            let after = await self.capture()
            guard self.generation == token, !Task.isCancelled else { return }
            self.running = false
            self.scan = nil
            self.route = after.route
            guard before.sameConnection(as: after), result.route == after.route else {
                self.invalidate("网络已变化，请重新诊断")
                return
            }
            self.report = result
            self.context.record("完成网络诊断，系统网页通过 \(result.passed)/\(result.pages.count) 项。")
            self.expiry = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(300)) } catch { return }
                guard let self, self.generation == token else { return }
                self.invalidate("结果已过期，请重新诊断")
            }
        }
    }

    func quickView() -> AnyView { AnyView(NetworkQuickView(tool: self)) }
    func detailView() -> AnyView { AnyView(NetworkDetailView(tool: self)) }

    #if DEBUG
        @ObservationIgnored private var demo: String?

        func loadFixture(_ fixture: String) {
            access.loadFixture(fixture)
            demo = fixture
            lines.loadFixture(fixture)
            if fixture.hasPrefix("controls") || fixture.hasPrefix("scenes") {
                route = fixtureRoute
                report = nil
                return
            }
            if fixture != "network-idle" { showFixture(fixture) }
        }

        private var fixtureRoute: NetworkRoute {
            let active = lines.status?.lines.choices.first { $0.enabled && $0.connected }
            return NetworkRoute(
                ipv4: active?.device, ipv6: demo == "network-split" ? "en7" : nil,
                kind: active?.kind, proxies: [.http, .https, .socks])
        }

        private func showFixture(_ fixture: String) {
            let simulated = fixtureRoute
            route = simulated
            let pages = zip(NetworkProbe.sites, [46, 62, 183]).map { site, ms in
                PageSample(
                    id: site, check: fixture == "partial" && site == .microsoft ? .timeout : .passed,
                    milliseconds: ms)
            }
            let direct: CampusCheck = fixture == "login" ? .direct(.login(.second)) : .direct(.online)
            report = NetworkReport(
                route: simulated, campus: campus?.authorized == true ? direct : .noAccess, pages: pages,
                date: .now)
            notice = nil
        }
    #endif
}
