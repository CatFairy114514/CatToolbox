import Foundation
import SystemConfiguration

extension NetworkRoute {
    func outletDescription(in lines: NetworkLines?) -> String {
        func name(_ device: String?, fallback: String) -> String {
            guard let device, let line = lines?.choices.first(where: { $0.device == device }) else {
                return fallback
            }
            return lines?.compactTitle(line) ?? line.title
        }
        let main = name(primary, fallback: label)
        if split, let ipv6 {
            let other = Kind.identify(device: ipv6, type: nil, hardware: nil).label
            return "IPv4 · \(main)    IPv6 · \(name(ipv6, fallback: other))"
        }
        return "当前出口 · " + main
    }
}

struct NetworkLine: Identifiable, Equatable, Sendable {
    let id: String
    let kind: NetworkRoute.Kind
    let device: String
    let name: String
    let enabled: Bool
    let connected: Bool

    var title: String { kind == .ethernet ? "有线网口" : kind.label }
    var symbol: String {
        switch kind {
        case .wifi: "wifi"
        case .iphone: "iphone.gen3"
        default: "cable.connector"
        }
    }
}

enum LineIssue: String, Error, Equatable, Sendable {
    case unavailable, unsupported, changed, locked, authorization, backup, save, reverted, apply, verify,
        cancelled, service
    var message: String {
        switch self {
        case .unavailable: "未能读取当前网络服务，请刷新后重试。"
        case .unsupported: "此线路未配置或已停用，可在系统设置的「网络」中检查。"
        case .changed: "网络位置或服务顺序已变化，已停止操作。请按最新列表重新选择。"
        case .locked: "系统正在更新网络设置，请稍后重试。"
        case .authorization: "未获得更改网络设置的授权，已取消操作。"
        case .backup: "无法保存原顺序，未更改网络设置。"
        case .save: "未能保存网络服务顺序，请检查系统权限。"
        case .reverted: "未能应用新顺序，已回退至更改前的顺序。"
        case .apply: "系统未能确认生效或回退，请核对「系统设置 → 网络」中的服务顺序。"
        case .verify: "未能核实写入后的服务顺序，请刷新或在系统设置中核对。"
        case .service: "无法确认快捷授权服务的结果。请检查当前出口，在「网络诊断」中管理授权。"
        case .cancelled: "已取消切换。"
        }
    }
}

/// The service order can omit unconfigured adapters. Only rearrange the existing slots of
/// enabled, recognized physical services. Keep VPNs, bridges and unknown entries in place.
struct NetworkLines: Equatable, Sendable {
    let location: String
    let order: [String]
    let choices: [NetworkLine]

    init(location: String, order: [String], services: [NetworkLine]) throws {
        guard !location.isEmpty, !order.isEmpty, !order.contains(""), Set(order).count == order.count,
            Set(services.map(\.id)).count == services.count
        else { throw LineIssue.unavailable }
        self.location = location
        self.order = order
        let allowed = services.filter { line in
            [.wifi, .iphone, .ethernet].contains(line.kind) && !line.device.isEmpty
        }
        choices = order.compactMap { id in allowed.first { $0.id == id } }
    }

    var preferred: NetworkLine? { choices.first(where: \.enabled) }
    private var movable: [String] { choices.filter(\.enabled).map(\.id) }

    func sameConfiguration(as other: Self) -> Bool {
        location == other.location && order == other.order && choices.count == other.choices.count
            && zip(choices, other.choices).allSatisfy {
                $0.id == $1.id && $0.kind == $1.kind && $0.device == $1.device && $0.enabled == $1.enabled
            }
    }

    func preferring(_ id: String) throws -> [String] {
        let ids = movable
        guard ids.contains(id) else { throw LineIssue.unsupported }
        let available = Set(ids)
        var shifted = ([id] + ids.filter { $0 != id }).makeIterator()
        return order.map { available.contains($0) ? shifted.next() ?? $0 : $0 }
    }

    func allows(_ proposed: [String]) -> Bool {
        let ids = Set(movable)
        guard proposed.count == order.count, Set(proposed) == Set(order) else { return false }
        return zip(order, proposed).allSatisfy { $0 == $1 || (ids.contains($0) && ids.contains($1)) }
    }

    func title(_ line: NetworkLine) -> String {
        let peers = choices.filter { $0.kind == line.kind }
        guard peers.count > 1 else { return line.title }
        return peers.filter { $0.name == line.name }.count == 1 && !line.name.isEmpty
            ? line.name : "\(line.title) · \(line.device)"
    }

    /// Keep buttons in place when the user promotes one of several adapters of the same kind.
    func options(for kind: NetworkRoute.Kind) -> [NetworkLine] {
        let matches = choices.filter { $0.kind == kind }
        if matches.isEmpty {
            return [NetworkLine(id: "", kind: kind, device: "", name: "", enabled: false, connected: false)]
        }
        return matches.sorted { ($0.device, $0.name, $0.id) < ($1.device, $1.name, $1.id) }
    }

    func compactTitle(_ line: NetworkLine) -> String {
        let peers = choices.filter { $0.kind == line.kind }
        guard peers.count > 1 else { return line.title }
        if peers.filter({ $0.device == line.device }).count == 1 {
            return (line.kind == .ethernet ? "网口" : line.title) + " " + line.device
        }
        let peersOnDevice = options(for: line.kind).filter { $0.device == line.device }
        let number = peersOnDevice.firstIndex(of: line).map { $0 + 1 } ?? 1
        return "\(line.title) \(number)"
    }
}

enum LineInventory {
    static var client: CFString { "Cat 的工具箱 · 网络线路" as CFString }

    static func read() throws -> NetworkLines {
        guard let prefs = SCPreferencesCreate(nil, client, nil) else { throw LineIssue.unavailable }
        return try read(prefs)
    }

    static func read(_ preferences: SCPreferences) throws -> NetworkLines {
        guard let set = SCNetworkSetCopyCurrent(preferences),
            let location = SCNetworkSetGetSetID(set) as String?,
            let order = SCNetworkSetGetServiceOrder(set) as? [String],
            let services = SCNetworkSetCopyServices(set) as? [SCNetworkService]
        else { throw LineIssue.unavailable }
        let lines = services.compactMap { service -> NetworkLine? in
            guard let id = SCNetworkServiceGetServiceID(service) as String?, order.contains(id),
                let interface = SCNetworkServiceGetInterface(service),
                let device = SCNetworkInterfaceGetBSDName(interface) as String?
            else { return nil }
            let kind = NetworkRoute.Kind.identify(
                device: device, type: SCNetworkInterfaceGetInterfaceType(interface) as String?,
                hardware: SCNetworkInterfaceGetLocalizedDisplayName(interface) as String?)
            guard [.wifi, .iphone, .ethernet].contains(kind) else { return nil }
            return NetworkLine(
                id: id, kind: kind, device: device, name: SCNetworkServiceGetName(service) as String? ?? "",
                enabled: SCNetworkServiceGetEnabled(service), connected: hasAddress(id))
        }
        return try NetworkLines(location: location, order: order, services: lines)
    }

    private static func hasAddress(_ id: String) -> Bool {
        for family in ["IPv4", "IPv6"] {
            let key = "State:/Network/Service/\(id)/\(family)" as CFString
            if let state = SCDynamicStoreCopyValue(nil, key) as? [String: Any],
                let addresses = state["Addresses"] as? [String], !addresses.isEmpty
            {
                return true
            }
        }
        return false
    }

    /// Only print categories and link state. Do not expose service names, identifiers or addresses.
    static func printCoverage() {
        guard let lines = try? read() else {
            print("unavailable")
            return
        }
        let route = NetworkRoute.current()
        print("primary", route.label, "split", route.split, "ordered", lines.order.count)
        for line in lines.choices {
            print(
                line.title, "enabled", line.enabled, "connected", line.connected,
                "preferred", line.id == lines.preferred?.id)
        }
    }
}
