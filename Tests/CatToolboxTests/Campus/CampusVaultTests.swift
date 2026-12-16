import Foundation
import Security
import Testing

@testable import CatToolbox

#if DEBUG
    @Suite(.serialized)
    struct CampusVaultTests {
        private func interactionAllowed() throws -> Bool {
            var current = DarwinBoolean(true)
            guard SecKeychainGetUserInteractionAllowed(&current) == errSecSuccess else {
                throw CampusIssue.keychain
            }
            return current.boolValue
        }

        @Test func silentScopeRestoresInteractionOnSuccessAndFailure() throws {
            let initial = try interactionAllowed()
            let allowedInside = try CampusSilentKeychain.perform { try interactionAllowed() }
            #expect(!allowedInside)
            #expect(try interactionAllowed() == initial)
            #expect(throws: CampusIssue.keychain) {
                try CampusSilentKeychain.perform { () throws -> Void in
                    throw CampusIssue.keychain
                }
            }
            #expect(try interactionAllowed() == initial)
        }

        // Opt-in Keychain integration tests use a unique synthetic service and
        // fake data. All test items are removed even on a failed assertion.
        private struct Fixture {
            let id = UUID()
            var vault: CampusKeychain { CampusKeychain(testID: id) }
            private func query(_ slot: String) -> [String: Any] {
                [
                    kSecClass as String: kSecClassGenericPassword,
                    kSecAttrService as String: "local.fairycat.CatToolbox.test." + id.uuidString,
                    kSecAttrAccount as String: slot,
                    kSecAttrSynchronizable as String: false,
                ]
            }

            func addLegacy() throws {
                let old = CampusAccount(name: "fixture", password: "local-only-old")!
                var item = query("shared-login")
                item[kSecValueData as String] = try JSONEncoder().encode(old)
                let status = try CampusSilentKeychain.perform { SecItemAdd(item as CFDictionary, nil) }
                try #require(status == errSecSuccess)
            }

            func clear() {
                for slot in ["shared-login", "shared-login-v2", "shared-login-v3"] {
                    let result = try? CampusSilentKeychain.perform { SecItemDelete(query(slot) as CFDictionary) }
                    #expect(result == errSecSuccess || result == errSecItemNotFound)
                }
            }
        }

        @Test(.enabled(if: ProcessInfo.processInfo.environment["CAT_TEST_KEYCHAIN"] == "1"))
        func silentSaveUpdateAndReopen() async throws {
            let fixture = Fixture()
            defer { fixture.clear() }
            let store = fixture.vault
            #expect(await store.readiness(allowLegacy: true) == .unavailable)
            for value in ["local-only-first", "local-only-updated"] {
                try await store.save(CampusAccount(name: "fixture", password: value)!)
                #expect(await fixture.vault.readiness(allowLegacy: false) == .ready)
                let reopened = try await fixture.vault.load()
                #expect(reopened.password == value)
            }
            try await store.remove()
            #expect(await fixture.vault.readiness(allowLegacy: false) == .unavailable)
        }

        @Test(.enabled(if: ProcessInfo.processInfo.environment["CAT_TEST_KEYCHAIN"] == "1"))
        func legacyIsMigratedOnlyOnceAndNeverUsedForLogin() async throws {
            let fixture = Fixture()
            defer { fixture.clear() }
            try fixture.addLegacy()
            let store = fixture.vault
            await #expect(throws: CampusIssue.keychain) { _ = try await store.load() }
            #expect(await store.readiness(allowLegacy: false) == .unavailable)
            #expect(await store.readiness(allowLegacy: true) == .ready)
            let first = try await store.load()
            #expect(first.password == "local-only-old")
            try await store.save(CampusAccount(name: "fixture", password: "new-value")!)
            try await fixture.vault.migrate()
            let latest = try await fixture.vault.load()
            #expect(latest.password == "new-value")
            try await store.remove()
            #expect(await store.readiness(allowLegacy: true) == .unavailable)
        }
    }

#endif
