import Foundation

/// URL policy for main-frame navigations. Subresources are separately restricted
/// by WebKit content rules and the authenticated relay's destination list.
enum CampusPolicy {
    static let entry = URL(string: "http://10.9.1.3/")!
    enum Refusal: String, Sendable {
        case destination = "目标主机、端口或协议不符"
        case path = "页面路径不在认证范围"
        case operation = "不允许的网页操作"
        case ssid = "门户返回的网络名称不匹配"
        case address = "门户返回的终端地址不匹配"
        case callback = "统一认证的回调地址不符"
        case unverified = "门户尚未确认当前 Wi‑Fi 和终端"
        case response = "网页响应格式不受支持"
        case form = "登录表单或提交地址不符合预期"
        case entry = "未取得本次连接的入口"
    }

    static func accepts(_ url: URL, method: String = "GET", gate: CampusGate, link: CampusLink) -> Bool {
        refusal(url, method: method, gate: gate, link: link) == nil
    }

    static func refusal(
        _ url: URL, method: String = "GET", gate: CampusGate, link: CampusLink,
        bootstrap: Bool = false
    ) -> Refusal? {
        guard method == "GET" || method == "POST" else { return .operation }
        guard
            let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
            parts.user == nil, parts.password == nil, let host = parts.host?.lowercased(),
            let scheme = parts.scheme?.lowercased(), ["http", "https"].contains(scheme),
            let port = UInt16(exactly: parts.port ?? (scheme == "https" ? 443 : 80)),
            CampusRelay.Destination(host, port) != nil, (port == 443) == (scheme == "https")
        else { return .destination }
        let path = parts.path
        if bootstrap {
            let validEntry =
                path == "/eportal/index.jsp"
                || (path == "/eportal/guest.jsp" && link.ssid == "SDTEC-GUEST")
            guard method == "GET", gate == .first, host == "10.30.45.4", validEntry else { return .entry }
        } else if host == "10.30.45.4" && path == "/eportal/guest.jsp" {
            return .entry
        }
        guard !path.contains("\\"), !path.contains(".."), !path.contains("\0") else { return .path }
        let blocked = ["logout", "signout", "logoff", "unbind", "offline", "disconnect"]
        if blocked.contains(where: path.lowercased().contains) { return .operation }
        for param in parts.queryItems ?? [] {
            let value = param.value ?? ""
            switch param.name.lowercased() {
            case "ssid", "wlanuseressid", "wlanssid":
                guard bootstrap || value.isEmpty || value == link.ssid else { return .ssid }
            case "userip", "wlanuserip":
                guard bootstrap || value.isEmpty || value == link.address else { return .address }
            case "service" where host == "sso.tec.suda.edu.cn":
                guard let service = URLComponents(string: value), service.user == nil, service.password == nil,
                    service.host == "10.30.45.4", service.scheme == "http", service.port ?? 80 == 80
                else { return .callback }
            case "a", "action", "op":
                guard !blocked.contains(where: value.lowercased().contains) else { return .operation }
            default: break
            }
        }
        let allowed: Bool
        switch host {
        case "sso.tec.suda.edu.cn": allowed = gate == .first && path == "/login"
        case "10.30.45.4":
            allowed =
                gate == .first
                && (path == "/" || path == "/eportal/index.jsp"
                    || path.hasPrefix("/portal/") || path.hasPrefix("/cas-sso/") || path.hasPrefix("/eportal/"))
        case "10.9.1.3":
            if gate == .first {
                allowed = method == "GET" && port == 80 && path == "/"
            } else if port == 801 {
                allowed = path.hasPrefix("/eportal/")
            } else {
                allowed = ["/", "/1.htm", "/2.htm", "/3.htm", "/a.htm", "/login"].contains(path)
            }
        default: return .destination
        }
        return allowed ? nil : .path
    }
}

/// The first redirect can carry opaque controller fields. Only its exact
/// freshly probed GET may resolve them. No SSO, form fill or gateway selection
/// is permitted until the real portal has confirmed both link identifiers.
struct CampusNavigation {
    let gate: CampusGate
    let link: CampusLink
    let startURL: URL?
    private(set) var needsConfirmation: Bool
    private var starting = true

    init(gate: CampusGate, link: CampusLink, firstEntry: URL?) {
        self.gate = gate
        self.link = link
        startURL = gate == .first ? firstEntry : CampusPolicy.entry
        if gate == .first, let firstEntry {
            needsConfirmation = !CampusPolicy.accepts(firstEntry, gate: gate, link: link)
        } else {
            needsConfirmation = false
        }
    }

    private func confirmsLink(_ url: URL) -> Bool {
        url.host == "10.30.45.4" && url.path == "/portal/portal-main" && matchesDevice(url)
    }

    private func matchesDevice(_ url: URL) -> Bool {
        guard let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
        else { return false }
        let addresses = query.filter { ["userip", "wlanuserip"].contains($0.name.lowercased()) }
        let names = query.filter { ["ssid", "wlanuseressid", "wlanssid"].contains($0.name.lowercased()) }
        return addresses.count == 1 && addresses[0].value == link.address
            && names.count == 1 && names[0].value == link.ssid
    }

    // Both entry pages embed the campus identity selector. It changes the
    // top-level page to the trusted HTTPS login. Never fill a child frame.
    func allowsIdentityFrame(parent: URL?, child: URL, method: String) -> Bool {
        guard gate == .first, !needsConfirmation, method == "GET",
            let parent, parent.host == "10.30.45.4", refusal(parent) == nil,
            child.host == parent.host, child.path == "/cas-sso/login",
            refusal(child) == nil, matchesDevice(child)
        else { return false }
        let path = parent.path.split(separator: ";", maxSplits: 1).first
        return path == "/portal/entry/pc/authenticate"
            || (link.ssid == "SDTEC-GUEST" && path == "/portal/entry/pc/guestAuthenticate")
    }

    func refusal(_ url: URL, method: String = "GET") -> CampusPolicy.Refusal? {
        if gate == .first && starting && url == startURL {
            return CampusPolicy.refusal(url, method: method, gate: gate, link: link, bootstrap: true)
        }
        if let reason = CampusPolicy.refusal(url, method: method, gate: gate, link: link) { return reason }
        if needsConfirmation && (method != "GET" || !confirmsLink(url)) { return .unverified }
        return nil
    }

    mutating func committed(_ url: URL) {
        guard refusal(url) == nil else { return }
        if url != startURL { starting = false }
        if confirmsLink(url) { needsConfirmation = false }
    }
}

/// A submit is reserved before WebKit executes a click. Navigation may invalidate
/// its JavaScript reply, which must never cause a second click.
struct CampusSteps {
    let gate: CampusGate
    let allowHTTP: Bool
    private(set) var submitted = false
    private(set) var chose = false
    private(set) var confirmed = false
    private(set) var selectionSeen = false
    private(set) var mayProbe = false
    private(set) var switchedToUser = false

    init(gate: CampusGate, allowHTTP: Bool) {
        self.gate = gate
        self.allowHTTP = allowHTTP
    }

    mutating func next(_ page: CampusPage) throws -> CampusAction? {
        switch page {
        case .guest:
            guard gate == .first, !submitted, !selectionSeen else { throw CampusIssue.unexpected }
            guard !switchedToUser else { return nil }
            switchedToUser = true
            return .chooseUser
        case .sso, .drcom:
            guard (page == .sso) == (gate == .first), !selectionSeen else { throw CampusIssue.unexpected }
            guard !submitted else { return nil }
            guard gate != .second || allowHTTP else { throw CampusIssue.needsHTTP }
            submitted = true
            mayProbe = true
            return gate == .first ? .loginSSO : .loginDrcom
        case .gateway, .gatewayReady:
            guard gate == .first else { throw CampusIssue.ambiguous }
            selectionSeen = true
            guard !confirmed else { return nil }
            if page == .gatewayReady {
                confirmed = true
                mayProbe = true
                return .confirmGateway
            }
            guard !chose else { return nil }
            chose = true
            return .chooseGateway
        case .finish, .online: mayProbe = true
        case .deviceLimit: throw CampusIssue.deviceLimit
        case .rejected: throw CampusIssue.rejected
        case .invalidAccount: throw CampusIssue.invalidAccount
        case .gatewayUnavailable: throw CampusIssue.gatewayUnavailable
        case .challenge: throw CampusIssue.challenge
        case .blocked: throw CampusIssue.blocked
        case .ambiguous: throw CampusIssue.ambiguous
        case .waiting, .submitted, .chosen, .confirmed: break
        }
        return nil
    }
}
