import AppKit
import ClipboardCore
import Observation
import SwiftUI
import ToolboxKit

@MainActor
@Observable
final class ClipboardTool: ToolboxModule {
    static let info = ToolDescriptor(
        id: "clipboard", name: "剪贴板切换", symbol: "doc.on.clipboard.fill",
        observedApplications: ["com.netease.uuremote", "app.uniclipboard.desktop"])
    let descriptor = ClipboardTool.info
    private let context: ToolContext
    private let engine: ClipboardEngine
    private(set) var rules: SwitchRules
    private(set) var report = BridgeReport()
    private(set) var isChecking = false
    private(set) var isActing = false
    private(set) var saveFailed = false
    private(set) var lastNotice: String?
    private(set) var feedbackVersion = 0
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private var job: Task<Void, Never>?
    @ObservationIgnored private var clearNotice: Task<Void, Never>?
    @ObservationIgnored private var pendingRefresh = false
    @ObservationIgnored private var pendingAction: UserAction?
    @ObservationIgnored private var observing = false
    @ObservationIgnored private var presentations = Set<UUID>()
    @ObservationIgnored private var lastPresentationCheck: Date?
    @ObservationIgnored private var userRefresh = false
    @ObservationIgnored private var didStart = false
    #if DEBUG
        @ObservationIgnored var simulated = false
    #endif
    var isEnabled: Bool { rules.enabled }
    var canAct: Bool {
        !isActing && report.selected != nil && !report.blocked && report.lastCheck != nil
    }
    var manual: Bool { report.hold != .none }
    var availableForPause: Bool {
        canAct && (report.selected?.enabled == true || report.owned)
    }
    var isPaused: Bool { report.owned || report.selected?.enabled == false }
    var summary: ToolSummary {
        if saveFailed { return ToolSummary(.needsAttention, "未能保存设置") }
        if report.lastCheck == nil { return ToolSummary(.standby, "正在检测") }
        if let issue = report.issue { return ToolSummary(.needsAttention, issue.label) }
        if report.decision == .waiting { return ToolSummary(.needsAttention, "状态待确认") }
        if !report.global.enabled { return ToolSummary(.inactive, "Unic 已关闭同步") }
        if report.owned {
            switch report.decision {
            case .manual: return ToolSummary(.paused, "手动暂停中")
            case .coolingDown: return ToolSummary(.paused, "即将恢复")
            default: return ToolSummary(.paused, "远控中，已暂停")
            }
        }
        if report.selected?.enabled == false { return ToolSummary(.inactive, "Unic 中已暂停") }
        if !report.global.automatic { return ToolSummary(.standby, "自动发送已关") }
        if report.selected?.textSync == false { return ToolSummary(.standby, "文字同步已关") }
        if report.selected?.online == false { return ToolSummary(.standby, "Windows 离线") }
        return ToolSummary(.active, "同步已开启")
    }
    var remoteLabel: String {
        let uu = report.remote
        if !uu.installed { return "未安装" }
        if uu.inbound == .active && uu.outbound == .active { return "双向远控中" }
        if uu.inbound == .active { return "本机被控中" }
        if uu.outbound == .active { return "本机主控中" }
        if uu.uncertain { return report.lastCheck == nil ? "检测中" : "状态未知" }
        return uu.running ? "未连接" : "未启动"
    }
    var detailMessage: String {
        if saveFailed { return "设置暂时无法保存，请检查磁盘空间。" }
        if let issue = report.issue { return issue.explanation }
        if report.decision == .waiting { return "暂时无法确认 UU 状态，维持当前设置并继续检测。" }
        if !report.global.enabled { return "Unic 的全局同步已关闭。" }
        if report.owned {
            if manual { return "手动暂停结束后，将按当前远控状态决定是否恢复。" }
            if case .coolingDown = report.decision { return "远控已结束，正在等待连接稳定。" }
            return "远控结束后，自动恢复 Unic 同步。"
        }
        if report.selected?.enabled == false { return "在 Unic 中暂停的通道需要从 Unic 恢复。" }
        if !report.global.automatic { return "Unic 的「复制后自动发送」已关闭。" }
        if report.selected?.textSync == false { return "当前设备已在 Unic 中停止同步文字。" }
        if report.selected?.online == false { return "通道已开启，等待 Windows 上线。" }
        if !report.remote.installed { return "未检测到 UU 远程，暂停规则暂时无法生效。" }
        return rules.enabled ? "避免两端重复发送剪贴板内容。" : "仍可手动暂停同步。"
    }

    init(context: ToolContext) {
        self.context = context
        var saved = context.storage.read(SwitchRules.self) ?? SwitchRules()
        saved.validate()
        rules = saved
        engine = ClipboardEngine(directory: context.directory)
    }
    func openDetails() { context.openDetails() }
    func setEnabled(_ value: Bool) {
        change { rules in
            rules.enabled = value
            if value && !rules.whenControlling && !rules.whenControlled {
                rules.whenControlled = true
                rules.whenControlling = true
            }
        }
    }
    func change(_ body: (inout SwitchRules) -> Void) {
        var next = rules
        body(&next)
        next.validate()
        guard next != rules || saveFailed else { return }
        let old = rules
        do {
            try context.storage.write(next)
            rules = next
            saveFailed = false
            if old.enabled != next.enabled {
                context.record(next.enabled ? "已开启远控时自动切换。" : "已关闭远控时自动切换。", kind: .setting)
            } else if old.checkEvery != next.checkEvery {
                context.record("调整为每 \(next.checkEvery) 秒检查一次 UU 状态。", kind: .setting)
            } else if old.recoveryDelay != next.recoveryDelay {
                context.record(
                    next.recoveryDelay == 0 ? "改为断开后立即恢复。" : "断开后等待 \(next.recoveryDelay) 秒再恢复同步。", kind: .setting
                )
            } else {
                context.record("已调整触发暂停的远控方向。", kind: .setting)
            }
            request(force: true)
        } catch {
            saveFailed = true
            context.record("无法保存切换设置，保留上次配置。", kind: .warning)
        }
    }
    func changeDirection(control: Bool, enabled: Bool) {
        change {
            if control { $0.whenControlling = enabled } else { $0.whenControlled = enabled }
            if !$0.whenControlling && !$0.whenControlled { $0.enabled = false }
        }
    }
    func manualPause(seconds: Int?) {
        guard availableForPause else { return }
        let value: ManualPause = seconds.map { .until(Date().addingTimeInterval(Double($0))) } ?? .indefinite
        request(.pause(value), force: true)
    }
    func endPause() {
        guard !isActing && manual else { return }
        request(.pause(.none), force: true)
    }
    func select(_ id: String) {
        guard id != report.selectedID && !isActing else { return }
        request(.select(id), force: true)
    }
    var mayOpenApplications: Bool {
        #if DEBUG
            !simulated
        #else
            true
        #endif
    }

    func openApplication(_ application: RelatedApp) {
        guard mayOpenApplications, let url = application.url else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration()) { _, error in
            if error != nil { Task { @MainActor in self.notice("未能打开 \(application.rawValue)") } }
        }
    }
    enum RelatedApp: String {
        case unic = "Unic"
        case uu = "UU 远程"
        var url: URL? {
            let name = self == .unic ? "UniClipboard" : "UURemote"
            let url = URL(fileURLWithPath: "/Applications/\(name).app")
            return FileManager.default.fileExists(atPath: url.path) ? url : nil
        }
    }
    func start() {
        guard !didStart else { return }
        didStart = true
        observing = true
        request(force: true)
    }
    func visible(_ visible: Bool, from surface: UUID) {
        if visible {
            if presentations.insert(surface).inserted { refresh(.presentation) }
        } else {
            presentations.remove(surface)
        }
    }
    func refresh(_ reason: RefreshReason) {
        if reason == .presentation {
            if let date = lastPresentationCheck, Date().timeIntervalSince(date) < 1 { return }
            lastPresentationCheck = Date()
        }
        if reason == .manual { userRefresh = true }
        request(force: true)
    }
    func stop() async {
        observing = false
        timer?.cancel()
        clearNotice?.cancel()
        #if DEBUG
            if simulated { return }
        #endif
        let last = await engine.stop()
        if last.owned {
            context.record("退出时 Unic 不可用，下次运行将核对暂停状态。", kind: .warning)
        } else if last.events.contains(.resumed) {
            context.record("退出前已恢复 Windows 通道。", kind: .resumed)
        }
    }
    private func schedule() {
        timer?.cancel()
        guard observing else { return }
        var wait = Double(rules.checkEvery)
        if !rules.enabled && !report.owned && !manual && presentations.isEmpty { wait = 30 }
        if let end = report.hold.deadline, end > Date() { wait = min(wait, end.timeIntervalSinceNow + 0.05) }
        if case .coolingDown(let end) = report.decision {
            wait = min(wait, max(0.2, end.timeIntervalSinceNow + 0.06))
        }
        timer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(0.2, wait)), tolerance: .milliseconds(110))
            guard !Task.isCancelled else { return }
            self?.request()
        }
    }
    private func request(_ action: UserAction = .update, force: Bool = false) {
        #if DEBUG
            if simulated {
                simulateAction(action)
                return
            }
        #endif
        guard observing else { return }
        timer?.cancel()
        if action != .update { isActing = true }
        guard job == nil else {
            pendingRefresh = true
            if action != .update { pendingAction = action }
            return
        }
        let ruleSnapshot = rules
        let isVisible = !presentations.isEmpty
        let uu: ProcessState =
            RelatedApp.uu.url == nil
            ? .missing
            : (NSRunningApplication.runningApplications(withBundleIdentifier: "com.netease.uuremote").isEmpty
                ? .stopped : .running)
        if force { isChecking = true }
        let requested = userRefresh
        userRefresh = false
        job = Task { [weak self, engine] in
            let result = await engine.update(
                uu: uu, rules: ruleSnapshot, action: action, force: force, visible: isVisible)
            guard let self, self.observing else { return }
            self.handle(result, checked: requested)
            self.job = nil
            if self.pendingRefresh {
                let next = self.pendingAction ?? .update
                self.pendingAction = nil
                self.pendingRefresh = false
                self.request(next, force: true)
                return
            }
            self.isChecking = false
            self.isActing = false
            self.schedule()
        }
    }
    private func handle(_ result: BridgeReport, checked: Bool) {
        let old = report
        report = result
        for event in result.events {
            switch event {
            case .pausedAutomatically:
                context.record("检测到 UU 远控，已暂停 Unic 同步。", kind: .paused)
            case .pausedManually:
                context.record("已手动暂停与 Windows 之间的同步。", kind: .paused)
            case .resumed:
                context.record("已恢复与 Windows 之间的同步。", kind: .resumed)
            case .preserved:
                context.record("通道已在其他位置修改，保留新的设置。", kind: .setting)
            case .targetChanged:
                context.record("已切换目标 Windows 设备。", kind: .setting)
            case .manualUpdated:
                if case .until(let end) = result.hold {
                    context.record("定时暂停至 \(end.formatted(date:.omitted,time:.shortened))。", kind: .setting)
                } else {
                    context.record("将暂停到手动恢复。", kind: .setting)
                }
            case .manualEnded, .holdExpired:
                if result.decision == .automatic { notice("远控仍在进行，结束后再恢复") }
                context.record(event == .manualEnded ? "已结束手动暂停。" : "定时暂停已结束。", kind: .setting)
            default: break
            }
        }
        if let issue = result.issue, issue != old.issue {
            context.record(issue.explanation, kind: .warning)
            notice(issue.label)
        } else if old.issue != nil && result.issue == nil {
            context.record("已重新获取通道状态。")
        }
        if old.remote.inSession != result.remote.inSession && old.lastCheck != nil && !result.remote.uncertain {
            context.record(result.remote.inSession ? "检测到 UU 远控连接。" : "UU 远控连接已结束。")
        }
        if checked {
            feedbackVersion += 1
            notice(result.issue?.label ?? "状态已更新")
        }
    }
    private func notice(_ message: String) {
        lastNotice = message
        clearNotice?.cancel()
        clearNotice = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.5))
            if !Task.isCancelled { self?.lastNotice = nil }
        }
    }
}

extension BridgeReport {
    var blocked: Bool {
        guard let issue else { return false }
        switch issue {
        case .chooseAfterResume, .externalPause, .changedByUser, .noChange: return false
        default: return true
        }
    }
}
extension BridgeIssue {
    var label: String {
        switch self {
        case .unicMissing: return "未安装 Unic"
        case .unicNotRunning: return "Unic 未运行"
        case .invalidResult: return "不支持的版本"
        case .unavailable, .timedOut: return "暂时无法连接"
        case .writeFailed: return "切换未完成"
        case .differentOwner: return "旧工具仍在运行"
        case .missingLink: return "尚未配对"
        case .multipleTargets, .unknownTarget: return "需选择设备"
        case .badStorage: return "保存失败"
        case .changedByUser: return "保留手动设置"
        case .busy, .chooseAfterResume: return "通道暂停中"
        case .externalPause: return "Unic 中已暂停"
        case .noChange: return "无需更改"
        }
    }
    var explanation: String {
        switch self {
        case .unicMissing: return "未在「应用程序」中找到 UniClipboard。"
        case .unicNotRunning: return "打开 Unic 后，工具箱会自动重新检测。"
        case .invalidResult: return "无法识别应用返回的状态，暂时保留现有设置。"
        case .unavailable, .timedOut: return "暂时无法连接 Unic，稍后会重试。"
        case .writeFailed: return "通道暂未完成切换，将检查真实状态后重试。"
        case .differentOwner: return "已有其他切换程序在运行，已避免重复操作。"
        case .missingLink: return "可在 Unic 的设备管理中配对 Windows 电脑。"
        case .multipleTargets, .unknownTarget: return "请在下方选取需要控制的 Windows 同步通道。"
        case .badStorage: return "未能读写本地设置，暂时不调整同步。"
        case .changedByUser: return "通道已在其他位置修改，本次远控保留手动设置。"
        case .busy, .chooseAfterResume: return "本次暂停结束后即可选择其他设备。"
        case .externalPause: return "该通道已在 Unic 中暂停，工具箱不会擅自恢复。"
        case .noChange: return "设置保持不变。"
        }
    }
}

#if DEBUG
    extension ClipboardTool {
        func loadFixture(_ stage: String) {
            simulated = true
            var s = BridgeReport()
            s.lastCheck = Date()
            s.selectedID = "sample"
            s.remote = RemoteState()
            let paused = ["paused", "manual", "controlled"].contains(stage)
            s.choices = [
                Link(
                    id: "sample", device: "Windows PC", revision: 2, enabled: !paused, online: stage != "offline")
            ]
            s.owned = paused
            switch stage {
            case "paused":
                s.remote.outbound = .active
                s.decision = .automatic
            case "controlled":
                s.remote.inbound = .active
                s.decision = .automatic
            case "manual":
                s.hold = .until(Date().addingTimeInterval(900))
                s.decision = .manual
            case "unknown":
                s.remote = .unknown
                s.decision = .waiting
            case "missing":
                s.selectedID = nil
                s.choices = []
                s.issue = .unicNotRunning
            case "unpaired":
                s.selectedID = nil
                s.choices = []
                s.issue = .missingLink
            case "multiple":
                s.selectedID = nil
                s.choices.append(
                    Link(id: "other", device: "第二台 Windows", revision: 1, enabled: true, online: true))
                s.issue = .multipleTargets
            case "disabled": rules.enabled = false
            default: break
            }
            report = s
        }
        fileprivate func simulateAction(_ action: UserAction) {
            switch action {
            case .pause(let which):
                loadFixture(which == .none ? "ready" : "manual")
                report.hold = which
            case .select(let id):
                report.selectedID = id
                report.issue = nil
            case .update:
                if userRefresh {
                    notice("状态已更新")
                    feedbackVersion += 1
                    userRefresh = false
                }
            }
        }
    }
#endif
