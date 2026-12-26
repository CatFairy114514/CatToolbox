import Foundation
import Network
import ToolboxKit

enum PageCheck: Sendable, Equatable {
    case passed, dns, timeout, offline, tls, response, unavailable, tooLarge, invalidContent
    case http(Int)

    var label: String {
        switch self {
        case .passed: "通过"
        case .dns: "未解析"
        case .timeout: "超时"
        case .offline: "未连接"
        case .tls: "安全连接失败"
        case .response: "响应异常"
        case .unavailable: "请求失败"
        case .tooLarge: "响应过大"
        case .invalidContent: "内容不符"
        case .http(let code): "HTTP \(code)"
        }
    }

    static func failure(_ error: Error) -> Self {
        switch (error as? URLError)?.code {
        case .cannotFindHost, .dnsLookupFailed: .dns
        case .timedOut: .timeout
        case .notConnectedToInternet, .networkConnectionLost: .offline
        case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate,
            .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid:
            .tls
        default: .unavailable
        }
    }
}

struct PageSample: Sendable, Equatable, Identifiable {
    let id: CampusEndpoint
    let check: PageCheck
    let milliseconds: Int

}

enum CampusCheck: Sendable, Equatable {
    case noAccess, outside, unavailable, busy, manual
    case direct(CampusReachability)
    var title: String {
        switch self {
        case .noAccess: "未授权识别"
        case .outside: "未识别到校园网"
        case .unavailable: "接口未就绪"
        case .busy: "校园网处理中"
        case .manual: "浏览器接管中"
        case .direct(.online): "直连通过"
        case .direct(.login(.first)): "需统一认证"
        case .direct(.login(.second)): "需网关认证"
        case .direct(.unknown): "直连未确认"
        }
    }
}

struct NetworkReport: Equatable, Sendable {
    let route: NetworkRoute
    let campus: CampusCheck
    let pages: [PageSample]
    let date: Date
    var passed: Int { pages.filter { $0.check == .passed }.count }

    var conclusion: (summary: ToolSummary, advice: String) {
        func result(_ health: ToolHealth, _ title: String, _ advice: String) -> (ToolSummary, String) {
            (ToolSummary(health, title), advice)
        }
        if case .direct(.login(let gate)) = campus {
            let other = route.kind == .iphone ? "当前默认出口是 iPhone USB。" : ""
            return result(
                .needsAttention, gate == .first ? "校园网需统一认证" : "校园网需网关认证",
                other + "前往「校园网」处理认证。此次诊断没有提交账号。")
        }
        if route.kind == .iphone {
            let prefix = campus == .direct(.online) ? "校园网直连通过，" : ""
            return result(
                .needsAttention, "默认出口为 iPhone USB",
                prefix + "部分流量可能使用手机网络。可在「首选线路」中选择 Wi-Fi 或有线网口。")
        }
        if campus == .direct(.online), route.ipv4 != nil, route.kind != .wifi {
            return result(.standby, "校园网不是默认出口", "校园网直连通过，系统 IPv4 出口为\(route.label)。请核对网络服务顺序和 VPN。")
        }
        if pages.contains(where: {
            if case .http = $0.check { return true }
            return false
        }) {
            return result(
                .needsAttention, passed > 0 ? "部分站点响应异常" : "未通过网页验证",
                "已收到 HTTP 响应，但状态码不符合预期。站点或代理可能拒绝、限流或重定向请求。")
        }
        if passed == 0 {
            if route.primary == nil {
                return result(.needsAttention, "未检测到可用出口", "检查 Wi-Fi 或网线，等待网络分配地址后重试。")
            }
            if pages.contains(where: { $0.check == .dns }) {
                return result(.needsAttention, "域名解析未通过", "检查 DNS 与代理配置。单次解析失败也可能由网络暂时中断引起。")
            }
            if pages.contains(where: { $0.check == .tls }) {
                return result(.needsAttention, "安全连接未通过", "检查系统时间和代理设置，勿忽略证书警告。")
            }
            let prefix = campus == .direct(.online) ? "校园网直连通过。" : ""
            return result(.needsAttention, "系统网页访问未通过", prefix + "请检查代理、DNS 和网络连接，再重新诊断。")
        }
        if passed < pages.count {
            return result(.needsAttention, "部分网站未通过", "先打开下方未通过的站点核对，再检查代理分流或 DNS。单站失败不代表整机断网。")
        }
        if campus == .direct(.unknown) || campus == .unavailable {
            return result(.standby, "网页可用，直连待确认", "当前无法确认校园 Wi-Fi 直连状态。请检查所连的网络，稍后重试。")
        }
        if route.primary == nil || route.split {
            return result(.standby, "网页可用，出口待核对", "已通过网页检查。默认出口信息不完整，或 IPv4 与 IPv6 使用了不同接口。")
        }
        return result(
            .active, "网页访问正常",
            campus == .direct(.online)
                ? "校园网直连与三个系统网页检查均通过。" : "三个测试站点均可访问。各应用仍可能使用独立的代理或网络路径。")
    }
}

struct NetworkProbe: Sendable {
    typealias Reader = @Sendable (CampusEndpoint) async -> PageCheck
    static let sites: [CampusEndpoint] = [.baidu, .tencent, .microsoft]
    var read: Reader = CampusSystemPath.checkSystemPage

    func run(
        route: NetworkRoute, campus: @escaping @Sendable () async -> CampusCheck
    ) async -> NetworkReport {
        async let local = campus()
        let pages = await withTaskGroup(of: PageSample.self) { group in
            for site in Self.sites {
                group.addTask {
                    let clock = ContinuousClock()
                    let start = clock.now
                    let check = await read(site)
                    let elapsed = start.duration(to: clock.now).components
                    let ms = Int(elapsed.seconds) * 1000 + Int(elapsed.attoseconds / 1_000_000_000_000_000)
                    return PageSample(id: site, check: check, milliseconds: max(1, ms))
                }
            }
            var samples: [CampusEndpoint: PageSample] = [:]
            for await sample in group { samples[sample.id] = sample }
            return Self.sites.compactMap { samples[$0] }
        }
        return await NetworkReport(route: route, campus: local, pages: pages, date: .now)
    }
}
