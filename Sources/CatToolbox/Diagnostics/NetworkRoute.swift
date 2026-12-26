import Foundation
import SystemConfiguration

/// Never identify a phone by an enX number or the editable network service name.
struct NetworkRoute: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case wifi, iphone, ethernet, tunnel, other

        var label: String {
            switch self {
            case .wifi: "Wi-Fi"
            case .iphone: "iPhone USB"
            case .ethernet: "以太网"
            case .tunnel: "虚拟接口"
            case .other: "其他接口"
            }
        }

        static func identify(device: String, type: String?, hardware: String?) -> Self {
            if device.hasPrefix("utun") || device.hasPrefix("ppp") || device.hasPrefix("ipsec") {
                return .tunnel
            }
            if type == kSCNetworkInterfaceTypeIEEE80211 as String { return .wifi }
            let name = hardware?.lowercased() ?? ""
            if name.contains("iphone") && name.contains("usb") { return .iphone }
            if type == kSCNetworkInterfaceTypeEthernet as String { return .ethernet }
            return .other
        }
    }

    enum Proxy: String, CaseIterable, Sendable {
        case http = "HTTP"
        case https = "HTTPS"
        case socks = "SOCKS"
        case pac = "PAC"
        case auto = "自动发现"
        var key: String {
            switch self {
            case .http, .https, .socks: rawValue + "Enable"
            case .pac: "ProxyAutoConfigEnable"
            case .auto: "ProxyAutoDiscoveryEnable"
            }
        }
    }

    let ipv4: String?
    let ipv6: String?
    let kind: Kind?
    let proxies: [Proxy]?
    // An ephemeral comparison key only. No addresses, DNS servers or proxy URLs go to the UI or journal.
    var fingerprint: Int = 0

    var primary: String? { ipv4 ?? ipv6 }
    var split: Bool { ipv4 != nil && ipv6 != nil && ipv4 != ipv6 }
    var label: String {
        if let kind { return kind.label }
        return primary == nil ? "未识别出口" : "其他接口"
    }
    var proxyLabel: String {
        guard let proxies else { return "未知" }
        return proxies.isEmpty ? "未开启" : "已开启"
    }

    static func current() -> Self {
        func state(_ suffix: String) -> [String: Any]? {
            SCDynamicStoreCopyValue(nil, ("State:/Network/" + suffix) as CFString) as? [String: Any]
        }
        let ipv4 = state("Global/IPv4")?["PrimaryInterface"] as? String
        let ipv6 = state("Global/IPv6")?["PrimaryInterface"] as? String
        let proxyInfo = SCDynamicStoreCopyProxies(nil) as? [String: Any]
        let proxies = proxyInfo.map { info in
            Proxy.allCases.filter { (info[$0.key] as? NSNumber)?.boolValue == true }
        }
        var hash = Hasher()
        hash.combine(state("Global/DNS")?["ServerAddresses"] as? [String])
        for key in ["HTTPProxy", "HTTPSProxy", "SOCKSProxy", "ProxyAutoConfigURLString"] {
            hash.combine(proxyInfo?[key] as? String)
        }
        for key in ["HTTPPort", "HTTPSPort", "SOCKSPort"] {
            hash.combine(proxyInfo?[key] as? Int)
        }
        if let ipv4 { hash.combine(state("Interface/\(ipv4)/IPv4")?["Addresses"] as? [String]) }
        if let ipv6 { hash.combine(state("Interface/\(ipv6)/IPv6")?["Addresses"] as? [String]) }
        let kind: Kind? = (ipv4 ?? ipv6).map { name in
            let devices = SCNetworkInterfaceCopyAll() as? [SCNetworkInterface] ?? []
            let match = devices.first { SCNetworkInterfaceGetBSDName($0) as? String == name }
            return Kind.identify(
                device: name, type: match.flatMap { SCNetworkInterfaceGetInterfaceType($0) as? String },
                hardware: match.flatMap { SCNetworkInterfaceGetLocalizedDisplayName($0) as? String })
        }
        return Self(ipv4: ipv4, ipv6: ipv6, kind: kind, proxies: proxies, fingerprint: hash.finalize())
    }
}
