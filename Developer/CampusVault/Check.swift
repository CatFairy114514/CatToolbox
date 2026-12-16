#if VAULT_CHECK
    import Foundation

    enum CampusIssue: Error { case keychain }

    @main
    struct Check {
        static func main() async {
            let vault = CampusVault()
            guard CommandLine.arguments.count == 2 else { exit(2) }
            let step = CommandLine.arguments[1]
            #if NEXT_BUILD
                let edition = "B"
            #else
                let edition = "A"
            #endif
            do {
                switch step {
                case "create":
                    guard edition == "A" else { throw CampusIssue.keychain }
                    try await vault.save(CampusAccount(name: "synthetic", password: "fixture-A")!)
                case "update":
                    guard edition == "B", try await vault.load().password == "fixture-A" else {
                        throw CampusIssue.keychain
                    }
                    try await vault.save(CampusAccount(name: "synthetic", password: "fixture-B")!)
                case "verify":
                    guard try await vault.load().password == "fixture-B" else { throw CampusIssue.keychain }
                case "deny":
                    do { _ = try await vault.load() } catch {
                        print("✓ unrelated caller denied")
                        return
                    }
                    throw CampusIssue.keychain
                case "remove": try await vault.remove()
                default: throw CampusIssue.keychain
                }
                print("✓", edition, step)
            } catch {
                print("✗", edition, step)
                exit(1)
            }
        }
    }
#endif
