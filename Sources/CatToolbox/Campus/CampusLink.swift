import CoreWLAN
import Foundation
import Network
import SystemConfiguration

enum CampusIssue: Error, Equatable {
    case routeUnavailable, partialAccess
    case changed, unavailable, unexpected, timedOut, needsHTTP, keychain, challenge, rejected, ambiguous, blocked,
        limited, deviceLimit, boundDevices, releaseFailed, invalidAccount, gatewayUnavailable

    case navigation(CampusGate, CampusPolicy.Refusal)

    var message: String {
        switch self {
        case .navigation(let gate, let reason):
            "\(gate == .first ? "第一站" : "第二站")已停止，\(reason.rawValue)"
        case .changed: "Wi‑Fi 已变化，已停止本次连接"
        case .unavailable: "没有收到有效的联网或认证响应，请检查 Wi‑Fi 和本地网络权限"
        case .routeUnavailable: "Wi‑Fi 直连正常，但系统网页访问失败。请检查代理、TUN 或 DNS。"
        case .partialAccess: "Wi‑Fi 直连正常，系统只能访问部分测试网站。请检查代理线路。"
        case .unexpected: "未识别到学校登录页面，已停止填写"
        case .timedOut: "认证等待超时，请手动检查学校页面"
        case .needsHTTP: "第二站需要 HTTP 授权，可在下方开启或手动登录"
        case .keychain: "无法静默读取钥匙串，请解锁或在校园网设置中检查账号"
        case .challenge: "学校要求额外验证，请在浏览器完成"
        case .rejected: "认证未通过，请检查账号或学校提示后再试"
        case .invalidAccount: "学校提示账号或密码不正确，请核对已保存的账号"
        case .gatewayUnavailable: "登录网关没有正常回应，请稍后重试"
        case .ambiguous: "无法确认校园服务，已停在选择步骤"
        case .blocked: "已阻止未认可的网页或不安全的跳转"
        case .deviceLimit: "在线设备已达上限，请检查在线设备后重试"
        case .boundDevices: "学校只提供了「解除绑定」，请手动管理设备后重试"
        case .releaseFailed: "无法确认设备已下线，已停止操作，请查看学校页面"
        case .limited: "已暂停重复提交，请检查后点「重试」"
        }
    }
}

/// The allowlist is deliberately not an editable prefix or a regular expression.
struct CampusLink: Equatable, Sendable {
    static let sdtecNames = ["SDTEC-CMCC", "SDTEC-GUEST"]
    static let cmccNumbers = ["13513", "13506", "13511"]
    static let cmccNames = cmccNumbers.flatMap { ["CMCC-\($0)", "CMCC-\($0)-5G"] }
    static let names = sdtecNames + cmccNames
    static let coverage =
        sdtecNames.joined(separator: "、") + " 和 CMCC-"
        + cmccNumbers.joined(separator: "、") + "（含 -5G）"
    let name: String
    let ssid: String
    let address: String

    init?(name: String, ssid: String?, address: String?) {
        guard let ssid, Self.names.contains(ssid),
            name.range(of: #"^en[0-9]+\z"#, options: .regularExpression) != nil,
            let address, let ip = IPv4Address(address), !ip.isLinkLocal, !ip.isMulticast, ip != .any,
            CampusDNS.usable(ip)
        else { return nil }
        self.name = name
        self.ssid = ssid
        self.address = address
    }

    static func current() -> Self? {
        guard let radio = CWWiFiClient.shared().interface(), radio.powerOn(),
            let name = radio.interfaceName, let ssid = radio.ssid(), names.contains(ssid)
        else { return nil }
        return Self(name: name, ssid: ssid, address: ipv4(name))
    }

    static func ipv4(_ name: String) -> String? {
        let k = "State:/Network/Interface/\(name)/IPv4" as CFString
        let d = SCDynamicStoreCopyValue(nil, k) as? [String: Any]
        return (d?["Addresses"] as? [String])?.first
    }

    /// Read only the physical service's DHCP DNS option. Never use the primary
    /// service / tunnel's resolver or a remembered IP from an earlier association.
    static func dns(_ name: String) -> [IPv4Address] {
        guard let prefs = SCPreferencesCreate(nil, "CatToolbox" as CFString, nil),
            let services = SCNetworkServiceCopyAll(prefs) as? [SCNetworkService]
        else { return [] }
        for service in services where SCNetworkServiceGetEnabled(service) {
            guard let device = SCNetworkServiceGetInterface(service),
                SCNetworkInterfaceGetBSDName(device) as? String == name,
                let id = SCNetworkServiceGetServiceID(service)
            else { continue }
            let key = "State:/Network/Service/\(id)/DHCP" as CFString
            if let options = SCDynamicStoreCopyValue(nil, key) as? [String: Any],
                let data = options["Option_6"] as? Data, !data.isEmpty, data.count % 4 == 0
            {
                return stride(from: 0, to: data.count, by: 4).compactMap {
                    IPv4Address(data.subdata(in: $0..<$0 + 4))
                }
            }
            let dnsKey = "State:/Network/Service/\(id)/DNS" as CFString
            if let dns = SCDynamicStoreCopyValue(nil, dnsKey) as? [String: Any],
                let servers = dns["ServerAddresses"] as? [String]
            {
                return servers.compactMap { IPv4Address($0) }
            }
        }
        return []
    }
}

/// Single-question UDP DNS over the same Wi-Fi link as the portal. Only follow
/// CNAMEs in the answer section. The TLS certificate must still match the name.
struct CampusDNS {
    let host: String
    let packet: Data

    init(host: String, id: UInt16 = .random(in: .min ... .max)) {
        self.host = host
        var query: [UInt8] = [UInt8(id >> 8), UInt8(id & 255), 1, 0, 0, 1, 0, 0, 0, 0, 0, 0]
        for label in host.split(separator: ".") {
            guard label.utf8.count <= 63 else {
                packet = Data()
                return
            }
            query.append(UInt8(label.utf8.count))
            query.append(contentsOf: label.utf8)
        }
        query += [0, 0, 1, 0, 1]
        packet = Data(query)
    }

    func answers(_ response: Data) -> [IPv4Address] {
        let b = [UInt8](response)
        func u16(_ i: Int) -> Int { Int(b[i]) << 8 | Int(b[i + 1]) }
        guard !packet.isEmpty, b.count >= packet.count, b.count <= 4096, b[0..<2].elementsEqual(packet.prefix(2)),
            u16(2) & 0xfa0f == 0x8000, u16(4) == 1, u16(6) <= 64,
            b[12..<packet.count].elementsEqual(packet.dropFirst(12))
        else { return [] }
        func readName(_ offset: inout Int) -> String? {
            var p = offset
            var jump: Int?
            var parts = [String]()
            for _ in 0..<64 {
                guard p < b.count else { return nil }
                let n = Int(b[p])
                if n == 0 {
                    offset = jump ?? p + 1
                    return parts.joined(separator: ".").lowercased()
                }
                if n & 192 == 192 {
                    guard p + 1 < b.count else { return nil }
                    let next = u16(p) & 0x3fff
                    guard next >= 12, next < p else { return nil }
                    if jump == nil { jump = p + 2 }
                    p = next
                } else {
                    guard n < 64, p + n < b.count else { return nil }
                    let part = b[(p + 1)...(p + n)]
                    guard !part.contains(46), let s = String(bytes: part, encoding: .ascii) else { return nil }
                    parts.append(s)
                    p += n + 1
                }
            }
            return nil
        }
        var p = packet.count
        var aliases = [String: String]()
        var addresses = [String: [IPv4Address]]()
        for _ in 0..<u16(6) {
            guard let name = readName(&p), p + 10 <= b.count else { return [] }
            let type = u16(p)
            let cls = u16(p + 2)
            let length = u16(p + 8)
            p += 10
            guard p + length <= b.count else { return [] }
            if cls == 1 && type == 5 {
                var r = p
                guard let alias = readName(&r), r == p + length else { return [] }
                aliases[name] = alias
            } else if cls == 1 && type == 1 && length == 4,
                let ip = IPv4Address(Data(b[p..<(p + 4)])), Self.usable(ip)
            {
                addresses[name, default: []].append(ip)
            }
            p += length
        }
        var name = host.lowercased()
        for _ in 0..<16 {
            guard let next = aliases[name] else { return addresses[name] ?? [] }
            name = next
        }
        return []
    }

    static func usable(_ ip: IPv4Address) -> Bool {
        let bytes = [UInt8](ip.rawValue)
        return bytes[0] > 0 && bytes[0] != 127 && bytes[0] < 224 && !ip.isLinkLocal
            && !(bytes[0] == 198 && (bytes[1] == 18 || bytes[1] == 19))
    }
}
