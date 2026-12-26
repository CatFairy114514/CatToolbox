import Foundation
import SystemConfiguration
import ToolboxKit

/// A receipt only identifies network locations and service IDs. Never persist addresses, network
/// names, accounts or an authorization object. Restore only an order we can still account for.
struct LineRecovery: Codable, Equatable, Sendable {
    let original: [String]
    let applied: [String]
    var pending: [String]?

    func matches(_ lines: NetworkLines) -> Bool {
        (applied == lines.order || pending == lines.order)
            && original != lines.order && lines.allows(original)
    }
}

struct LineStatus: Equatable, Sendable {
    let lines: NetworkLines
    let recovery: LineRecovery?

    init(_ lines: NetworkLines, receipt: LineRecovery? = nil) {
        self.lines = lines
        recovery = receipt?.matches(lines) == true ? receipt : nil
    }
}

struct LineRequest: Equatable, Sendable {
    enum Goal: Equatable, Sendable {
        case prefer(String)
        case restore
    }
    let before: LineStatus
    let goal: Goal

    func proposal(for current: LineStatus) throws -> [String] {
        guard before.lines.sameConfiguration(as: current.lines), before.recovery == current.recovery else {
            throw LineIssue.changed
        }
        switch goal {
        case .prefer(let id): return try current.lines.preferring(id)
        case .restore:
            guard let receipt = current.recovery, receipt.matches(current.lines) else { throw LineIssue.changed }
            return receipt.original
        }
    }
}

struct LineOrderStore: Sendable {
    typealias Records = [String: LineRecovery]
    let storage: SettingsStore

    init(directory: URL) {
        storage = SettingsStore(file: directory.appendingPathComponent("order-restore.json"))
    }

    func status(_ lines: NetworkLines) -> LineStatus {
        LineStatus(lines, receipt: storage.read(Records.self)?[lines.location])
    }

    struct Pending: Sendable {
        let prior: Records
        let finished: Records
        let proposal: [String]
    }

    /// Always store the receipt as the user, before asking either writer to act.
    /// While IPC is in flight the receipt accepts the old order and the pending one.
    private func prepare(_ request: LineRequest, current lines: NetworkLines) throws -> Pending? {
        let location = lines.location
        let stored = storage.read(Records.self)
        if stored == nil && FileManager.default.fileExists(atPath: storage.file.path) { throw LineIssue.backup }
        let current = LineStatus(lines, receipt: stored?[location])
        let proposal = try request.proposal(for: current)
        if proposal == lines.order { return nil }
        guard lines.allows(proposal) else { throw LineIssue.changed }
        let original = current.recovery?.original ?? lines.order
        var receipts = stored ?? [:]
        receipts[location] = LineRecovery(original: original, applied: lines.order, pending: proposal)
        do { try storage.write(receipts) } catch { throw LineIssue.backup }
        receipts[location] = proposal == original ? nil : LineRecovery(original: original, applied: proposal)
        return Pending(prior: stored ?? [:], finished: receipts, proposal: proposal)
    }

    private func failed(_ pending: Pending, _ error: any Error) {
        // An interrupted reply or unconfirmed rollback cannot prove the old order
        // is still current. Keep the staged receipt rather than losing recovery.
        switch error as? LineIssue {
        case .apply, .verify, .service, nil: return
        default: try? storage.write(pending.prior)
        }
    }

    func transact(
        _ request: LineRequest, current lines: NetworkLines,
        commit: ([String]) throws -> Void, apply: () -> Bool
    ) throws {
        guard let pending = try prepare(request, current: lines) else { return }
        do {
            try LineWriter.perform(pending.proposal, original: lines.order, commit: commit, apply: apply)
        } catch {
            failed(pending, error)
            throw error
        }
        try? storage.write(pending.finished)
    }

    func transfer(
        _ request: LineRequest, current lines: NetworkLines,
        send: @Sendable (LineCommand) async throws -> Void
    ) async throws {
        guard let pending = try prepare(request, current: lines) else { return }
        do {
            guard !Task.isCancelled else { throw LineIssue.cancelled }
            let preferred: String?
            switch request.goal {
            case .prefer(let id): preferred = id
            case .restore: preferred = nil
            }
            try await send(LineCommand(before: lines, proposal: pending.proposal, preferred: preferred))
        } catch {
            failed(pending, error)
            throw error
        }
        try? storage.write(pending.finished)
    }
}

enum SystemLineOrder {
    @concurrent static func read(_ store: LineOrderStore) async throws -> LineStatus {
        try store.status(LineInventory.read())
    }

    /// Read-only actions and unchanged choices must never request authorization.
    @concurrent static func change(
        _ request: LineRequest, store: LineOrderStore,
        authorization: LineAuthorization<LineGrant>
    ) async throws -> LineStatus {
        guard !Task.isCancelled else { throw LineIssue.cancelled }
        let preview = try store.status(LineInventory.read())
        let order = try request.proposal(for: preview)
        if order == preview.lines.order { return preview }
        if LineServiceClient.status == .enabled {
            await authorization.clear()
            try await store.transfer(request, current: preview.lines, send: LineServiceClient.change)
        } else {
            try await authorization.use { grant in
                try LineWriter.locked(grant.preferences()) { current, commit, apply in
                    try store.transact(request, current: current, commit: commit, apply: apply)
                }
            }
        }
        guard let updated = try? LineInventory.read(), updated.location == preview.lines.location,
            updated.order == order
        else { throw LineIssue.verify }
        return store.status(updated)
    }
}
