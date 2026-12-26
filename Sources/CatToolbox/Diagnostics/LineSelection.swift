import Foundation
import Observation

struct LineOperations: Sendable {
    var load: @Sendable () async throws -> LineStatus
    var change: @Sendable (LineRequest) async throws -> LineStatus
    var clearAuthorization: @Sendable () async -> Void = {}

    static func live(_ directory: URL) -> Self {
        let store = LineOrderStore(directory: directory)
        let authorization = LineAuthorization { try LineGrant() }
        return Self(
            load: { try await SystemLineOrder.read(store) },
            change: { try await SystemLineOrder.change($0, store: store, authorization: authorization) },
            clearAuthorization: { await authorization.clear() })
    }
}

/// The detail page stages a choice. A quick button submits its own displayed goal directly.
@MainActor @Observable final class LineSelection {
    enum Surface: Hashable {
        case detail
        case quick(UUID)
    }
    @ObservationIgnored private var operations: LineOperations
    @ObservationIgnored private var surfaces = Set<Surface>()
    @ObservationIgnored private var read: Task<Void, Never>?
    @ObservationIgnored private var edit: Task<Void, Never>?
    @ObservationIgnored var didChange: (_ restored: Bool, _ confirmed: Bool) -> Void = { _, _ in }
    private(set) var status: LineStatus?
    private(set) var pending: String?
    private(set) var reading = false
    private(set) var applying = false
    private(set) var issue: LineIssue?
    private(set) var note: String?

    init(operations: LineOperations) { self.operations = operations }

    var selected: NetworkLine? {
        guard let pending else { return status?.lines.preferred }
        return status?.lines.choices.first { $0.id == pending && $0.enabled }
    }
    var canApply: Bool {
        !applying && !reading && pending != nil && selected != nil && pending != status?.lines.preferred?.id
    }
    var canRestore: Bool { !applying && !reading && status?.recovery != nil }

    func setVisible(_ value: Bool, for surface: Surface = .detail) {
        if value {
            if surfaces.insert(surface).inserted { refresh() }
        } else {
            guard surfaces.remove(surface) != nil else { return }
            if surface == .detail { pending = nil }
            guard surfaces.isEmpty else { return }
            // Authorization can dismiss a transient popover. Only stop the passive read.
            read?.cancel()
            read = nil
            reading = false
        }
    }

    func refresh() {
        guard !surfaces.isEmpty, !applying else { return }
        #if DEBUG
            if isFixture { return }  // Fixture writes already supply the next complete snapshot.
        #endif
        read?.cancel()
        reading = true
        read = Task { [weak self, operations] in
            let next = try? await operations.load()
            guard !Task.isCancelled, let self else { return }
            self.reading = false
            self.read = nil
            if let before = self.status?.lines, let after = next?.lines, !before.sameConfiguration(as: after) {
                if self.pending != nil { self.issue = .changed }
                self.pending = nil
                self.note = nil
            }
            self.status = next
            if next == nil {
                self.issue = .unavailable
                self.pending = nil
            } else if self.issue == .unavailable {
                self.issue = nil
            }
        }
    }

    func select(_ id: String) {
        guard surfaces.contains(.detail), !applying, let lines = status?.lines,
            lines.choices.contains(where: { $0.id == id && $0.enabled })
        else { return }
        issue = nil
        note = nil
        pending = lines.preferred?.id == id ? nil : id
    }

    func apply(restoring: Bool) {
        guard surfaces.contains(.detail), let status else { return }
        if restoring {
            submit(.restore, before: status)
        } else if let pending {
            submit(.prefer(pending), before: status)
        }
    }

    func applyQuick(_ goal: LineRequest.Goal, before: LineStatus, from panel: UUID) {
        guard surfaces.contains(.quick(panel)) else { return }
        submit(goal, before: before)
    }

    private func submit(_ goal: LineRequest.Goal, before: LineStatus) {
        guard !applying, !reading, let status else { return }
        let request = LineRequest(before: before, goal: goal)
        // Reject stale views, disabled services and no-ops before asking macOS for permission.
        do {
            guard try request.proposal(for: status) != status.lines.order else { return }
        } catch {
            issue = error as? LineIssue ?? .changed
            note = nil
            return
        }
        let restoring = goal == .restore
        issue = nil
        note = nil
        applying = true
        edit = Task { [weak self, operations] in
            guard !Task.isCancelled else { return }
            do {
                let next = try await operations.change(request)
                guard !Task.isCancelled, let self else { return }
                self.status = next
                self.pending = nil
                self.note = restoring ? "已恢复原顺序。" : "已更新首选线路。"
                self.didChange(restoring, true)
            } catch {
                guard !Task.isCancelled, let self else { return }
                let cause = error as? LineIssue ?? .save
                self.issue = cause
                if [.changed, .verify, .apply, .reverted, .service].contains(cause) {
                    self.pending = nil
                    self.didChange(restoring, false)
                }
            }
            guard let self else { return }
            self.applying = false
            self.edit = nil
            self.refresh()
        }
    }

    func clearAuthorization() async { await operations.clearAuthorization() }

    func stop() async {
        for surface in surfaces { setVisible(false, for: surface) }
        edit?.cancel()
        await edit?.value
        edit = nil
        applying = false
        await clearAuthorization()
    }

    #if DEBUG
        @ObservationIgnored private(set) var isFixture = false
        func loadFixture(_ name: String) {
            let sample = LineFixture(name)
            operations = LineOperations(load: { await sample.read() }, change: { try await sample.update($0) })
            pending = nil
            note = nil
            issue = nil
            status = sample.initial
            isFixture = true
        }
    #endif
}

#if DEBUG
    private actor LineFixture {
        nonisolated let initial: LineStatus
        private let denied: Bool
        private var current: LineStatus

        init(_ name: String) {
            let phone = name == "phone"
            let multi = name == "network-lines"
            denied = name == "network-denied"
            var services: [NetworkLine] = [
                .init(
                    id: "lan", kind: .ethernet, device: "en6", name: "USB LAN", enabled: true,
                    connected: multi || name == "scenes" || name == "scenes-recovery"),
                .init(id: "wifi", kind: .wifi, device: "en0", name: "Wi-Fi", enabled: true, connected: true),
                .init(
                    id: "phone", kind: .iphone, device: "en7", name: "iPhone USB", enabled: true,
                    connected: phone || multi || name == "network-split"
                ),
            ]
            var original = ["lan", "bridge", "wifi", "phone", "vpn"]
            if name == "network-adapters" {
                services.removeAll { $0.id == "phone" }
                original.removeAll { $0 == "phone" }
                services.append(
                    .init(
                        id: "dock", kind: .ethernet, device: "en9", name: "Dock",
                        enabled: false, connected: false))
                original.append("dock")
            }
            let order = phone ? ["phone", "bridge", "lan", "wifi", "vpn"] : original
            guard let lines = try? NetworkLines(location: "demo", order: order, services: services)
            else { preconditionFailure("Invalid network fixture") }
            let receipt = phone ? LineRecovery(original: original, applied: order) : nil
            initial = LineStatus(lines, receipt: receipt)
            current = initial
        }

        func read() -> LineStatus { current }
        func update(_ request: LineRequest) throws -> LineStatus {
            if denied { throw LineIssue.authorization }
            let order = try request.proposal(for: current)
            let target = try NetworkLines(location: "demo", order: order, services: current.lines.choices)
            current = LineStatus(
                target,
                receipt: .init(
                    original: initial.recovery?.original ?? initial.lines.order,
                    applied: order))
            return current
        }
    }
#endif
