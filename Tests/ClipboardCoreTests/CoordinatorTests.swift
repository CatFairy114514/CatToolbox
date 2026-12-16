import Foundation
import Testing

@testable import ClipboardCore

private final class Stub: LinkClient {
    var enabled = true
    var revision = 4
    var active = true
    var loseReceipt = false
    var failBeforeCommit = false
    var second = false
    var first = true
    var writes: [Bool] = []
    var links: [Link] {
        var result: [Link] = []
        if first {
            result.append(Link(id: "A", device: "Windows", revision: revision, enabled: enabled, online: true))
        }
        if second {
            result.append(Link(id: "B", device: "Windows 2", revision: 2, enabled: true, online: true))
        }
        return result
    }
    func readState() throws -> ([Link], SyncConfiguration) {
        if !active { throw BridgeIssue.unicNotRunning }
        return (links, SyncConfiguration())
    }
    func setEnabled(_ value: Bool, link: Link) throws -> [Link] {
        #expect(link.id == "A")
        #expect(link.revision == revision)
        #expect(value != enabled)
        if failBeforeCommit {
            failBeforeCommit = false
            throw BridgeIssue.unavailable
        }
        writes.append(value)
        revision += 1
        enabled = value
        if loseReceipt {
            loseReceipt = false
            throw BridgeIssue.timedOut
        }
        return links
    }
}
private final class Fixture {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let client = Stub()
    let base = Date(timeIntervalSince1970: 1_740_000_000)
    var rules = SwitchRules()
    var unit: Coordinator!
    init() { restart() }
    func restart() {
        unit = Coordinator(store: SwitchStore(root: root, preferences: root), client: client)
    }
    deinit { try? FileManager.default.removeItem(at: root) }
    @discardableResult
    func step(_ t: Int, _ remote: RemoteState = RemoteState(), _ action: UserAction = .update, force: Bool = true)
        -> BridgeReport
    {
        unit.update(
            remote: remote, rules: rules, action: action, now: base.addingTimeInterval(TimeInterval(t)),
            force: force)
    }
    let host = RemoteState(inbound: .active)
    let control = RemoteState(outbound: .active)
}

@Test func twoDirectionsDoNotDoublePause() {
    let f = Fixture()
    f.step(0)
    #expect(f.step(1, f.control).owned)
    f.step(2, f.host)
    f.step(3, RemoteState(outbound: .active, inbound: .active))
    f.step(4)
    f.step(6, f.control)
    f.step(9)
    #expect(!f.client.enabled)
    f.step(12)
    #expect(f.client.writes == [false, true])
}
@Test func systemUncertaintyHoldsButDoesNotPause() {
    let f = Fixture()
    f.step(0, .unknown)
    #expect(f.client.enabled)
    f.step(2, f.control)
    f.step(3)
    f.step(4, .unknown)
    f.step(8)
    #expect(!f.client.enabled)
    f.step(11)
    #expect(f.client.enabled)
}
@Test func manualHoldExpiresWhileStillControlling() {
    let f = Fixture()
    let hold = ManualPause.until(f.base.addingTimeInterval(900))
    f.step(0, RemoteState(), .pause(hold))
    f.step(890, f.host)
    let end = f.step(900, f.host)
    #expect(end.decision == .automatic)
    #expect(end.hold == .none)
    #expect(!f.client.enabled)
    f.step(910)
    f.step(914)
    #expect(f.client.writes == [false, true])
}
@Test func automaticCanBeOffDuringManualPause() {
    let f = Fixture()
    f.rules.enabled = false
    f.step(0, f.control)
    #expect(f.client.enabled)
    f.step(1, f.control, .pause(.indefinite))
    f.step(900, f.host)
    #expect(!f.client.enabled)
    f.step(901, f.host, .pause(.none))
    #expect(f.client.enabled)
}
@Test func finiteHoldSurvivesRestartAndWake() {
    let f = Fixture()
    f.step(0, RemoteState(), .pause(.until(f.base.addingTimeInterval(3600))))
    f.restart()
    #expect(f.step(55).owned)
    #expect(f.step(3599).decision == .manual)
    #expect(f.step(3601).events.contains(.resumed))
    #expect(f.client.writes == [false, true])
}
@Test func externalChangeIsRespected() {
    let f = Fixture()
    f.step(0, f.control)
    f.client.revision += 2
    f.step(1, f.control)
    f.step(4)
    f.step(10)
    #expect(f.client.writes == [false])
    #expect(f.client.enabled == false)
}
@Test func userResumesFromUnicDuringSession() {
    let f = Fixture()
    f.step(0, f.control)
    f.client.enabled = true
    f.client.revision += 1
    let reply = f.step(4, f.control)
    #expect(reply.issue == .changedByUser)
    f.step(9, f.control)
    #expect(f.client.writes == [false])
    f.step(14)
    f.step(18)
    f.step(20, f.host)
    #expect(f.client.writes == [false, false])
}
@Test func neverResumePreexistingPause() {
    let f = Fixture()
    f.client.enabled = false
    f.step(0, f.host)
    f.step(3)
    f.step(7)
    #expect(f.step(9, RemoteState(), .pause(.indefinite)).issue == .externalPause)
    _ = f.unit.stop()
    #expect(f.client.writes.isEmpty)
}
@Test func automaticSettingsApplyImmediately() {
    let f = Fixture()
    f.rules.whenControlled = false
    f.step(1, f.host)
    #expect(f.client.writes.isEmpty)
    f.step(2, f.control)
    f.rules.enabled = false
    f.step(3, f.control)
    #expect(f.client.writes == [false, true])
}
@Test func processConflictCannotChangeSettings() {
    let f = Fixture()
    let second = Coordinator(store: SwitchStore(root: f.root, preferences: f.root), client: f.client)
    f.step(0)
    let result = second.update(remote: f.control, rules: f.rules)
    #expect(result.issue == .differentOwner)
    #expect(f.client.writes.isEmpty)
    _ = f.unit.stop()
    #expect(second.update(remote: f.control, rules: f.rules).owned)
    _ = second.stop()
    #expect(f.client.writes == [false, true])
}
@Test func noUnintendedReplacementLink() {
    let f = Fixture()
    f.step(0)
    f.client.first = false
    f.client.second = true
    #expect(f.step(1, f.host).issue == .unknownTarget)
    #expect(f.client.writes.isEmpty)
    #expect(f.step(2, RemoteState(), .select("B")).selectedID == "B")
}
@Test func selectOnlyOneWindows() {
    let f = Fixture()
    f.client.second = true
    #expect(f.step(0).issue == .multipleTargets)
    #expect(f.step(1, RemoteState(), .select("A")).selectedID == "A")
    f.step(2, f.control)
    #expect(f.step(3, f.host, .select("B")).issue == .chooseAfterResume)
    _ = f.unit.stop()
    #expect(f.client.writes == [false, true])
}
@Test func lostReceiptAndRestartAreRecoverable() {
    let f = Fixture()
    f.client.loseReceipt = true
    #expect(f.step(0, f.control).owned)
    f.restart()
    f.client.active = false
    #expect(f.step(1).issue == .unicNotRunning)
    f.client.active = true
    f.step(5)
    f.step(9)
    #expect(f.client.writes == [false, true])
}
@Test func claimIsNotLostOnQuitIfUnicWasClosed() {
    let f = Fixture()
    f.step(0, f.control)
    f.client.active = false
    #expect(f.unit.stop().owned)
    f.restart()
    f.client.active = true
    f.step(2)
    #expect(f.step(6).events.contains(.resumed))
}
@Test func readOnlyPeriodDoesNotWriteAnySettings() {
    let f = Fixture()
    for t in 0..<120 { f.step(t, force: false) }
    #expect(f.client.writes.isEmpty)
    f.step(121, f.control, force: false)
    f.step(122, force: false)
    f.step(126, force: false)
    #expect(f.client.writes == [false, true])
}

@Test func transientFailureRetriesWithoutClaimingExternalChange() {
    let f = Fixture()
    f.client.failBeforeCommit = true
    let failed = f.step(0, f.host)
    #expect(failed.issue == .writeFailed)
    #expect(!failed.owned)
    #expect(f.step(3, f.host).owned)
    f.step(7)
    f.step(11)
    #expect(f.client.writes == [false, true])
}
@Test func cancelDuringServiceOutageIsAppliedAfterReturn() {
    let f = Fixture()
    f.step(0, RemoteState(), .pause(.indefinite))
    f.client.active = false
    let cancelled = f.step(5, RemoteState(), .pause(.none))
    #expect(cancelled.hold == .none && cancelled.owned)
    f.client.active = true
    #expect(!f.step(10).owned)
    #expect(f.client.writes == [false, true])
}
@Test func selectingAReplacementNeverRestoresTheNewPath() {
    let f = Fixture()
    f.step(0, RemoteState(), .pause(.indefinite))
    f.client.first = false
    f.client.second = true
    #expect(f.step(3).issue == .unknownTarget)
    let new = f.step(5, RemoteState(), .select("B"))
    #expect(!new.owned && new.selectedID == "B" && new.hold == .none)
    #expect(f.client.writes == [false])
}
