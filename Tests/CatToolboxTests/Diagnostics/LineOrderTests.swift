import Foundation
import SystemConfiguration
import Testing

@testable import CatToolbox

private func exerciseOrder(_ body: (LinesFixture, LineOrderStore) throws -> Void) throws {
    let directory = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try body(LinesFixture(), LineOrderStore(directory: directory))
}

@Test func lineOrderNativeStagingAndRestoreAfterRelaunch() throws {
    try exerciseOrder { fixture, store in
        // Only stage an isolated set in memory. Never lock, commit or apply the system preferences.
        let privateFile = store.storage.file.deletingLastPathComponent().appendingPathComponent("fixture.plist")
        let prefs = try #require(
            SCPreferencesCreate(nil, "Cat line fixture" as CFString, privateFile.path as CFString))
        let set = try #require(SCNetworkSetCreate(prefs))
        try LineWriter.stage(fixture.order, in: set)
        var writes = 0
        var applications = 0
        func switchTo(_ goal: LineRequest.Goal) throws -> LineStatus {
            let prior = try #require(SCNetworkSetGetServiceOrder(set) as? [String])
            let lines = try fixture.read(prior)
            let request = LineRequest(before: store.status(lines), goal: goal)
            try store.transact(
                request, current: lines,
                commit: { proposed in
                    #expect(FileManager.default.fileExists(atPath: store.storage.file.path))
                    let staged = try fixture.read(proposed)
                    if proposed != fixture.order {
                        #expect(store.status(staged).recovery?.original == fixture.order)
                    }
                    try LineWriter.stage(proposed, in: set)
                    writes += 1
                },
                apply: {
                    applications += 1
                    return true
                })
            let next = try #require(SCNetworkSetGetServiceOrder(set) as? [String])
            let restarted = LineOrderStore(directory: store.storage.file.deletingLastPathComponent())
            return try restarted.status(fixture.read(next))
        }
        #expect(try switchTo(.prefer("wired")).recovery == nil)
        #expect(writes == 0 && applications == 0)
        for id in ["wifi", "phone", "spare", "wired"] {
            let value = try switchTo(.prefer(id))
            #expect(value.lines.preferred?.id == id)
            #expect(value.recovery?.original == fixture.order)
        }
        let restored = try switchTo(.restore)
        #expect(restored.lines.order == fixture.order && restored.recovery == nil)
        #expect(writes == 5 && applications == 5)
        #expect(!FileManager.default.fileExists(atPath: privateFile.path))
        let persisted = try String(contentsOf: store.storage.file, encoding: .utf8)
        #expect(!persisted.contains("en7") && !persisted.contains("校园"))
    }
}

@Test func lineOrderConflictAuthorizationAndRollback() throws {
    try exerciseOrder { fixture, store in
        let original = try fixture.read()
        let request = LineRequest(before: store.status(original), goal: .prefer("phone"))
        let target = try original.preferring("phone")
        var saved: [[String]] = []
        var applications = 0
        let different = try fixture.read(location: "other")
        #expect(throws: LineIssue.changed) {
            try store.transact(request, current: different, commit: { saved.append($0) }, apply: { true })
        }
        #expect(saved.isEmpty)
        #expect(throws: LineIssue.authorization) {
            try store.transact(
                request, current: original, commit: { _ in throw LineIssue.authorization },
                apply: {
                    applications += 1
                    return true
                })
        }
        #expect(applications == 0 && store.status(original).recovery == nil)
        #expect(throws: LineIssue.reverted) {
            try store.transact(
                request, current: original, commit: { saved.append($0) },
                apply: {
                    applications += 1
                    return applications == 2
                })
        }
        #expect(saved == [target, original.order])
        #expect(applications == 2 && store.status(original).recovery == nil)
        #expect(throws: LineIssue.apply) {
            try store.transact(
                request, current: original,
                commit: { order in if order == original.order { throw LineIssue.save } },
                apply: { false })
        }
        let interrupted = try fixture.read(target)
        #expect(store.status(interrupted).recovery?.original == original.order)
        let external = try fixture.read(original.preferring("spare"))
        #expect(store.status(external).recovery == nil)
        let otherLocation = try fixture.read(target, location: "other")
        #expect(store.status(otherLocation).recovery == nil)
        let restore = LineRequest(before: store.status(interrupted), goal: .restore)
        #expect(throws: LineIssue.changed) { try restore.proposal(for: store.status(external)) }
    }
}

@Test func lineOrderDoesNotReplaceCorruptReceiptOrAcceptUnrelatedChanges() throws {
    try exerciseOrder { fixture, store in
        let lines = try fixture.read()
        var tampered = lines.order
        tampered.swapAt(0, 4)
        let fake = LineRecovery(original: tampered, applied: lines.order)
        #expect(!fake.matches(lines))
        let damaged = Data("not a receipt".utf8)
        try damaged.write(to: store.storage.file)
        var commits = 0
        let request = LineRequest(before: store.status(lines), goal: .prefer("wifi"))
        #expect(throws: LineIssue.backup) {
            try store.transact(
                request, current: lines, commit: { _ in commits += 1 }, apply: { true })
        }
        #expect(commits == 0)
        #expect(try Data(contentsOf: store.storage.file) == damaged)
    }
}
