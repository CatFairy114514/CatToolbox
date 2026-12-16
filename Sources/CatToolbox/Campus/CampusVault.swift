import Foundation
import os

/// A signed, embedded XPC service owns the account. A rebuild of the toolbox
/// may change the app's Keychain partition, but not the embedded service's.
actor CampusVault {
    typealias Readiness = CampusReadiness
    private final class Completion: Sendable {
        let value: OSAllocatedUnfairLock<CheckedContinuation<Data?, Never>?>
        init(_ call: CheckedContinuation<Data?, Never>) {
            value = OSAllocatedUnfairLock(initialState: call)
        }

        func resolve(_ data: Data?) {
            let continuation = value.withLock { stored in
                defer { stored = nil }
                return stored
            }
            continuation?.resume(returning: data)
        }
    }

    private func request(_ operation: String, input: Data? = nil, foreground: Bool = false) async throws -> Data {
        guard !Task.isCancelled, Bundle.main.bundleIdentifier == VaultIdentity.hostID,
            let check = VaultIdentity.peerRequirement(service: true)
        else { throw CampusIssue.keychain }
        let client = NSXPCConnection(serviceName: VaultIdentity.serviceID)
        client.setCodeSigningRequirement(check)
        client.remoteObjectInterface = NSXPCInterface(with: CampusVaultWire.self)
        defer { client.invalidate() }
        let result: Data? = await withCheckedContinuation { continuation in
            let done = Completion(continuation)
            client.interruptionHandler = { done.resolve(nil) }
            client.invalidationHandler = { done.resolve(nil) }
            client.resume()
            DispatchQueue.global().asyncAfter(deadline: .now() + (foreground ? 120 : 8)) { done.resolve(nil) }
            guard
                let proxy = client.remoteObjectProxyWithErrorHandler({ _ in done.resolve(nil) })
                    as? CampusVaultWire
            else {
                done.resolve(nil)
                return
            }
            proxy.perform(operation, input: input) { done.resolve($0) }
        }
        guard let result, result.count <= 8192, !Task.isCancelled else { throw CampusIssue.keychain }
        return result
    }

    func load() async throws -> CampusAccount {
        let data = try await request("read")
        guard let account = try? JSONDecoder().decode(CampusAccount.self, from: data),
            let valid = CampusAccount(name: account.name, password: account.password)
        else { throw CampusIssue.keychain }
        return valid
    }

    func readiness(allowLegacy: Bool, versionTwo: Bool) async -> Readiness {
        let op = allowLegacy ? (versionTwo ? "check2" : "check1") : "check"
        guard let data = try? await request(op) else { return .unavailable }
        return Readiness(rawValue: String(decoding: data, as: UTF8.self)) ?? .unavailable
    }

    func save(_ account: CampusAccount) async throws {
        _ = try await request("save", input: JSONEncoder().encode(account))
    }

    func migrate(versionTwo: Bool) async throws {
        _ = try await request(versionTwo ? "migrate2" : "migrate1", foreground: true)
    }

    func remove() async throws {
        _ = try await request("remove", foreground: true)
    }
}
