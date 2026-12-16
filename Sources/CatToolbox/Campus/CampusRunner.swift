import Foundation
import Network

enum CampusProgress: Equatable, Sendable {
    case checking, first, identity, waitingSSO, gateway, second, verifying, clearingDevices, retrying

    var label: String {
        switch self {
        case .checking: "检查 Wi‑Fi 连接"
        case .first: "登录统一身份认证"
        case .identity: "切换到校内用户登录"
        case .waitingSSO: "等待统一认证结果"
        case .gateway: "选择苏大网关"
        case .second: "直接登录上网网关"
        case .verifying: "验证互联网连接"
        case .clearingDevices: "设备已满，正在下线"
        case .retrying: "重新登录上网网关"
        }
    }
}

/// If a click races with a crash, sleep or network loss, the reservation stays on
/// disk. Only a verified next gate, verified internet, new credentials or an
/// explicit retry permits a second submission.
struct CampusAttempts: Codable, Equatable {
    private(set) var reserved: CampusGate?

    mutating func reserve(_ gate: CampusGate) throws {
        guard reserved == nil else { throw CampusIssue.limited }
        reserved = gate
    }

    mutating func observe(_ result: CampusReachability) {
        if result == .online || (result == .login(.second) && reserved == .first) { reserved = nil }
    }

    mutating func retry() { reserved = nil }
}

@MainActor
struct CampusSequence {
    let allowHTTP: Bool
    let current: () -> Bool
    let report: (CampusProgress) -> Void
    let observed: (CampusReachability) throws -> Void
    let probe: () async -> CampusReachability
    let authenticate: (CampusGate) async throws -> CampusReachability

    func run() async throws {
        try ensureCurrent()
        report(.checking)
        var result = await probe()
        for delay in [1, 3] where result == .unknown {
            try ensureCurrent()
            try await Task.sleep(for: .seconds(delay))
            try ensureCurrent()
            result = await probe()
        }
        try ensureCurrent()
        try observed(result)
        for gate in [CampusGate.first, .second] where result == .login(gate) {
            guard gate == .first || allowHTTP else { throw CampusIssue.needsHTTP }
            try ensureCurrent()
            report(gate == .first ? .first : .second)
            result = try await authenticate(gate)
            try ensureCurrent()
            try observed(result)
        }
        guard result == .online else { throw CampusIssue.unavailable }
    }

    private func ensureCurrent() throws {
        try Task.checkCancellation()
        guard current() else { throw CampusIssue.changed }
    }
}

@MainActor
final class CampusRunner {
    private let transport: CampusTransport
    private let vault: CampusVault
    private let allowHTTP: Bool
    private let recovery: CampusLimitRecovery?
    private let reserve: (CampusGate) throws -> Void
    private let observed: (CampusReachability) throws -> Void
    private let progress: (CampusProgress) -> Void
    private var firstEntry: URL?
    private var browser: CampusBrowser?
    private var relay: CampusRelay?
    private var cancelled = false

    init(
        transport: CampusTransport, vault: CampusVault, allowHTTP: Bool, recovery: CampusLimitRecovery?,
        reserve: @escaping (CampusGate) throws -> Void, observed: @escaping (CampusReachability) throws -> Void,
        progress: @escaping (CampusProgress) -> Void
    ) {
        self.transport = transport
        self.vault = vault
        self.allowHTTP = allowHTTP
        self.recovery = recovery
        self.reserve = reserve
        self.observed = observed
        self.progress = progress
    }

    func run() async throws {
        let sequence = CampusSequence(
            allowHTTP: allowHTTP, current: { !self.cancelled && self.transport.stillCurrent() },
            report: progress, observed: observed,
            probe: {
                let inspection = await self.transport.inspect()
                if case .first(let url) = inspection { self.firstEntry = url }
                return inspection.reachability
            },
            authenticate: { try await self.authenticate($0) })
        try await sequence.run()
    }

    func cancel() {
        cancelled = true
        browser?.close()
        if let relay { Task { await relay.stop() } }
    }

    private func check() throws {
        try Task.checkCancellation()
        guard !cancelled, transport.stillCurrent() else { throw CampusIssue.changed }
    }

    private func authenticate(_ gate: CampusGate) async throws -> CampusReachability {
        try check()
        let relay = CampusRelay(transport: transport)
        self.relay = relay
        do {
            let access = try await relay.start()
            let rules = try await CampusBrowser.rules(for: gate)
            try check()
            let portal = CampusBrowser(
                access: access, link: transport.link, gate: gate, allowHTTP: allowHTTP,
                rules: rules, current: transport.stillCurrent, firstEntry: gate == .first ? firstEntry : nil)
            firstEntry = nil
            browser = portal
            let driver = CampusDriver(
                gate: gate, allowHTTP: allowHTTP, check: check,
                account: { try await self.vault.load() }, reserve: reserve, progress: progress,
                nextGate: { await self.nextGate(after: gate) }, recovery: gate == .second ? recovery : nil)
            let result = try await driver.drive(portal)
            portal.close()
            await relay.stop()
            self.relay = nil
            browser = nil
            return result
        } catch {
            let reason = browser?.refusal
            browser?.close()
            await relay.stop()
            browser = nil
            self.relay = nil
            if error as? CampusIssue == .blocked {
                throw CampusIssue.navigation(gate, reason ?? .form)
            }
            throw error
        }
    }

    private func nextGate(after gate: CampusGate) async -> CampusReachability? {
        let result = await transport.check()
        if result == .online || (gate == .first && result == .login(.second)) { return result }
        return nil
    }
}

/// The same controller is exercised by local fixtures and both production gates.
/// A probe may be waiting for an HTTPS timeout while the service dialog appears.
/// Don't delay the browser event loop behind the probe.
@MainActor
struct CampusDriver {
    let gate: CampusGate
    let allowHTTP: Bool
    let check: () throws -> Void
    let account: () async throws -> CampusAccount
    let reserve: (CampusGate) throws -> Void
    let progress: (CampusProgress) -> Void
    let nextGate: () async -> CampusReachability?
    var recovery: CampusLimitRecovery? = nil

    @MainActor private final class Pending {
        var value: CampusReachability?
        var task: Task<Void, Never>?
    }

    func drive(_ page: CampusBrowser) async throws -> CampusReachability {
        let pending = Pending()
        defer { pending.task?.cancel() }
        try page.open()
        let clock = ContinuousClock()
        var deadline = clock.now.advanced(by: .seconds(50))
        var retriedAfterLimit = false
        var nextCheck = clock.now.advanced(by: .seconds(1))
        var steps = CampusSteps(gate: gate, allowHTTP: allowHTTP)
        var previous: CampusPage?
        while clock.now < deadline {
            try check()
            try await Task.sleep(for: .milliseconds(260))
            try check()
            if let value = pending.value { return value }
            do {
                let state = try await page.perform(.inspect, submitted: steps.submitted)
                // Give reactive widgets and delayed button handlers one turn to
                // settle. A transient field or an old service tick cannot trigger a click.
                let stable = previous == state
                previous = state
                if !stable && [.guest, .sso, .drcom, .gateway, .gatewayReady].contains(state) {
                    continue
                }
                if state == .deviceLimit {
                    guard gate == .second, allowHTTP, steps.submitted, !retriedAfterLimit,
                        let recovery, recovery.permitted()
                    else { throw CampusIssue.deviceLimit }
                    guard stable else { continue }
                    if let task = pending.task { await task.value }
                    try check()
                    if let value = pending.value { return value }
                    progress(.clearingDevices)
                    let outcome = try await recovery.run(in: page)
                    try check()
                    if outcome == .online { return .online }
                    // Reload the login form instead of reusing stale page state.
                    // Keep the original reservation even across sleep or a crash.
                    guard recovery.permitted() else { throw CampusIssue.deviceLimit }
                    retriedAfterLimit = true
                    steps = CampusSteps(gate: .second, allowHTTP: allowHTTP)
                    previous = nil
                    progress(.retrying)
                    try page.open()
                    deadline = clock.now.advanced(by: .seconds(50))
                    nextCheck = clock.now.advanced(by: .seconds(1))
                    continue
                }
                if let action = try steps.next(state) {
                    let result: CampusPage
                    switch action {
                    case .loginSSO, .loginDrcom:
                        let account = try await self.account()
                        try check()
                        if retriedAfterLimit {
                            guard gate == .second, action == .loginDrcom, recovery?.permitted() == true else {
                                throw CampusIssue.limited
                            }
                        } else {
                            try reserve(gate)
                        }
                        result = try await page.perform(action, submitted: steps.submitted, account: account)
                    case .chooseUser:
                        progress(.identity)
                        result = try await page.perform(action, submitted: steps.submitted)
                    default:
                        progress(.gateway)
                        result = try await page.perform(action, submitted: steps.submitted)
                    }
                    switch result {
                    case .blocked: throw CampusIssue.blocked
                    case .ambiguous: throw CampusIssue.ambiguous
                    case .challenge: throw CampusIssue.challenge
                    case .rejected: throw CampusIssue.rejected
                    case .deviceLimit: throw CampusIssue.deviceLimit
                    default: break
                    }
                    if action == .loginDrcom { progress(.verifying) }
                    if action == .loginSSO { progress(.waitingSSO) }
                    previous = nil
                    nextCheck = clock.now.advanced(by: .milliseconds(800))
                }
                if state == .finish || state == .online || steps.confirmed { progress(.verifying) }
            } catch let problem as CampusIssue {
                // The portal may attempt an external "success" redirect. The
                // navigation remains blocked; only the independent probe counts.
                try check()
                if steps.mayProbe && (problem == .blocked || problem == .unavailable || problem == .unexpected) {
                    if let task = pending.task { await task.value }
                    if let value = pending.value { return value }
                    if let value = await nextGate() { return value }
                }
                throw problem
            }
            if steps.mayProbe && pending.task == nil && clock.now >= nextCheck {
                pending.task = Task { @MainActor [weak pending, nextGate] in
                    let value = await nextGate()
                    guard !Task.isCancelled else { return }
                    pending?.value = value
                    pending?.task = nil
                }
                nextCheck = clock.now.advanced(by: .seconds(2))
            }
        }
        throw steps.selectionSeen && !steps.confirmed ? CampusIssue.ambiguous : CampusIssue.timedOut
    }
}
