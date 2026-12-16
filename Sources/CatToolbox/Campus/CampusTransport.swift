import Foundation
import Network
import Security
import os

/// The browser and probes use this transport. Server trust is left to WebKit or
/// Network.framework. A timeout or a route change closes the actual connection.
final class CampusStream: Sendable {
    let socket: NWConnection
    static let queue = DispatchQueue(label: "local.fairycat.CatToolbox.campus.io", qos: .utility)
    init(_ socket: NWConnection) { self.socket = socket }

    func start(timeout: Double = 6) async throws {
        try Task.checkCancellation()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (resume: CheckedContinuation<Void, Error>) in
                let done = OSAllocatedUnfairLock(initialState: false)
                let finish: @Sendable (Bool) -> Void = { good in
                    let first = done.withLock { state in
                        defer { state = true }
                        return !state
                    }
                    if first {
                        if good { resume.resume() } else { resume.resume(throwing: CampusIssue.unavailable) }
                    }
                }
                socket.stateUpdateHandler = { state in
                    switch state {
                    case .ready: finish(true)
                    case .cancelled, .failed: finish(false)
                    default: break
                    }
                }
                socket.start(queue: Self.queue)
                Self.queue.asyncAfter(deadline: .now() + timeout) { [weak socket] in
                    if !done.withLock({ $0 }) {
                        socket?.forceCancel()
                        finish(false)
                    }
                }
            }
        } onCancel: {
            socket.forceCancel()
        }
        try Task.checkCancellation()
    }

    func send(_ data: Data) async throws {
        try Task.checkCancellation()
        try await withCheckedThrowingContinuation { (resume: CheckedContinuation<Void, Error>) in
            socket.send(
                content: data,
                completion: .contentProcessed { error in
                    if let error { resume.resume(throwing: error) } else { resume.resume() }
                })
        }
    }

    func read(upTo limit: Int, minimum: Int = 1) async throws -> (Data, Bool) {
        try Task.checkCancellation()
        return try await withCheckedThrowingContinuation { resume in
            socket.receive(minimumIncompleteLength: minimum, maximumLength: limit) { bytes, _, eof, error in
                if let error, bytes?.isEmpty != false {
                    resume.resume(throwing: error)
                } else {
                    resume.resume(returning: (bytes ?? Data(), eof || error != nil))
                }
            }
        }
    }

    func exact(_ length: Int) async throws -> [UInt8] {
        guard length > 0, length <= 255 else { throw CampusIssue.blocked }
        let (data, _) = try await read(upTo: length, minimum: length)
        guard data.count == length else { throw CampusIssue.unavailable }
        return Array(data)
    }

    func bound(to interface: NWInterface, address: String) -> Bool {
        guard let path = socket.currentPath, path.status == .satisfied,
            path.usesInterfaceType(.wifi), path.availableInterfaces.contains(interface),
            !path.usesInterfaceType(.other), !path.usesInterfaceType(.wiredEthernet),
            !path.usesInterfaceType(.loopback), !path.usesInterfaceType(.cellular),
            case .hostPort(.ipv4(let host), _) = path.localEndpoint
        else { return false }
        return host.rawValue == IPv4Address(address)?.rawValue
    }

    func close() { socket.forceCancel() }
}

enum CampusReachability: Equatable, Sendable {
    case online
    case login(CampusGate)
    case unknown
}

struct CampusTransport: Sendable {
    let link: CampusLink
    let interface: NWInterface
    let stillCurrent: @Sendable () -> Bool
    private let servers: [IPv4Address]

    init(
        link: CampusLink, interface: NWInterface,
        current: @escaping @Sendable () -> CampusLink? = CampusLink.current
    ) {
        self.link = link
        self.interface = interface
        self.stillCurrent = { current() == link }
        servers = CampusLink.dns(link.name).filter(CampusDNS.usable)
    }

    func connect(
        ip: IPv4Address, port: UInt16, tls: String? = nil, udp: Bool = false,
        timeout: Double = 4
    ) async throws -> CampusStream {
        guard interface.type == .wifi, interface.name == link.name, stillCurrent(),
            let source = IPv4Address(link.address), let port = NWEndpoint.Port(rawValue: port)
        else { throw CampusIssue.changed }
        let options: NWParameters
        if let tls {
            let security = NWProtocolTLS.Options()
            sec_protocol_options_set_tls_server_name(security.securityProtocolOptions, tls)
            options = NWParameters(tls: security, tcp: NWProtocolTCP.Options())
        } else {
            options = udp ? .udp : .tcp
        }
        options.requiredInterface = interface
        options.requiredLocalEndpoint = .hostPort(host: .ipv4(source), port: .any)
        options.preferNoProxies = true
        let stream = CampusStream(NWConnection(host: .ipv4(ip), port: port, using: options))
        do {
            try await stream.start(timeout: timeout)
            guard stream.bound(to: interface, address: link.address), stillCurrent() else {
                throw CampusIssue.changed
            }
            return stream
        } catch {
            stream.close()
            throw error
        }
    }

    func resolve(_ host: String) async throws -> [IPv4Address] {
        if let ip = IPv4Address(host) { return [ip] }
        guard host == "sso.tec.suda.edu.cn" || CampusEndpoint.direct.contains(where: { $0.host == host }) else {
            throw CampusIssue.blocked
        }
        let query = CampusDNS(host: host)
        for dns in servers.prefix(3) {
            try Task.checkCancellation()
            do {
                let channel = try await connect(ip: dns, port: 53, udp: true, timeout: 1.5)
                defer { channel.close() }
                CampusStream.queue.asyncAfter(deadline: .now() + 1.6) { [weak channel] in channel?.close() }
                let response = try await withTaskCancellationHandler {
                    try await channel.send(query.packet)
                    return try await channel.read(upTo: 4096).0
                } onCancel: {
                    channel.close()
                }
                let ips = query.answers(response)
                if !ips.isEmpty { return ips }
            } catch { continue }
        }
        throw CampusIssue.unavailable
    }

    func fetch(_ endpoint: CampusEndpoint) async throws -> Data {
        guard endpoint == .portal || CampusEndpoint.direct.contains(endpoint) else { throw CampusIssue.blocked }
        let https = endpoint != .portal
        let ips = try await resolve(endpoint.host)
        for ip in ips.prefix(2) {
            try Task.checkCancellation()
            do {
                let stream = try await connect(
                    ip: ip, port: https ? 443 : 80, tls: https ? endpoint.host : nil,
                    timeout: https ? 3.5 : 2.5)
                defer { stream.close() }
                CampusStream.queue.asyncAfter(deadline: .now() + 4) { [weak stream] in stream?.close() }
                return try await withTaskCancellationHandler {
                    try await stream.send(endpoint.request)
                    var data = Data()
                    while data.count < CampusHTTP.limit {
                        let (bytes, eof) = try await stream.read(upTo: 16384)
                        data.append(bytes)
                        if eof || CampusHTTP.receivedWholeBody(data) {
                            guard data.count <= CampusHTTP.limit, stillCurrent(),
                                stream.bound(to: interface, address: link.address)
                            else { throw CampusIssue.changed }
                            return data
                        }
                    }
                    throw CampusIssue.unavailable
                } onCancel: {
                    stream.close()
                }
            } catch let error as CampusIssue where error == .changed { throw error } catch { continue }
        }
        throw CampusIssue.unavailable
    }

    static func inspect(portal: Data?, verified: Set<CampusEndpoint>) -> CampusInspection {
        // At least one real website must work, plus a second independent host.
        if verified.intersection(CampusEndpoint.direct).count >= 2 { return .online }
        if let portal { return CampusHTTP.inspectPortal(portal) }
        return .unknown
    }

    func check() async -> CampusReachability { await inspect().reachability }

    static func gather(
        includePortal: Bool, current: @escaping @Sendable () -> Bool,
        read: @escaping @Sendable (CampusEndpoint) async throws -> Data
    ) async -> CampusInspection {
        enum Reply: Sendable {
            case value(CampusEndpoint, Data?)
            case timeout
        }
        let endpoints = CampusEndpoint.direct + (includePortal ? [.portal] : [])
        guard current(), !Task.isCancelled else { return .unknown }
        return await withTaskGroup(of: Reply.self) { group in
            for endpoint in endpoints {
                group.addTask { .value(endpoint, try? await read(endpoint)) }
            }
            group.addTask {
                try? await Task.sleep(for: .seconds(5))
                return .timeout
            }
            defer { group.cancelAll() }
            var portal: Data?
            var verified = Set<CampusEndpoint>()
            var completed = 0
            for await reply in group {
                guard !Task.isCancelled, current() else { return .unknown }
                switch reply {
                case .value(let endpoint, let data):
                    if endpoint == .portal {
                        portal = data
                    } else if let data, CampusHTTP.verified(endpoint, response: data) {
                        verified.insert(endpoint)
                        if verified.count >= 2 { return .online }
                    }
                case .timeout: return Self.inspect(portal: portal, verified: verified)
                }
                completed += 1
                if completed == endpoints.count { break }
            }
            return Self.inspect(portal: portal, verified: verified)
        }
    }

    func inspect(includePortal: Bool = true) async -> CampusInspection {
        await Self.gather(includePortal: includePortal, current: stillCurrent, read: fetch)
    }
}
