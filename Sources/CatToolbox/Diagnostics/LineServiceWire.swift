import CryptoKit
import Foundation
import Security

/// The only IPC operation is replacing the order of existing physical services.
/// The service does not accept paths, executables, account data or general preferences.
@objc(CatNetworkOrderWire)
protocol LineServiceWire {
    func changeOrder(_ command: Data, reply: @escaping @Sendable (String) -> Void)
}

enum LineServiceIdentity {
    static let hostID = "local.fairycat.CatToolbox"
    static let serviceID = hostID + ".NetworkOrder"
    static let plist = serviceID + ".plist"
    static let success = "updated"

    /// Both processes pin the peer to their own signing certificate. Nothing
    /// in the request can choose the identity or weaken this requirement.
    static func peerRequirement(service: Bool) -> String? {
        var running: SecCode?
        var code: SecStaticCode?
        var info: CFDictionary?
        guard SecCodeCopySelf([], &running) == errSecSuccess, let running,
            SecCodeCopyStaticCode(running, [], &code) == errSecSuccess, let code,
            SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info)
                == errSecSuccess,
            let dictionary = info as? [String: Any],
            dictionary[kSecCodeInfoIdentifier as String] as? String == (service ? hostID : serviceID),
            let certificates = dictionary[kSecCodeInfoCertificates as String] as? [SecCertificate],
            let leaf = certificates.first
        else { return nil }
        let hash = Insecure.SHA1.hash(data: SecCertificateCopyData(leaf) as Data)
            .map { String(format: "%02X", $0) }.joined()
        let peer = service ? serviceID : hostID
        return
            "identifier \"\(peer)\" and certificate leaf = H\"\(hash)\" and !(entitlement[\"com.apple.security.get-task-allow\"] exists)"
    }

    static func accepts(user: uid_t, owner: uid_t, console: uid_t) -> Bool {
        user > 0 && user != uid_t.max && user == owner && user == console
    }
}

struct LineCommand: Codable, Sendable {
    private struct Slot: Codable, Equatable, Sendable {
        let device: String
        let enabled: Bool
        let kind: String
        let id: String

        init(_ line: NetworkLine) {
            device = line.device
            enabled = line.enabled
            kind = String(describing: line.kind)
            id = line.id
        }

        var physical: Bool {
            device.hasPrefix("en") && (3...12).contains(device.utf8.count)
                && device.utf8.dropFirst(2).allSatisfy { (48...57).contains($0) }
        }
    }

    private let schema: Int
    private let issued: TimeInterval
    private let location: String
    private let order: [String]
    private let slots: [Slot]
    private let proposal: [String]
    private let preferred: String?
    private static let maximumSize = 65536

    init(
        before: NetworkLines, proposal: [String], preferred: String?,
        now: TimeInterval = ProcessInfo.processInfo.systemUptime
    ) {
        schema = 1
        issued = now
        location = before.location
        order = before.order
        slots = before.choices.map(Slot.init)
        self.proposal = proposal
        self.preferred = preferred
    }

    func encoded() throws -> Data {
        let data = try JSONEncoder().encode(self)
        guard data.count <= Self.maximumSize else { throw LineIssue.unsupported }
        return data
    }

    static func decode(_ data: Data) throws -> Self {
        guard data.count <= maximumSize, let command = try? JSONDecoder().decode(Self.self, from: data),
            command.schema == 1, !command.order.isEmpty, command.order.count <= 256,
            command.proposal.count == command.order.count, command.slots.count <= command.order.count
        else { throw LineIssue.unsupported }
        return command
    }

    /// Check a fresh, locked system snapshot. A restore can only permute the
    /// same allowed slots. A promotion must also be the exact stable move.
    func validate(_ current: NetworkLines, now: TimeInterval = ProcessInfo.processInfo.systemUptime) throws
        -> [String]
    {
        guard schema == 1, (0...6).contains(now - issued), location == current.location,
            order == current.order, slots == current.choices.map(Slot.init), current.allows(proposal)
        else { throw LineIssue.changed }
        let moved = Set(zip(order, proposal).compactMap { $0 == $1 ? nil : $0 })
        let allowed = Set(slots.filter { $0.enabled && $0.physical }.map(\.id))
        guard moved.isSubset(of: allowed) else { throw LineIssue.unsupported }
        if let preferred {
            guard try current.preferring(preferred) == proposal else { throw LineIssue.changed }
        }
        return proposal
    }
}
