import Foundation
import UserNotifications

enum WatchPermission: String, Sendable {
    case unknown = "尚未检查"
    case undecided = "尚未授权"
    case denied = "系统已拒绝"
    case allowed = "系统已允许"
    case quiet = "仅静默送达"
    var permitted: Bool { self == .allowed || self == .quiet }
}

enum WatchRoute: Equatable, Sendable {
    case test
    case event(UUID)
    private static let prefix = "resource-watch."
    var identifier: String {
        switch self {
        case .test: Self.prefix + "test"
        case .event(let id): Self.prefix + id.uuidString
        }
    }
    init?(_ identifier: String) {
        guard identifier.hasPrefix(Self.prefix) else { return nil }
        let value = String(identifier.dropFirst(Self.prefix.count))
        if value == "test" {
            self = .test
        } else if let id = UUID(uuidString: value) {
            self = .event(id)
        } else {
            return nil
        }
    }
}

struct WatchNotice: Equatable, Sendable {
    let route: WatchRoute
    let title: String
    let body: String

    static let test = WatchNotice(
        route: .test, title: "测试 · 内存与磁盘预警", body: "这是工具箱的测试通知，未发生新的异常。点击返回预警工具。")

    static func risk(_ event: WatchIncident) -> Self {
        let point = event.point
        let active = event.causes.filter { $0.active && !$0.uncertain }
        let disk = active.contains { $0.key == .disk }
        let headline: String
        if disk, let bytes = point.disk {
            headline = "启动盘可用 " + WatchValue.disk(bytes)
        } else if active.count == 1, let reason = active.first {
            headline = reason.key == .services ? "重点服务内存偏高" : reason.key.title
        } else {
            headline = "多项内存指标异常"
        }
        var parts: [String] = []
        if disk, let change = point.diskChange { parts.append("近 10 分钟" + WatchValue.delta(change)) }
        if !disk, let bytes = point.disk { parts.append("启动盘可用 " + WatchValue.disk(bytes)) }
        if let bytes = point.swap { parts.append("已用交换 " + WatchValue.reading(bytes, for: .swap)) }
        if active.contains(where: { $0.key == .services }), let value = point.focus {
            parts.append(
                "重点服务" + (point.focusComplete ? "合计 " : "至少 ") + WatchValue.reading(value, for: .services))
        }
        if let growth = active.first(where: { $0.key.isGrowth }), let start = growth.baseline,
            let end = growth.value
        {
            if end > start {
                parts.append("进程足迹由 \(WatchValue.size(start)) 增至 \(WatchValue.size(end))")
            } else {
                // A growth warning takes three clear windows to close. Another reason can
                // escalate during that period, even if this process has already shrunk.
                parts.append("此前增长的进程当前足迹 \(WatchValue.size(end))")
            }
        }
        let advice = event.level == .red ? "请先保存工作，再查看活动监视器。" : "点击查看变化和排查建议。"
        return WatchNotice(
            route: .event(event.id), title: event.level.title + " · " + headline,
            body: (parts.isEmpty ? "" : parts.joined(separator: "，") + "。") + advice)
    }
}

@MainActor
protocol WatchNotifying: AnyObject {
    func permission() async -> WatchPermission
    func request() async -> WatchPermission
    func deliver(_ notice: WatchNotice) async throws
}

@MainActor
final class SystemWatchNotifications: WatchNotifying {
    func permission() async -> WatchPermission {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        switch settings.authorizationStatus {
        case .notDetermined: return .undecided
        case .denied: return .denied
        case .authorized, .provisional:
            return settings.alertSetting == .enabled ? .allowed : .quiet
        @unknown default: return .unknown
        }
    }

    func request() async -> WatchPermission {
        let current = await permission()
        guard current == .undecided, !Task.isCancelled else { return current }
        do {
            _ = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert])
            return await permission()
        } catch { return .unknown }
    }

    func deliver(_ notice: WatchNotice) async throws {
        try await post(
            identifier: notice.route.identifier, thread: "resource-watch", title: notice.title,
            body: notice.body)
    }

    func post(identifier: String, thread: String, title: String, body: String) async throws {
        let center = UNUserNotificationCenter.current()
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.threadIdentifier = thread
        try Task.checkCancellation()
        try await center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: nil))
        if Task.isCancelled {
            center.removePendingNotificationRequests(withIdentifiers: [identifier])
            center.removeDeliveredNotifications(withIdentifiers: [identifier])
        }
    }
}

@MainActor
final class WatchAlertRouter: NSObject, UNUserNotificationCenterDelegate {
    var open: (WatchRoute) -> Void = { _ in }
    var openScenes: () -> Void = {}

    func install() { UNUserNotificationCenter.current().delegate = self }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        let id = notification.request.identifier
        return WatchRoute(id) != nil || SceneNotice(identifier: id) != nil ? [.banner, .list] : []
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse
    ) async {
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier else { return }
        await route(response.notification.request.identifier)
    }

    func route(_ identifier: String) {
        if let action = WatchRoute(identifier) {
            handle(action)
        } else if SceneNotice(identifier: identifier) != nil {
            openScenes()
        }
    }

    func handle(_ route: WatchRoute) { open(route) }
}
