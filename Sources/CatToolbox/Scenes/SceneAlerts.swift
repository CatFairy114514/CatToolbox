import Foundation
import Observation
import ToolboxKit

@MainActor protocol SceneNotifying: AnyObject {
    func permission() async -> WatchPermission
    func request() async -> WatchPermission
    func post(identifier: String, thread: String, title: String, body: String) async throws
}
extension SystemWatchNotifications: SceneNotifying {}

@MainActor @Observable final class SceneAlerts {
    private let context: ToolContext
    private let notifier: any SceneNotifying
    private(set) var permission = WatchPermission.unknown
    private(set) var failed = false
    @ObservationIgnored private var access: Task<Void, Never>?
    @ObservationIgnored private var deliveries: [SceneNotice: Task<Void, Never>] = [:]
    @ObservationIgnored private var requesting = false

    init(context: ToolContext, notifier: any SceneNotifying) {
        self.context = context
        self.notifier = notifier
    }

    func check(request: Bool = false) {
        guard !requesting else { return }
        access?.cancel()
        requesting = request
        access = Task { [weak self, notifier] in
            let state = request ? await notifier.request() : await notifier.permission()
            guard !Task.isCancelled else { return }
            self?.permission = state
            self?.requesting = false
        }
    }

    func notify(_ event: SceneNotice, body: String) {
        context.record(event.title + "。" + body, kind: .warning)
        deliveries[event]?.cancel()
        deliveries[event] = Task { [weak self, notifier, access] in
            await access?.value
            guard !Task.isCancelled else { return }
            let state = await notifier.permission()
            guard let self, !Task.isCancelled else { return }
            permission = state
            guard state.permitted else { return }
            do {
                try await notifier.post(
                    identifier: event.identifier, thread: "scenes",
                    title: "情景模式 · " + event.title, body: body)
                if !Task.isCancelled { failed = false }
            } catch {
                if !Task.isCancelled { failed = true }
            }
        }
    }

    func stop() {
        access?.cancel()
        access = nil
        requesting = false
        for task in deliveries.values { task.cancel() }
        deliveries.removeAll()
    }
}
