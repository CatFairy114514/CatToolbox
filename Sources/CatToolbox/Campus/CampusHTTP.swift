import Foundation

enum CampusGate: String, Codable, Sendable { case first, second }

enum CampusEndpoint: Hashable, Sendable {
    case portal, internet, baidu, tencent, microsoft
    static let direct: [Self] = [.baidu, .tencent, .internet]
    var host: String {
        switch self {
        case .portal: "10.9.1.3"
        case .internet: "captive.apple.com"
        case .baidu: "www.baidu.com"
        case .tencent: "www.qq.com"
        case .microsoft: "www.microsoft.com"
        }
    }
    var resource: String {
        switch self {
        case .portal: "/"
        case .internet: "/hotspot-detect.html"
        default: "/robots.txt"
        }
    }
    var request: Data {
        Data(
            "GET \(resource) HTTP/1.0\r\nHost: \(host)\r\nConnection: close\r\nCache-Control: no-cache\r\nAccept-Encoding: identity\r\n\r\n"
                .utf8)
    }
}

/// A portal URL is only held for the duration of one Wi-Fi probe and
/// the corresponding first-gate session. Never persist or log its query.
enum CampusInspection: Sendable {
    case online
    case first(URL)
    case second, unknown

    var reachability: CampusReachability {
        switch self {
        case .online: .online
        case .first: .login(.first)
        case .second: .login(.second)
        case .unknown: .unknown
        }
    }
}

enum CampusHTTP {
    static let limit = 64 * 1024

    private static func splitResponse(_ data: Data) -> (Int, [String: String], Data)? {
        guard data.count <= limit,
            let split = data.range(of: Data("\r\n\r\n".utf8)),
            let header = String(data: data[..<split.lowerBound], encoding: .utf8)
        else { return nil }
        let lines = header.components(separatedBy: "\r\n")
        let first = lines[0].split(separator: " ")
        guard first.count >= 2, ["HTTP/1.0", "HTTP/1.1"].contains(String(first[0])),
            let code = Int(first[1])
        else { return nil }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { return nil }
            let name = line[..<colon].lowercased()
            if headers[name] != nil && ["location", "content-length"].contains(name) { return nil }
            headers[name] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        // The client requests HTTP/1.0, no transfer coding, no compression.
        guard headers["transfer-encoding"] == nil,
            (headers["content-encoding"] ?? "identity").lowercased() == "identity"
        else { return nil }
        return (code, headers, data[split.upperBound...])
    }

    // Dr.COM keeps the connection open even when we request Connection: close.
    // Content-Length is in bytes, before the GB2312/UTF-8 decode. Without it we
    // wait for EOF. A partial response never passes the final parse.
    static func receivedWholeBody(_ data: Data) -> Bool {
        guard let (_, headers, body) = splitResponse(data),
            let value = headers["content-length"], let length = Int(value)
        else { return false }
        return body.count == length
    }

    private static func parse(_ data: Data) -> (Int, [String: String], String)? {
        guard let (code, headers, body) = splitResponse(data) else { return nil }
        if let length = headers["content-length"], Int(length) != body.count { return nil }
        // Dr.COM serves GB2312, sometimes declared only in the HTML meta tag.
        // GB18030 includes GB2312. Decode before checking the exact page title.
        let gb = String.Encoding(
            rawValue: CFStringConvertEncodingToNSStringEncoding(
                CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
        let text = String(data: body, encoding: .utf8) ?? String(data: body, encoding: gb)
        return (code, headers, text ?? String(decoding: body, as: UTF8.self))
    }

    private static func secondLogin(_ body: String) -> Bool {
        // Login templates include authsuccess even before the user logs in.
        // Never infer a session from that setting, a password field, or a brand alone.
        func contains(_ pattern: String) -> Bool {
            body.range(of: pattern, options: .regularExpression) != nil
        }
        return contains(#"(?i)<title\s*>\s*上网登录页\s*</title\s*>"#)
            && contains(#"\bauthuserfield\s*=\s*(['"])DDDDD\1\s*;"#)
            && contains(#"\bauthpassfield\s*=\s*(['"])upass\1\s*;"#)
            && body.contains("Dr.COM")
    }

    static func stage(_ response: Data) -> CampusGate? {
        if case .login(let gate) = inspectPortal(response).reachability { return gate }
        return nil
    }

    static func inspectPortal(_ response: Data) -> CampusInspection {
        guard let (code, headers, body) = parse(response) else { return .unknown }
        let entry = #"http://10\.30\.45\.4/eportal/(?:index|guest)\.jsp(?:\?[^\s"'<>]*)?"#
        let raw: String
        if [301, 302, 303, 307, 308].contains(code), let location = headers["location"] {
            guard location.range(of: #"^"# + entry + #"\z"#, options: .regularExpression) != nil else {
                return .unknown
            }
            raw = location
        } else {
            guard code == 200,
                body.range(
                    of: #"(?i)<title\s*>\s*(?:注销页|注销|下线|退出登录)\s*</title\s*>"#,
                    options: .regularExpression) == nil
            else { return .unknown }
            if secondLogin(body) { return .second }
            // Read the literal target once. Do not run the gateway's redirect
            // script, replay a historical URL or request a second dynamic ticket.
            let script =
                #"<[Ss][Cc][Rr][Ii][Pp][Tt]\b[^>]*>\s*(?:(?:window|top|self|document|parent)\.)*location(?:\.href)?\s*(?:=\s*|\.replace\(\s*)(["'])("#
                + entry + #")\1"#
            guard let regex = try? NSRegularExpression(pattern: script) else { return .unknown }
            let matches = regex.matches(in: body, range: NSRange(body.startIndex..., in: body))
            guard matches.count == 1, let match = matches.first,
                let range = Range(match.range(at: 2), in: body)
            else { return .unknown }
            raw = String(body[range])
        }
        guard !raw.contains("\\"), let target = URL(string: raw),
            target.scheme == "http", target.host == "10.30.45.4", target.port == nil,
            target.user == nil, target.password == nil,
            ["/eportal/index.jsp", "/eportal/guest.jsp"].contains(target.path)
        else { return .unknown }
        return .first(target)
    }

    static func isOnline(response: Data) -> Bool {
        guard let (code, _, body) = parse(response), code == 200 else { return false }
        return body.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            == "<html><head><title>success</title></head><body>success</body></html>"
    }

    // Captive networks sometimes allow operating-system probe hosts through
    // before authentication. One successful Apple response is insufficient.
    static func isOrdinaryPage(_ body: String) -> Bool {
        guard body.utf8.count <= limit, !body.contains("<"), !body.contains("\0") else { return false }
        // The QQ endpoint uses literal backslash-n separators in its text file.
        let lines = body.lowercased().replacingOccurrences(of: #"\n"#, with: "\n")
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        return lines.contains { $0.hasPrefix("user-agent:") }
            && lines.contains { $0.hasPrefix("allow:") || $0.hasPrefix("disallow:") }
    }

    static func verified(_ endpoint: CampusEndpoint, response: Data) -> Bool {
        if endpoint == .internet { return isOnline(response: response) }
        guard endpoint != .portal, let (code, headers, body) = parse(response), code == 200,
            headers["location"] == nil
        else { return false }
        return isOrdinaryPage(body)
    }
}
