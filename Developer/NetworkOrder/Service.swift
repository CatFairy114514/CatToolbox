import Foundation
import SystemConfiguration

private func activeUser(_ user: uid_t) -> Bool {
    var console = uid_t.max
    guard SCDynamicStoreCopyConsoleUser(nil, &console, nil) != nil else { return false }
    return LineServiceIdentity.accepts(user: user, owner: LineServiceOwner.uid, console: console)
}

/// This binary has no shell, path, configuration-file or generic command interface.
/// Each connection is bound to the active local account at accept and at write time.
private final class OrderHandler: NSObject, LineServiceWire, Sendable {
    let user: uid_t
    let worker: OrderWorker
    init(user: uid_t, worker: OrderWorker) {
        self.user = user
        self.worker = worker
    }

    func changeOrder(_ data: Data, reply: @escaping @Sendable (String) -> Void) {
        worker.submit(data, user: user, reply: reply)
    }
}

private final class OrderWorker: Sendable {
    private let queue = DispatchQueue(label: LineServiceIdentity.serviceID)
    private let timeout: DispatchSourceTimer

    init() {
        timeout = DispatchSource.makeTimerSource(queue: queue)
        timeout.setEventHandler { exit(0) }
        timeout.schedule(deadline: .now() + 25)
        timeout.resume()
    }

    func submit(_ data: Data, user: uid_t, reply: @escaping @Sendable (String) -> Void) {
        queue.async { [self] in
            timeout.schedule(deadline: .now() + 25)
            do {
                guard activeUser(user) else { throw LineIssue.authorization }
                let command = try LineCommand.decode(data)
                guard let prefs = SCPreferencesCreate(nil, LineInventory.client, nil) else {
                    throw LineIssue.unavailable
                }
                try LineWriter.locked(prefs) { current, commit, apply in
                    let order = try command.validate(current)
                    guard order != current.order else { return }
                    guard activeUser(user) else { throw LineIssue.authorization }
                    try LineWriter.perform(order, original: current.order, commit: commit, apply: apply)
                }
                reply(LineServiceIdentity.success)
            } catch {
                reply(((error as? LineIssue) ?? .service).rawValue)
            }
        }
    }
}

private final class OrderListener: NSObject, NSXPCListenerDelegate, Sendable {
    let worker = OrderWorker()
    let requirement: String
    init(requirement: String) { self.requirement = requirement }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        let user = connection.effectiveUserIdentifier
        guard activeUser(user) else { return false }
        connection.setCodeSigningRequirement(requirement)
        connection.exportedInterface = NSXPCInterface(with: LineServiceWire.self)
        connection.exportedObject = OrderHandler(user: user, worker: worker)
        connection.resume()
        return true
    }
}

@main
struct OrderService {
    static func main() {
        guard CommandLine.arguments.count == 1, geteuid() == 0, getppid() == 1,
            let check = LineServiceIdentity.peerRequirement(service: false)
        else { exit(1) }
        let server = OrderListener(requirement: check)
        let listener = NSXPCListener(machServiceName: LineServiceIdentity.serviceID)
        listener.delegate = server
        listener.resume()
        withExtendedLifetime((listener, server)) { dispatchMain() }
    }
}
