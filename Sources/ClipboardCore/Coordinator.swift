import Dispatch
import Foundation

protocol LinkClient {
    func readState() throws -> ([Link], SyncConfiguration)
    func setEnabled(_ enabled: Bool, link: Link) throws -> [Link]
}
extension UnicClient: LinkClient {}

/// Serial stateful reconciler. Revision-checked writes make outside edits take precedence.
final class Coordinator {
    let store: SwitchStore
    let client: any LinkClient
    private var ruleState = RuleState()
    private var current = BridgeReport()
    private var loaded = false
    private var expectedRevision: Int?
    private var lastRead: Date?
    private var userOverride = false
    private var lastRules: SwitchRules?
    private var retryRead = false

    init(store: SwitchStore, client: any LinkClient) {
        self.store = store
        self.client = client
    }

    private func attach() throws {
        guard !loaded else { return }
        try store.acquire()
        current.selectedID = try store.string(store.binding)
        current.hold = try store.getHold()
        if let saved = try store.string(store.claim) {
            guard let revision = Int(saved), current.selectedID != nil else { throw BridgeIssue.badStorage }
            expectedRevision = revision
            if current.hold == .none { ruleState.recoverOwnedPause() }
        }
        loaded = true
    }
    private func mark(_ revision: Int?) throws {
        try store.save(revision.map(String.init), to: store.claim)
        expectedRevision = revision
    }
    private func changeHold(_ pause: ManualPause) throws {
        if current.hold != pause {
            try store.setHold(pause)
            current.hold = pause
        }
    }

    /// Always re-read before a write. A previously selected path is never silently replaced.
    private func read(at now: Date) throws {
        let (choices, global) = try client.readState()
        current.choices = choices
        current.global = global
        if current.selectedID == nil && choices.count == 1 {
            try select(choices[0].id)
        }
        lastRead = now
        retryRead = false
        if let expectedRevision, let link = current.selected,
            link.enabled || link.revision != expectedRevision
        {
            try mark(nil)
            // The original revision is unchanged after a failed write. Retry the user's intent.
            if link.enabled && link.revision == expectedRevision - 1 { return }
            // Any other revision belongs to someone else. Do not take the path back this session.
            try changeHold(.none)
            userOverride = true
            current.events.append(.preserved)
        }
    }

    private func select(_ id: String) throws {
        guard current.choices.contains(where: { $0.id == id }) else { throw BridgeIssue.unknownTarget }
        guard expectedRevision == nil && current.hold == .none else { throw BridgeIssue.chooseAfterResume }
        try store.save(id, to: store.binding)
        current.selectedID = id
        userOverride = false
    }

    private func selected() throws -> Link {
        guard let link = current.selected else {
            if current.choices.isEmpty { throw BridgeIssue.missingLink }
            if current.selectedID == nil { throw BridgeIssue.multipleTargets }
            throw BridgeIssue.unknownTarget
        }
        return link
    }

    private func pause(_ link: Link, manual: Bool) throws {
        guard link.enabled, expectedRevision == nil else { return }
        // A crash between the write and receipt is recoverable at next launch.
        try mark(link.revision + 1)
        do {
            current.choices = try client.setEnabled(false, link: link)
        } catch {
            // A timeout might occur after a successful commit. Inspect the real revision first.
            do { try read(at: Date()) } catch {
                retryRead = true
                throw BridgeIssue.writeFailed
            }
            guard expectedRevision != nil, current.selected?.enabled == false else {
                throw BridgeIssue.writeFailed
            }
        }
        guard let after = current.selected, !after.enabled,
            after.revision == expectedRevision
        else {
            try mark(nil)
            userOverride = true
            throw BridgeIssue.changedByUser
        }
        current.events.append(manual ? .pausedManually : .pausedAutomatically)
        lastRead = nil
    }

    private func release(_ link: Link) throws {
        guard let expectedRevision else { return }
        if link.enabled || link.revision != expectedRevision {
            try mark(nil)
            current.events.append(.preserved)
            return
        }
        current.choices = try client.setEnabled(true, link: link)
        guard current.selected?.enabled == true else { throw BridgeIssue.writeFailed }
        try mark(nil)
        current.events.append(.resumed)
        lastRead = nil
    }

    func update(
        remote: RemoteState, rules: SwitchRules, action: UserAction = .update,
        now: Date = Date(), force: Bool = false, visible: Bool = true
    ) -> BridgeReport {
        current.events = []
        current.lastCheck = now
        let previousDecision = current.decision
        let previousIssue = current.issue
        current.issue = nil
        current.remote = remote
        do {
            try attach()
            let changedRules = lastRules != nil && lastRules != rules
            lastRules = rules
            let age = lastRead.map { now.timeIntervalSince($0) } ?? .infinity
            let holdExpired = current.hold != .none && !current.hold.active(at: now)
            if holdExpired {
                try changeHold(.none)
                current.events.append(.holdExpired)
            }
            // Cancel a countdown even if Unic is temporarily closed. A pending receipt
            // survives so the path can be restored when Unic next becomes reachable.
            if action == .pause(.none) {
                try changeHold(.none)
                current.events.append(.manualEnded)
            }
            let expectAutomatic = rules.matches(remote)
            let needRead =
                force || changedRules || action != .update || retryRead || holdExpired || age < 0
                || age >= (visible ? 6 : 45) || (expectAutomatic && !previousDecision.needsPause)
                || (previousIssue != nil && age > 5 && !userOverride)
            if needRead { try read(at: now) }
            switch action {
            case .update: break
            case .select(let id):
                // An explicit replacement is allowed after the old binding was removed.
                if current.selected == nil && current.choices.contains(where: { $0.id == id }) {
                    try changeHold(.none)
                    try mark(nil)
                }
                try select(id)
                current.events.append(.targetChanged)
            case .pause(let manual):
                if manual != .none {
                    let link = try selected()
                    guard link.enabled || expectedRevision != nil else { throw BridgeIssue.externalPause }
                }
                if manual != .none {
                    try changeHold(manual)
                    current.events.append(.manualUpdated)
                }
                userOverride = false
            }
            let next = ruleState.evaluate(rules: rules, remote: remote, hold: current.hold, at: now)
            current.decision = next
            if next == .normal { userOverride = false }
            if next.needsPause && userOverride { throw BridgeIssue.changedByUser }
            let mayWrite =
                (next.needsPause && expectedRevision == nil && current.selected?.enabled == true)
                || (next == .normal && expectedRevision != nil)
            if mayWrite && !needRead { try read(at: now) }
            let link = try selected()
            if next.needsPause {
                if userOverride { throw BridgeIssue.changedByUser }
                if expectedRevision == nil && link.enabled { try pause(link, manual: next == .manual) }
            } else if next == .normal && expectedRevision != nil {
                try release(link)
            }
        } catch {
            let issue = (error as? BridgeIssue) ?? .unavailable
            current.issue = issue
            switch issue {
            case .unicMissing, .unicNotRunning, .unavailable, .timedOut, .invalidResult, .writeFailed:
                retryRead = true
            default: break
            }
        }
        current.owned = expectedRevision != nil
        return current
    }

    /// When the app is intentionally quit, restore only what we paused. Retain a recovery
    /// token if the peer service is unavailable. Sleep and window-close do not call this.
    func stop() -> BridgeReport {
        defer {
            store.unlock()
            loaded = false
        }
        current.events = []
        do {
            if loaded {
                try changeHold(.none)
                if expectedRevision != nil {
                    try read(at: Date())
                    if expectedRevision != nil { try release(try selected()) }
                }
            }
        } catch { current.issue = (error as? BridgeIssue) ?? .unavailable }
        current.owned = expectedRevision != nil
        return current
    }
}

/// Blocking process calls run on a dedicated executor, never on the main thread.
public actor ClipboardEngine {
    private nonisolated let queue = DispatchSerialQueue(label: "local.fairycat.clipboard", qos: .utility)
    public nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }
    private let driver: Coordinator
    private let probe = RemoteProbe()
    private var stopped = false

    public init(directory: URL, shared: URL? = nil) {
        let root =
            shared
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
                "Library/Application Support/UU-Unic")
        driver = Coordinator(store: SwitchStore(root: root, preferences: directory), client: UnicClient())
    }
    public func update(
        uu: ProcessState, rules: SwitchRules, action: UserAction = .update,
        force: Bool = false, visible: Bool = false
    ) -> BridgeReport {
        guard !stopped else { return BridgeReport() }
        return driver.update(
            remote: probe.current(uu: uu), rules: rules, action: action, force: force, visible: visible)
    }

    public func stop() -> BridgeReport {
        stopped = true
        return driver.stop()
    }
}
