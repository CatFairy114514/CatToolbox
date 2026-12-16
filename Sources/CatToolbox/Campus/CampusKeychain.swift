import Foundation
import LocalAuthentication
import Security

#if VAULT_SERVICE || DEBUG
    /// The legacy file-based macOS Keychain can still display an ACL password
    /// dialog even with a non-interactive LAContext. Keep the synchronous Security
    /// call on one thread, serialize the setting and always restore its old value.
    enum CampusSilentKeychain {
        private static let lock = NSLock()

        static func perform<T>(_ body: () throws -> T) throws -> T {
            try lock.withLock {
                var previous = DarwinBoolean(true)
                guard SecKeychainGetUserInteractionAllowed(&previous) == errSecSuccess,
                    SecKeychainSetUserInteractionAllowed(false) == errSecSuccess
                else { throw CampusIssue.keychain }
                defer { _ = SecKeychainSetUserInteractionAllowed(previous.boolValue) }
                return try body()
            }
        }
    }

    /// Use the creating app's default Keychain ACL. The legacy slot is retained
    /// for rollback. A login always uses the new slot, never stale credentials.
    actor CampusKeychain {
        typealias Readiness = CampusReadiness
        private enum Slot: String, CaseIterable {
            case legacy = "shared-login"
            case versionTwo = "shared-login-v2"
            case current = "shared-login-v3"
        }

        private let service: String
        #if VAULT_CHECK
            init() { service = "local.fairycat.CatToolbox.fixture." + VaultIdentity.hostID }
        #else
            init() { service = "local.fairycat.CatToolbox.campus" }
        #endif

        #if DEBUG
            init(testID: UUID) { service = "local.fairycat.CatToolbox.test." + testID.uuidString }
        #endif

        private func query(_ slot: Slot) -> [String: Any] {
            [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: slot.rawValue,
                kSecAttrSynchronizable as String: false,
            ]
        }

        private func read(_ slot: Slot, interactive: Bool = false) throws -> CampusAccount? {
            var lookup = query(slot)
            if !interactive {
                let quiet = LAContext()
                quiet.interactionNotAllowed = true
                lookup[kSecUseAuthenticationContext as String] = quiet
            }
            lookup[kSecReturnData as String] = true
            lookup[kSecMatchLimit as String] = kSecMatchLimitOne
            var value: CFTypeRef?
            let result: OSStatus
            if interactive {
                result = SecItemCopyMatching(lookup as CFDictionary, &value)
            } else {
                result = try CampusSilentKeychain.perform { SecItemCopyMatching(lookup as CFDictionary, &value) }
            }
            if result == errSecItemNotFound { return nil }
            guard result == errSecSuccess, let data = value as? Data,
                let account = try? JSONDecoder().decode(CampusAccount.self, from: data),
                let valid = CampusAccount(name: account.name, password: account.password)
            else { throw CampusIssue.keychain }
            return valid
        }

        func save(_ account: CampusAccount) throws {
            try store(account, replace: true)
        }

        private func store(_ account: CampusAccount, replace: Bool) throws {
            let identity = query(.current)
            var item = identity
            let bytes = try JSONEncoder().encode(account)
            item[kSecValueData as String] = bytes
            item[kSecAttrLabel as String] = "Cat 的工具箱 · 校园网（后台认证）"
            item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            let result = try CampusSilentKeychain.perform {
                let status = SecItemAdd(item as CFDictionary, nil)
                if status == errSecDuplicateItem && replace {
                    return SecItemUpdate(
                        identity as CFDictionary, [kSecValueData as String: bytes] as CFDictionary)
                }
                return status
            }
            guard result == errSecSuccess, let verified = try read(.current),
                verified.name == account.name, verified.password == account.password
            else { throw CampusIssue.keychain }
        }

        func load() throws -> CampusAccount {
            guard let account = try read(.current) else { throw CampusIssue.keychain }
            return account
        }

        // Called only from the account settings view. Never use a previous
        // version's password after the new record has been established.
        func readiness(allowLegacy: Bool, versionTwo: Bool = false) -> Readiness {
            do {
                if try read(.current) != nil { return .ready }
            } catch { return .unavailable }
            guard allowLegacy else { return .unavailable }
            let previous: CampusAccount
            do {
                guard let account = try read(versionTwo ? .versionTwo : .legacy) else { return .unavailable }
                previous = account
            } catch { return .legacy }
            do {
                try store(previous, replace: false)
                return .ready
            } catch { return .unavailable }
        }

        // Only the explicit foreground migration action can request one-time
        // permission for the old item. No ACL edits or permanent grant required.
        func migrate(versionTwo: Bool = false) throws {
            if try read(.current) != nil { return }
            guard let old = try read(versionTwo ? .versionTwo : .legacy, interactive: true) else {
                throw CampusIssue.keychain
            }
            try store(old, replace: false)
        }

        func remove() throws {
            for slot in Slot.allCases {
                let result = SecItemDelete(query(slot) as CFDictionary)
                guard result == errSecSuccess || result == errSecItemNotFound else { throw CampusIssue.keychain }
            }
        }
    }

#endif
