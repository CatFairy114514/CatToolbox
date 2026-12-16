import Foundation
import Network

/// One short-lived, authenticated loopback endpoint per WebKit session. It can
/// reach exactly the school hosts below. TLS remains end-to-end in WebKit.
actor CampusRelay {
    struct Destination: Equatable, Sendable {
        let host: String
        let port: UInt16

        init?(_ host: String, _ port: UInt16) {
            let normalized = host.lowercased()
            switch (normalized, port) {
            case ("10.30.45.4", 80), ("10.9.1.3", 80), ("10.9.1.3", 801), ("sso.tec.suda.edu.cn", 443):
                self.host = normalized
                self.port = port
            default: return nil
            }
        }
    }

    struct Access: Sendable {
        let port: NWEndpoint.Port
        let user: String
        let key: String

        func proxy() -> ProxyConfiguration {
            let endpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: port)
            var proxy = ProxyConfiguration(socksv5Proxy: endpoint)
            proxy.applyCredential(username: user, password: key)
            proxy.allowFailover = false
            return proxy
        }
    }

    private let user = UUID().uuidString
    private let key = UUID().uuidString
    private var listener: NWListener?
    private var clients: [UUID: Task<Void, Never>] = [:]
    private let dial: @Sendable (Destination) async throws -> CampusStream
    private let current: @Sendable () -> Bool

    init(transport: CampusTransport) {
        self.current = transport.stillCurrent
        self.dial = { destination in
            let ips = try await transport.resolve(destination.host)
            for ip in ips.prefix(2) {
                try Task.checkCancellation()
                if let remote = try? await transport.connect(ip: ip, port: destination.port) { return remote }
            }
            throw CampusIssue.unavailable
        }
    }

    #if DEBUG
        init(
            testDial: @escaping @Sendable (Destination) async throws -> CampusStream,
            current: @escaping @Sendable () -> Bool = { true }
        ) {
            self.dial = testDial
            self.current = current
        }
    #endif

    func start() async throws -> Access {
        guard current(), listener == nil else { throw CampusIssue.changed }
        let config = NWParameters.tcp
        config.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        config.requiredInterfaceType = .loopback
        let server = try NWListener(using: config)
        listener = server
        let (states, emitter) = AsyncStream<NWListener.State>.makeStream()
        server.stateUpdateHandler = { state in emitter.yield(state) }
        server.newConnectionHandler = { [weak self] connection in
            Task { await self?.accept(connection) }
        }
        server.start(queue: CampusStream.queue)
        CampusStream.queue.asyncAfter(deadline: .now() + 3) { emitter.finish() }
        for await state in states {
            switch state {
            case .ready:
                if let port = server.port, current(), !Task.isCancelled {
                    return Access(port: port, user: user, key: key)
                }
                fallthrough
            case .cancelled, .failed:
                stop()
                throw CampusIssue.unavailable
            default: break
            }
        }
        stop()
        throw CampusIssue.unavailable
    }

    func stop() {
        listener?.cancel()
        listener = nil
        for task in clients.values { task.cancel() }
        clients.removeAll()
    }

    private func accept(_ socket: NWConnection) {
        guard listener != nil, clients.count < 32, current(),
            case .hostPort(.ipv4(let ip), _) = socket.endpoint, ip.rawValue == IPv4Address.loopback.rawValue
        else {
            socket.forceCancel()
            return
        }
        let id = UUID()
        let client = CampusStream(socket)
        clients[id] = Task { [weak self] in
            guard let self else {
                client.close()
                return
            }
            await withTaskCancellationHandler {
                try? await self.serve(client)
            } onCancel: {
                client.close()
            }
            client.close()
            await self.finished(id)
        }
    }

    private func finished(_ id: UUID) { clients[id] = nil }

    private func serve(_ local: CampusStream) async throws {
        try await local.start(timeout: 3)
        // Limit unauthenticated handshakes even for a malicious local client.
        let handshaking = Task {
            try await Task.sleep(for: .seconds(6))
            local.close()
        }
        defer { handshaking.cancel() }
        let greeting = try await local.exact(2)
        guard greeting[0] == 5, try await local.exact(Int(greeting[1])).contains(2) else {
            throw CampusIssue.blocked
        }
        try await local.send(Data([5, 2]))
        let auth = try await local.exact(2)
        guard auth == [1, UInt8(user.utf8.count)],
            try await local.exact(Int(auth[1])) == Array(user.utf8),
            try await local.exact(1) == [UInt8(key.utf8.count)],
            try await local.exact(key.utf8.count) == Array(key.utf8)
        else { throw CampusIssue.blocked }
        try await local.send(Data([1, 0]))
        let header = try await local.exact(4)
        guard header.prefix(3) == [5, 1, 0] else { throw CampusIssue.blocked }
        let host: String
        switch header[3] {
        case 1: host = try await local.exact(4).map { String($0) }.joined(separator: ".")
        case 3:
            let size = try await local.exact(1)[0]
            host = String(decoding: try await local.exact(Int(size)), as: UTF8.self)
        default: throw CampusIssue.blocked
        }
        let bytes = try await local.exact(2)
        let port = UInt16(bytes[0]) << 8 | UInt16(bytes[1])
        guard let destination = Destination(host, port), current() else {
            try await local.send(Data([5, 2, 0, 1, 0, 0, 0, 0, 0, 0]))
            throw CampusIssue.blocked
        }
        handshaking.cancel()
        let remote = try await dial(destination)
        defer { remote.close() }
        guard current() else { throw CampusIssue.changed }
        try await local.send(Data([5, 0, 0, 1, 0, 0, 0, 0, 0, 0]))
        try await withTaskCancellationHandler {
            try await withThrowingTaskGroup(of: Void.self) { group in
                for (from, to) in [(local, remote), (remote, local)] {
                    group.addTask { [current] in
                        while !Task.isCancelled {
                            let (data, eof) = try await from.read(upTo: 65536)
                            guard current() else { throw CampusIssue.changed }
                            if !data.isEmpty { try await to.send(data) }
                            if eof || data.isEmpty { return }
                        }
                    }
                }
                defer {
                    group.cancelAll()
                    local.close()
                    remote.close()
                }
                _ = try await group.next()
            }
        } onCancel: {
            local.close()
            remote.close()
        }
    }
}
