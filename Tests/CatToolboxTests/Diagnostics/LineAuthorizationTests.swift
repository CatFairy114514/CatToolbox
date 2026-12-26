import Foundation
import Testing

@testable import CatToolbox

/// No Authorization Services call or privileged action is needed in these tests.
@Test func lineAuthorizationSharedAcrossRepeatedEditsUntilCleared() async throws {
    let scope = LineAuthorization { UUID() }
    let first = try await scope.use { $0 }
    let uses = try await withThrowingTaskGroup(of: UUID.self) { group in
        for _ in 0..<12 {
            group.addTask { try await scope.use { $0 } }
        }
        var ids: [UUID] = []
        for try await id in group { ids.append(id) }
        return ids
    }
    #expect(uses.count == 12 && Set(uses) == [first])
    await scope.clear()
    let second = try await scope.use { $0 }
    #expect(first != second)
}

@Test func lineAuthorizationDenialIsNotRetriedAndConflictsKeepTheGrant() async throws {
    let scope = LineAuthorization { UUID() }
    let first = try await scope.use { $0 }
    for issue in [LineIssue.changed, .locked, .backup, .unsupported, .authorization] {
        do {
            try await scope.use { id -> Void in
                #expect(id == first)
                throw issue
            }
            Issue.record("Failed operation reported success")
        } catch { #expect(error as? LineIssue == issue) }
    }
    let next = try await scope.use { $0 }
    #expect(next != first)
}

@Test @MainActor func lineAuthorizationOutlivesViewsAndClearsAtShutdown() async throws {
    let fixture = try LineStatus(LinesFixture().read(LinesFixture().order))
    let scope = LineAuthorization { UUID() }
    let model = LineSelection(
        operations: LineOperations(
            load: { fixture }, change: { _ in fixture },
            clearAuthorization: { await scope.clear() }))
    let first = try await scope.use { $0 }
    let quick = LineSelection.Surface.quick(UUID())
    model.setVisible(true)
    model.setVisible(true, for: quick)
    model.setVisible(false)
    model.setVisible(false, for: quick)
    let inMemory = try await scope.use { $0 }
    #expect(inMemory == first)
    await model.clearAuthorization()
    let fresh = try await scope.use { $0 }
    #expect(fresh != first)
    await model.stop()
    let restarted = try await scope.use { $0 }
    #expect(restarted != fresh)
}
