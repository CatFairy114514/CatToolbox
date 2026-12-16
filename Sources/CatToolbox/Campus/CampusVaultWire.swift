import CryptoKit
import Foundation
import Security

struct CampusAccount: Codable, Sendable {
    let name: String
    let password: String

    init?(name: String, password: String) {
        let login = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !login.isEmpty, !password.isEmpty, login.utf8.count <= 256, password.utf8.count <= 512,
            !login.contains(where: { $0.isWhitespace || $0.isNewline }),
            !password.contains("\0")
        else { return nil }
        self.name = login
        self.password = password
    }
}

enum CampusReadiness: String, Sendable {
    case unknown, ready, legacy, unavailable
}

@objc(CatCampusVaultWire)
protocol CampusVaultWire {
    func perform(_ operation: String, input: Data?, reply: @escaping @Sendable (Data?) -> Void)
}

enum VaultIdentity {
    #if VAULT_CHECK
        static let hostID = "local.fairycat.CatToolbox.VaultTestHost"
    #else
        static let hostID = "local.fairycat.CatToolbox"
    #endif
    static let serviceID = hostID + ".CampusVault"

    // Both endpoints obtain the expected signing identity from their own
    // signed code. Never accept a requested identifier or certificate on IPC.
    static func peerRequirement(service: Bool) -> String? {
        var running: SecCode?
        var code: SecStaticCode?
        var info: CFDictionary?
        guard SecCodeCopySelf([], &running) == errSecSuccess, let running,
            SecCodeCopyStaticCode(running, [], &code) == errSecSuccess, let code,
            SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info)
                == errSecSuccess,
            let dictionary = info as? [String: Any],
            let certificates = dictionary[kSecCodeInfoCertificates as String] as? [SecCertificate],
            let leaf = certificates.first
        else { return nil }
        let hash = Insecure.SHA1.hash(data: SecCertificateCopyData(leaf) as Data)
            .map { String(format: "%02X", $0) }.joined()
        return "identifier \"\(service ? serviceID : hostID)\" and certificate leaf = H\"\(hash)\""
    }
}
