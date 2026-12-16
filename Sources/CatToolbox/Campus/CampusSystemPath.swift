import Foundation
import SystemConfiguration

/// Physical authentication and the path applications use are separate checks.
/// Never feed data from the system resolver/proxy into the credential flow.
struct CampusSystemPath: Equatable, Sendable {
    let primary: String?
    let usesProxy: Bool

    static var current: Self {
        let info = SCDynamicStoreCopyValue(nil, "State:/Network/Global/IPv4" as CFString) as? [String: Any]
        let proxies = SCDynamicStoreCopyProxies(nil) as? [String: Any] ?? [:]
        let keys = [
            "HTTPEnable", "HTTPSEnable", "SOCKSEnable", "ProxyAutoConfigEnable", "ProxyAutoDiscoveryEnable",
        ]
        return Self(
            primary: info?["PrimaryInterface"] as? String,
            usesProxy: keys.contains { (proxies[$0] as? NSNumber)?.boolValue == true })
    }

    func result(wifi: String, localPage: Bool, externalPage: Bool) -> CampusStatus {
        guard let primary else { return .problem(.routeUnavailable) }
        guard primary == wifi else { return .otherRoute }
        guard localPage else { return .problem(.routeUnavailable) }
        if usesProxy && !externalPage { return .problem(.partialAccess) }
        return .online
    }

    static func verify(
        _ link: CampusLink, route: @Sendable () -> Self = { .current },
        read: @escaping @Sendable (CampusEndpoint) async -> Bool = readSystemPage
    ) async -> CampusStatus {
        let snapshot = route()
        guard snapshot.primary == link.name else {
            return snapshot.result(wifi: link.name, localPage: false, externalPage: false)
        }
        async let local = localPage(read)
        async let foreign = snapshot.usesProxy ? read(.microsoft) : true
        let result = await snapshot.result(wifi: link.name, localPage: local, externalPage: foreign)
        guard !Task.isCancelled, route() == snapshot else { return .problem(.routeUnavailable) }
        return result
    }

    private static func localPage(_ read: @escaping @Sendable (CampusEndpoint) async -> Bool) async -> Bool {
        await withTaskGroup(of: Bool.self) { group in
            for target in [CampusEndpoint.baidu, .tencent] {
                group.addTask { await read(target) }
            }
            for await ready in group where ready {
                group.cancelAll()
                return true
            }
            return false
        }
    }

    private final class NoRedirect: NSObject, URLSessionTaskDelegate, Sendable {
        func urlSession(
            _ session: URLSession, task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
            completionHandler: @escaping @Sendable (URLRequest?) -> Void
        ) { completionHandler(nil) }
    }

    // Ephemeral browser-like HTTPS through the user's normal proxy and DNS.
    // No WebKit cookies, campus credentials, redirect, URL cache or TLS exception.
    static func readSystemPage(_ target: CampusEndpoint) async -> Bool {
        guard [.baidu, .tencent, .microsoft].contains(target), !Task.isCancelled,
            let url = URL(string: "https://\(target.host)\(target.resource)")
        else { return false }
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 5
        config.timeoutIntervalForResource = 6
        let session = URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        do {
            let (bytes, response) = try await session.bytes(from: url)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                http.url == url, http.expectedContentLength <= CampusHTTP.limit
            else { return false }
            var data = Data()
            for try await byte in bytes {
                guard data.count < CampusHTTP.limit, !Task.isCancelled else { return false }
                data.append(byte)
            }
            return CampusHTTP.isOrdinaryPage(String(decoding: data, as: UTF8.self))
        } catch { return false }
    }
}
