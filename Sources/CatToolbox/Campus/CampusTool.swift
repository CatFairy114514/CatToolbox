import AppKit
import Foundation
import Network
import Observation
import SwiftUI
import ToolboxKit

struct CampusSettings: Codable, Equatable {
    var enabled = false
    var hasAccount = false
    // A missing marker means the account may still belong to a pre-1.2.7 build.
    var silentAccount: Bool?
    var vaultVersion: Int?
    var allowHTTP = false
    // Earlier versions only asked for consent on the two SDTEC networks.
    var cmccHTTPConsent: Bool?

    var needsCMCCConsent: Bool { allowHTTP && cmccHTTPConsent != true }

    func allowsHTTP(for ssid: String) -> Bool {
        guard hasAccount, allowHTTP else { return false }
        return CampusLink.sdtecNames.contains(ssid)
            || (cmccHTTPConsent == true && CampusLink.cmccNames.contains(ssid))
    }

    // Optional for compatibility with preferences written before 1.2.3.
    var clearOnLimit: Bool?
    var clearsFullList: Bool { clearOnLimit ?? true }
    var quiet = true
    var showBanner = true
    var attempts = CampusAttempts()
}

enum CampusStatus: Equatable {
    case off, waiting, permission, manual
    case working(CampusProgress)
    case online, otherRoute
    case detected(CampusGate)
    case problem(CampusIssue)

    var summary: ToolSummary {
        switch self {
        case .off: ToolSummary(.inactive, "未开启")
        case .waiting: ToolSummary(.standby, "等待校园 Wi‑Fi")
        case .manual: ToolSummary(.paused, "已交给浏览器")
        case .permission: ToolSummary(.needsAttention, "需要 Wi‑Fi 名称权限")
        case .working(let step): ToolSummary(.standby, step.label)
        case .online: ToolSummary(.active, "校园网已连接")
        case .otherRoute: ToolSummary(.standby, "校园网非默认出口")
        case .detected(let gate): ToolSummary(.standby, gate == .first ? "需要统一认证" : "需要网关认证")
        case .problem(let issue):
            switch issue {
            case .routeUnavailable: ToolSummary(.needsAttention, "系统网络不可用")
            case .partialAccess: ToolSummary(.needsAttention, "部分网站不可达")
            case .needsHTTP: ToolSummary(.needsAttention, "等待 HTTP 授权")
            case .deviceLimit, .boundDevices: ToolSummary(.needsAttention, "在线设备已满")
            case .releaseFailed: ToolSummary(.needsAttention, "设备下线未完成")
            default: ToolSummary(.needsAttention, "需要检查")
            }
        }
    }

    var busy: Bool {
        if case .working = self { return true }
        return false
    }
}

@MainActor
@Observable
final class CampusTool: ToolboxModule {
    static let info = ToolDescriptor(id: "campus", name: "校园网", symbol: "graduationcap", pinByDefault: true)
    let descriptor = CampusTool.info
    private let context: ToolContext
    private let monitor = CampusMonitor()
    private let pulse = ToolPulse()
    private let vault = CampusVault()
    let banner = CampusBanner()
    @ObservationIgnored weak var diagnostics: NetworkTool?
    var diagnosticAccess: NetworkSnapshot.CampusAccess {
        guard started, authorized else { return .unapproved }
        if manualLink != nil { return .manual }
        if editingKeychain || status.busy || task != nil || sleeping { return .busy }
        return .available
    }
    private(set) var settings: CampusSettings
    private(set) var status: CampusStatus = .off
    private(set) var authorized = false
    private(set) var currentSSID: String?
    private(set) var lastCheck: Date?
    private(set) var registrationProblem = false
    private(set) var settingProblem = false
    private(set) var editingKeychain = false
    private(set) var accountReadiness: CampusVault.Readiness = .unknown
    var showAccount = false
    var accountError: String?
    @ObservationIgnored private var started = false
    @ObservationIgnored private var sleeping = false
    @ObservationIgnored private var readOnly = false
    @ObservationIgnored private var link: CampusLink?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var runner: CampusRunner?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var fallback: Task<Void, Never>?
    @ObservationIgnored private var announced = false
    @ObservationIgnored private var quietUntil: Date = .distantPast
    @ObservationIgnored private var manualLink: CampusLink?
    @ObservationIgnored private var manualProbe: Task<Void, Never>?
    @ObservationIgnored private var lastManualProbe: Date = .distantPast
    @ObservationIgnored private var lastWake: Date = .distantPast
    @ObservationIgnored private var lastProbe: Date = .distantPast
    @ObservationIgnored private var lastRoute: CampusSystemPath?
    @ObservationIgnored private var notice: CampusIssue?

    init(context: ToolContext) {
        self.context = context
        settings = context.storage.read(CampusSettings.self) ?? CampusSettings()
        if !settings.hasAccount {
            settings.enabled = false
            settings.allowHTTP = false
        }
    }

    var summary: ToolSummary {
        if !isEnabled && !status.busy { return ToolSummary(.inactive, settings.hasAccount ? "未开启" : "待设置") }
        return status.summary
    }
    var isEnabled: Bool { settings.enabled && settings.hasAccount }
    var canRetry: Bool { isEnabled && authorized && !status.busy }
    var hasPendingAttempt: Bool { settings.attempts.reserved != nil }

    #if DEBUG
        func loadFixture(_ name: String) {
            guard !started else { return }
            authorized = ["campus-online", "phone", "partial", "login"].contains(name)
            if name.hasPrefix("controls") {
                settings.hasAccount = true
                settings.enabled = true
                authorized = true
                status = .online
            }
        }
    #endif

    func start() {
        guard !started else { return }
        started = true
        monitor.change = { [weak self] event in self?.changed(event) }
        monitor.prepare()
        syncMonitoring()
    }

    func stop() async {
        started = false
        invalidate()
        pulse.stop()
        monitor.stop()
        monitor.change = { _ in }
    }

    func refresh(_ reason: RefreshReason) {
        guard started else { return }
        if reason == .wake {
            guard sleeping || Date().timeIntervalSince(lastWake) > 4 else { return }
            sleeping = false
            manualLink = nil
            lastWake = Date()
            if isEnabled && authorized {
                sample(force: true, notify: true)
            }
        } else if reason == .manual && isEnabled {
            sample(force: true, notify: true)
        } else if reason == .presentation && authorized != monitor.authorized {
            syncMonitoring()
        } else if reason == .presentation && isEnabled && authorized {
            sample(force: Date().timeIntervalSince(lastProbe) > 12)
        }
    }

    func openDetails() { context.openDetails() }

    func setEnabled(_ value: Bool) {
        if value && !settings.hasAccount {
            openDetails()
            showAccount = true
            return
        }
        guard settings.enabled != value else { return }
        if !value {
            invalidate()
            monitor.stop()
            pulse.stop()
        } else if readOnly {
            invalidate()
        }
        manualLink = nil
        var next = settings
        next.enabled = value
        guard save(next) else {
            if !value {
                settings.enabled = false
                status = .off
            }
            return
        }
        context.record(value ? "已开启校园网自动登录。" : "已关闭校园网自动登录。", kind: .setting)
        syncMonitoring()
        if started && value && !authorized { monitor.askForAccess() }
    }

    func setHTTP(_ value: Bool) {
        guard settings.hasAccount, settings.allowHTTP != value || settings.needsCMCCConsent else { return }
        if !value { invalidate() }
        manualLink = nil
        var next = settings
        next.allowHTTP = value
        next.cmccHTTPConsent = value
        guard save(next) else {
            if !value { settings.allowHTTP = false }
            return
        }
        context.record(value ? "已允许第二站使用 HTTP。" : "已关闭第二站 HTTP 登录。", kind: .setting)
        if isEnabled && authorized { sample(force: true, notify: true) }
    }

    func setClearOnLimit(_ value: Bool) {
        guard settings.clearsFullList != value else { return }
        var next = settings
        next.clearOnLimit = value
        guard save(next) else {
            if !value { settings.clearOnLimit = false }
            return
        }
        context.record(value ? "设备满时将下线所有可下线设备。" : "已关闭设备满时自动下线。", kind: .setting)
    }

    func setQuiet(_ value: Bool) {
        var next = settings
        next.quiet = value
        if save(next) && started { registrationProblem = !monitor.setQuiet(isEnabled && value && authorized) }
    }

    func setBanner(_ value: Bool) {
        var next = settings
        next.showBanner = value
        if save(next) && !value { banner.dismiss() }
    }

    func requestAccess() {
        guard started else { return }
        monitor.askForAccess()
    }

    func verifyAccount() async {
        guard started, settings.hasAccount, !editingKeychain, !showAccount else { return }
        let previous = settings.vaultVersion
        let state = await vault.readiness(allowLegacy: previous != 3, versionTwo: settings.silentAccount == true)
        guard started, settings.hasAccount, !editingKeychain, settings.vaultVersion == previous else { return }
        accountReadiness = state
        if state == .ready && previous != 3 {
            var next = settings
            next.vaultVersion = 3
            if save(next), status == .problem(.keychain), canRetry { sample(force: true, notify: true) }
        }
    }

    func migrateAccount() async {
        guard started, settings.hasAccount, settings.vaultVersion != 3, accountReadiness == .legacy,
            !editingKeychain, !status.busy, !showAccount
        else { return }
        invalidate()
        editingKeychain = true
        defer {
            editingKeychain = false
            if started { syncMonitoring() }
        }
        do { try await vault.migrate(versionTwo: settings.silentAccount == true) } catch {
            accountError = "未完成迁移。也可以点「更新账号」，直接保存校园账号。"
            return
        }
        var next = settings
        next.vaultVersion = 3
        guard save(next) else { return }
        accountReadiness = .ready
        accountError = nil
        context.record("已迁移校园账号，静默读取验证通过。", kind: .setting)
    }

    func storeAccount(name: String, password: String) async -> Bool {
        guard started, !editingKeychain else { return false }
        guard let account = CampusAccount(name: name, password: password) else {
            accountError = "请填写有效的校园账号和密码。"
            return false
        }
        invalidate()
        editingKeychain = true
        defer {
            editingKeychain = false
            if started { syncMonitoring() }
        }
        do { try await vault.save(account) } catch {
            accountError = "钥匙串未通过静默读写验证，请解锁后再试。"
            return false
        }
        var next = settings
        manualLink = nil
        next.hasAccount = true
        next.vaultVersion = 3
        accountReadiness = .ready
        next.enabled = true
        next.attempts.retry()
        guard save(next) else {
            accountError = "账号已存入钥匙串，工具设置保存失败。"
            return false
        }
        accountError = nil
        context.record("已更新校园账号并开启自动登录。", kind: .setting)
        showAccount = false
        if !authorized { monitor.askForAccess() }
        return true
    }

    func deleteAccount() async {
        guard started, !editingKeychain else { return }
        invalidate()
        editingKeychain = true
        defer {
            editingKeychain = false
            if started { syncMonitoring() }
        }
        do { try await vault.remove() } catch {
            accountError = "未能从钥匙串移除账号。"
            return
        }
        var next = settings
        manualLink = nil
        next.hasAccount = false
        next.silentAccount = nil
        next.vaultVersion = nil
        accountReadiness = .unknown
        next.enabled = false
        next.allowHTTP = false
        next.cmccHTTPConsent = nil
        next.attempts.retry()
        if !save(next) { settings = next }
        accountError = nil
        context.record("已移除校园账号并停用自动登录。", kind: .setting)
    }

    func retry() {
        guard started, canRetry else { return }
        manualLink = nil
        var next = settings
        next.attempts.retry()
        notice = nil
        guard save(next) else { return }
        sample(force: true, notify: true)
    }

    /// A foreground diagnostic never reads the vault, launches WebKit or
    /// registers itself with the system captive network assistant.
    func diagnose() {
        guard started, authorized, !status.busy, !isEnabled else { return }
        readOnly = true
        status = .working(.checking)
        syncMonitoring()
        if readOnly && task == nil {
            fallback?.cancel()
            fallback = Task { [weak self] in
                try? await Task.sleep(for: .seconds(4))
                guard let self, !Task.isCancelled, self.readOnly, self.task == nil else { return }
                self.finishDiagnostic(.waiting)
            }
        }
    }

    private func finishDiagnostic(_ value: CampusStatus) {
        readOnly = false
        fallback?.cancel()
        fallback = nil
        monitor.stop()
        pulse.stop()
        task = nil
        link = nil
        status = value
    }

    func manualLogin() {
        guard started, authorized, let network = CampusLink.current() else { return }
        manualLink = network
        invalidate()
        quietUntil = .distantPast
        status = .manual
        NSWorkspace.shared.open(CampusPolicy.entry)
    }

    private func save(_ value: CampusSettings) -> Bool {
        do {
            try context.storage.write(value)
            settings = value
            settingProblem = false
            return true
        } catch {
            settingProblem = true
            context.record("未能保存校园网设置。", kind: .warning)
            return false
        }
    }

    private func syncMonitoring() {
        guard started else { return }
        authorized = monitor.authorized
        guard authorized && (isEnabled || readOnly) else {
            invalidate()
            monitor.stop()
            pulse.stop()
            status = isEnabled ? .permission : .off
            currentSSID = nil
            return
        }
        registrationProblem = !monitor.setQuiet(isEnabled && settings.quiet)
        monitor.start()
        if isEnabled && !pulse.running {
            pulse.start(every: .seconds(15), immediately: false) { [weak self] in self?.sample() }
        }
        sample(force: true, notify: true)
    }

    private func changed(_ event: CampusMonitor.Event) {
        guard started else { return }
        switch event {
        case .access:
            if authorized != monitor.authorized { syncMonitoring() }
        case .network: if !editingKeychain { sample() }
        case .sleep:
            sleeping = true
            if readOnly {
                monitor.stop()
                sleeping = false
            }
            invalidate()
            status = isEnabled ? .waiting : .off
            currentSSID = nil
        case .assistant:
            if !editingKeychain { sample() }
            if isEnabled && settings.quiet && Date() < quietUntil, let link { monitor.hideAssistant(on: link) }
        }
    }

    private func invalidate() {
        generation &+= 1
        manualProbe?.cancel()
        manualProbe = nil
        lastManualProbe = .distantPast
        task?.cancel()
        task = nil
        runner?.cancel()
        runner = nil
        fallback?.cancel()
        fallback = nil
        link = nil
        lastRoute = nil
        readOnly = false
        announced = false
        quietUntil = .distantPast
        banner.dismiss()
    }

    private func sample(force: Bool = false, notify: Bool = false) {
        guard started, !sleeping, !editingKeychain, authorized, isEnabled || readOnly else { return }
        guard let network = CampusLink.current(), let interface = monitor.interface,
            network.name == interface.name
        else {
            if readOnly {
                if task != nil {
                    invalidate()
                    finishDiagnostic(.waiting)
                }
                return
            }
            manualLink = nil
            if task != nil || link != nil || manualProbe != nil { invalidate() }
            currentSSID = nil
            status = .waiting
            return
        }
        if manualLink == network && !readOnly {
            checkManualLogin(network, interface: interface)
            return
        }
        if manualProbe != nil { invalidate() }
        manualLink = nil
        let changed = network != link
        if changed {
            if link != nil { invalidate() }
            link = network
            currentSSID = network.ssid
            lastCheck = nil
            notice = nil
        }
        guard task == nil else { return }
        let now = Date()
        let route = CampusSystemPath.current
        let routeChanged = lastRoute != route
        let interval: TimeInterval = status == .online || status == .otherRoute ? 60 : 30
        let timeToCheck = now.timeIntervalSince(lastProbe) >= interval || now < lastProbe
        guard changed || routeChanged || force || timeToCheck else { return }
        lastRoute = route
        let diagnostic = readOnly
        if !diagnostic && (changed || notify) {
            quietUntil = now.addingTimeInterval(35)
            if settings.quiet { monitor.hideAssistant(on: network) }
        }
        announced = !diagnostic && (changed || notify || routeChanged)
        if notify && !diagnostic { notice = nil }
        if diagnostic || announced { progress(.checking) }
        lastProbe = now
        generation &+= 1
        let token = generation
        task = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(550)) } catch { return }
            guard let self, self.generation == token else { return }
            let transport = CampusTransport(link: network, interface: interface)
            if diagnostic {
                let result = await transport.check()
                let checked = result == .online ? await CampusSystemPath.verify(network) : nil
                guard self.generation == token, self.started, !Task.isCancelled else { return }
                self.lastCheck = Date()
                guard transport.stillCurrent() else {
                    self.finishDiagnostic(.waiting)
                    return
                }
                switch result {
                case .online: self.finishDiagnostic(checked ?? .problem(.routeUnavailable))
                case .login(let gate): self.finishDiagnostic(.detected(gate))
                case .unknown: self.finishDiagnostic(.problem(.unavailable))
                }
            } else {
                await self.connect(transport, token: token)
            }
        }
    }

    // The browser owns the login until HTTPS succeeds. Never open another
    // portal, touch the vault or release devices during this handoff.
    private func checkManualLogin(_ network: CampusLink, interface: NWInterface) {
        let now = Date()
        guard manualProbe == nil, now < lastManualProbe || now.timeIntervalSince(lastManualProbe) >= 12 else {
            return
        }
        lastManualProbe = now
        let token = generation
        manualProbe = Task { [weak self] in
            let transport = CampusTransport(link: network, interface: interface)
            let online = await transport.inspect(includePortal: false).reachability == .online
            let checked = online ? await CampusSystemPath.verify(network) : nil
            guard let self, self.generation == token, !Task.isCancelled else { return }
            self.manualProbe = nil
            guard let checked, self.started, self.isEnabled, self.authorized, self.manualLink == network,
                transport.stillCurrent()
            else { return }
            var next = self.settings
            next.attempts.observe(.online)
            if next != self.settings && !self.save(next) { return }
            self.manualLink = nil
            self.link = network
            self.currentSSID = network.ssid
            self.lastProbe = Date()
            self.lastCheck = self.lastProbe
            self.notice = nil
            self.status = checked
            self.lastRoute = .current
            self.monitor.markOnline(network)
            self.context.record(
                checked.connectionNote, kind: checked.summary.health == .needsAttention ? .warning : .setting)
            if self.settings.showBanner { self.banner.present(checked, ssid: network.ssid) }
        }
    }

    private func connect(_ transport: CampusTransport, token: Int) async {
        let recovery = CampusLimitRecovery(
            permitted: { [weak self] in
                guard let self, self.generation == token, self.started, self.isEnabled,
                    self.settings.clearsFullList, self.settings.attempts.reserved == .second,
                    self.settings.allowsHTTP(for: transport.link.ssid)
                else { return false }
                return transport.stillCurrent()
            },
            probe: { await transport.check() },
            released: { [weak self] in
                self?.context.record("在线设备已满，网关已移除一条在线记录。")
            })
        let engine = CampusRunner(
            transport: transport, vault: vault, allowHTTP: settings.allowsHTTP(for: transport.link.ssid),
            recovery: recovery,
            reserve: { [weak self] gate in
                guard let self, self.generation == token, self.isEnabled,
                    gate == .first || self.settings.allowsHTTP(for: transport.link.ssid)
                else { throw CampusIssue.changed }
                var next = self.settings
                try next.attempts.reserve(gate)
                guard self.save(next) else { throw CampusIssue.limited }
            },
            observed: { [weak self] result in
                guard let self, self.generation == token else { throw CampusIssue.changed }
                var next = self.settings
                next.attempts.observe(result)
                if next != self.settings && !self.save(next) { throw CampusIssue.limited }
                if case .login = result, self.hasPendingAttempt { throw self.notice ?? CampusIssue.limited }
                // Do not restart an unchanged, ambiguous login on a periodic poll.
                if case .login = result, !self.announced, let issue = self.notice,
                    case .navigation = issue
                {
                    throw issue
                }
                if case .login = result, !self.announced, let issue = self.notice,
                    [
                        .ambiguous, .blocked, .challenge, .rejected, .invalidAccount, .gatewayUnavailable,
                        .unexpected, .timedOut, .needsHTTP,
                        .deviceLimit, .boundDevices, .releaseFailed,
                    ].contains(
                        issue)
                {
                    throw issue
                }
            },
            progress: { [weak self] step in
                guard let self, self.generation == token else { return }
                self.progress(step)
            })
        runner = engine
        let result: CampusStatus
        do {
            try await engine.run()
            guard generation == token, !Task.isCancelled, transport.stillCurrent() else {
                throw CampusIssue.changed
            }
            result = await CampusSystemPath.verify(transport.link)
        } catch { result = .problem(error as? CampusIssue ?? .unavailable) }
        guard generation == token, !Task.isCancelled else { return }
        task = nil
        runner = nil
        guard transport.stillCurrent() else {
            invalidate()
            status = .waiting
            currentSSID = nil
            sample()
            return
        }
        lastCheck = Date()
        if lastRoute != .current {
            sample(force: true, notify: true)
            return
        }
        if result == .problem(.needsHTTP) && settings.allowsHTTP(for: transport.link.ssid) {
            sample(force: true, notify: true)
            return
        }
        let different = status != result
        status = result
        var display = announced
        if result == .online || result == .otherRoute {
            if announced || different { monitor.markOnline(transport.link) }
            if announced || notice != nil || different { context.record(result.connectionNote) }
            display = announced || notice != nil
            notice = nil
        } else if case .problem(let issue) = result {
            if issue == .keychain, accountReadiness != .legacy { accountReadiness = .unavailable }
            if issue != notice {
                context.record(issue.message, kind: .warning)
                display = true
            } else {
                display = false
            }
            notice = issue
        }
        if settings.showBanner && display {
            banner.present(result, ssid: transport.link.ssid)
        } else if announced {
            banner.dismiss()
        }
        announced = false
    }

    private func progress(_ step: CampusProgress) {
        if step != .checking && notice == nil { announced = true }
        guard announced || readOnly else { return }
        let next = CampusStatus.working(step)
        guard status != next else { return }
        status = next
        if step == .first { context.record("已取得第一站入口，正在打开统一认证。") }
        if step == .identity { context.record("访客入口已显示，正在选择「我是用户」。") }
        if step == .waitingSSO { context.record("已请求统一认证，等待学校返回结果。") }
        if step == .gateway { context.record("第一站已显示服务选择，正在确认「苏大网关」。") }
        if step == .second { context.record("已识别第二站，正在直接登录。") }
        if step == .verifying && settings.attempts.reserved == .second {
            context.record("已请求第二站登录，正在核验 Wi‑Fi 联网状态。")
        }
        if settings.showBanner && announced, let link { banner.present(next, ssid: link.ssid) }
    }

    func quickView() -> AnyView { AnyView(CampusQuickView(tool: self)) }
    func detailView() -> AnyView { AnyView(CampusDetailView(tool: self)) }
}

extension CampusStatus {
    var connectionNote: String {
        switch self {
        case .online: "校园 Wi‑Fi 直连和系统网页访问均已通过。"
        case .otherRoute: "校园 Wi‑Fi 直连已通过，Mac 正在使用其他默认出口。"
        case .problem(let error): error.message
        default: summary.label
        }
    }
}
