import Foundation
import Testing

@testable import ClipboardCore

/// Optional, explicit local integration test. No mutating command is reachable here.
@Test(.enabled(if: ProcessInfo.processInfo.environment["CAT_TEST_LOCAL"] == "1"))
func localReadOnlyAdapters() throws {
    let probe = RemoteProbe()
    let signal = probe.current(uu: .running)
    #expect(!signal.uncertain)
    let (paths, flags) = try UnicClient().readState()
    let legacy = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
        "Library/Application Support/UU-Unic/binding")
    let target = try String(contentsOf: legacy, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
    #expect(paths.contains(where: { $0.id == target }))
    print(
        "UU session active =", signal.inSession, "Windows paths =", paths.count, "global sync =", flags.enabled,
        "target enabled =", paths.contains(where: { $0.id == target && $0.enabled }))
}
