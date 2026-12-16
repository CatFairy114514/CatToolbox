import Foundation

enum CampusIssue: Error { case keychain }

private final class VaultServer: NSObject, NSXPCListenerDelegate, CampusVaultWire, Sendable {
    private let vault = CampusKeychain()

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        guard connection.effectiveUserIdentifier == geteuid(),
            let check = VaultIdentity.peerRequirement(service: false)
        else { return false }
        connection.setCodeSigningRequirement(check)
        connection.exportedInterface = NSXPCInterface(with: CampusVaultWire.self)
        connection.exportedObject = self
        connection.resume()
        return true
    }

    func perform(_ operation: String, input: Data?, reply: @escaping @Sendable (Data?) -> Void) {
        guard (input?.count ?? 0) <= 8192, (operation == "save") == (input != nil) else {
            reply(nil)
            return
        }
        Task { [vault] in
            do {
                switch operation {
                case "read":
                    reply(try JSONEncoder().encode(await vault.load()))
                    return
                case "save":
                    guard let input, let submitted = try? JSONDecoder().decode(CampusAccount.self, from: input),
                        let valid = CampusAccount(name: submitted.name, password: submitted.password)
                    else { throw CampusIssue.keychain }
                    try await vault.save(valid)
                case "check", "check1", "check2":
                    let value = await vault.readiness(
                        allowLegacy: operation != "check", versionTwo: operation == "check2")
                    reply(Data(value.rawValue.utf8))
                    return
                case "migrate1", "migrate2": try await vault.migrate(versionTwo: operation == "migrate2")
                case "remove": try await vault.remove()
                default: throw CampusIssue.keychain
                }
                reply(Data())
            } catch { reply(nil) }
        }
    }
}

@main
struct VaultEntry {
    static func main() {
        guard Bundle.main.bundleIdentifier == VaultIdentity.serviceID else { exit(1) }
        let server = VaultServer()
        let listener = NSXPCListener.service()
        listener.delegate = server
        withExtendedLifetime(server) { listener.resume() }
    }
}
