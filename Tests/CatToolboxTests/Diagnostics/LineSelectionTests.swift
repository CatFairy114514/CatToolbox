import Foundation
import Testing

@testable import CatToolbox

private actor LineSandbox {
    private(set) var writes = 0
    var value: LineStatus
    var failure: LineIssue?
    init(_ initial: LineStatus) { value = initial }
    func current() -> LineStatus { value }
    func replace(_ replacement: LineStatus) { value = replacement }
    func reject(_ reason: LineIssue?) { failure = reason }
    func edit(_ request: LineRequest) async throws -> LineStatus {
        writes += 1
        try await Task.sleep(for: .milliseconds(30))
        if let failure { throw failure }
        let order = try request.proposal(for: value)
        let lines = try LinesFixture().read(order)
        value = LineStatus(
            lines,
            receipt: LineRecovery(
                original: value.recovery?.original ?? value.lines.order,
                applied: order))
        return value
    }
    nonisolated var operations: LineOperations {
        LineOperations(load: { await self.current() }, change: { try await self.edit($0) })
    }
}

@MainActor private func settled(_ view: LineSelection) async throws {
    let deadline = ContinuousClock.now.advanced(by: .seconds(2))
    while (view.applying || view.reading) && ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(10))
    }
    try #require(!view.applying && !view.reading)
}

@Test @MainActor func lineSelectionRequiresExplicitApplyAndSerializesChanges() async throws {
    let initial = try LineStatus(LinesFixture().read())
    let fake = LineSandbox(initial)
    let view = LineSelection(operations: fake.operations)
    var confirmations = 0
    view.didChange = { _, ok in if ok { confirmations += 1 } }
    view.refresh()
    view.select("phone")
    view.apply(restoring: false)
    #expect(!view.reading && view.status == nil)
    view.setVisible(true)
    try await settled(view)
    view.select("disabled")
    #expect(!view.canApply)
    view.select("phone")
    #expect(view.canApply && view.status == initial)
    view.refresh()
    try await settled(view)
    #expect(await fake.writes == 0)
    view.apply(restoring: false)
    view.apply(restoring: false)
    view.select("wifi")
    try await settled(view)
    #expect(view.selected?.kind == .iphone && view.canRestore && confirmations == 1)
    #expect(await fake.writes == 1)
    view.apply(restoring: true)
    try await settled(view)
    #expect(view.status == initial && !view.canRestore && confirmations == 2)
    #expect(await fake.writes == 2)
    await view.stop()
}

@Test @MainActor func lineSelectionSurvivesDeniedAccessAndDiscardsExternalChanges() async throws {
    let fixture = LinesFixture()
    let initial = try LineStatus(fixture.read())
    let fake = LineSandbox(initial)
    let view = LineSelection(operations: fake.operations)
    view.setVisible(true)
    try await settled(view)
    await fake.reject(.authorization)
    view.select("wifi")
    view.apply(restoring: false)
    try await settled(view)
    #expect(view.status == initial && view.issue == .authorization && !view.canRestore)
    await fake.reject(nil)
    let external = try LineStatus(fixture.read(initial.lines.preferring("phone")))
    await fake.replace(external)
    view.refresh()
    try await settled(view)
    #expect(view.pending == nil && view.issue == .changed && view.status == external)
    view.select("wifi")
    view.setVisible(false)
    view.apply(restoring: false)
    #expect(await fake.writes == 1)
    await view.stop()
}

@Test @MainActor func quickLineClickUsesItsOwnTargetWhileDetailIsOpen() async throws {
    let initial = try LineStatus(LinesFixture().read())
    let fake = LineSandbox(initial)
    let view = LineSelection(operations: fake.operations)
    let first = UUID()
    let second = UUID()
    view.setVisible(true)
    try await settled(view)
    view.select("phone")
    view.setVisible(true, for: .quick(first))
    view.setVisible(true, for: .quick(second))
    view.setVisible(false, for: .quick(first))
    try await settled(view)
    view.applyQuick(.prefer("wifi"), before: initial, from: first)
    #expect(view.pending == "phone" && view.canApply)
    #expect(await fake.writes == 0)
    view.applyQuick(.prefer("wifi"), before: initial, from: second)
    view.applyQuick(.prefer("phone"), before: initial, from: second)
    view.apply(restoring: false)
    view.setVisible(false, for: .quick(second))
    try await settled(view)
    #expect(await fake.writes == 1)
    #expect(view.pending == nil && view.selected?.id == "wifi" && view.canRestore)
    view.select("phone")
    view.setVisible(true, for: .quick(first))
    view.setVisible(false, for: .quick(first))
    try await settled(view)
    #expect(view.pending == "phone" && view.canApply)
    await view.stop()
}

@Test @MainActor func quickLineSurvivesTransientDismissalAndRestoresOnce() async throws {
    let initial = try LineStatus(LinesFixture().read())
    let fake = LineSandbox(initial)
    let view = LineSelection(operations: fake.operations)
    let id = UUID()
    view.setVisible(true, for: .quick(id))
    try await settled(view)
    view.select("wifi")
    #expect(view.pending == nil)
    view.applyQuick(.prefer("phone"), before: initial, from: id)
    #expect(view.applying && view.pending == nil)
    view.setVisible(false, for: .quick(id))
    try await settled(view)
    let updated = try #require(view.status)
    #expect(updated.lines.preferred?.id == "phone" && view.canRestore)
    #expect(await fake.writes == 1)
    view.applyQuick(.restore, before: updated, from: id)
    #expect(!view.applying)
    view.setVisible(true, for: .quick(id))
    try await settled(view)
    view.applyQuick(.restore, before: updated, from: id)
    view.applyQuick(.restore, before: updated, from: id)
    try await settled(view)
    #expect(view.status == initial && !view.canRestore)
    #expect(await fake.writes == 2)
    await view.stop()
}

@Test @MainActor func quickLineRejectsNoOpsStaleOrDisabledAndSurfacesDenial() async throws {
    let fixture = LinesFixture()
    let initial = try LineStatus(fixture.read())
    let fake = LineSandbox(initial)
    let view = LineSelection(operations: fake.operations)
    let id = UUID()
    view.setVisible(true, for: .quick(id))
    try await settled(view)
    for target in ["wired", "disabled", "vpn", "unknown"] {
        view.applyQuick(.prefer(target), before: initial, from: id)
        #expect(!view.applying)
    }
    view.applyQuick(.restore, before: initial, from: id)
    #expect(await fake.writes == 0)
    await fake.reject(.authorization)
    view.applyQuick(.prefer("wifi"), before: initial, from: id)
    view.setVisible(false, for: .quick(id))
    try await settled(view)
    view.setVisible(true, for: .quick(id))
    try await settled(view)
    #expect(view.issue == .authorization && view.pending == nil && view.status == initial)
    await fake.reject(nil)
    let other = try LineStatus(fixture.read(location: "other"))
    await fake.replace(other)
    view.refresh()
    try await settled(view)
    view.applyQuick(.prefer("wifi"), before: initial, from: id)
    #expect(view.issue == .changed && view.status == other && !view.applying)
    #expect(await fake.writes == 1)
    await view.stop()
    view.refresh()
    #expect(!view.reading)
}

@Test func outletDescriptionDistinguishesPrimaryPreferenceAndIPFamilies() throws {
    let lines = try LinesFixture().read()
    let current = NetworkRoute(ipv4: "en0", ipv6: nil, kind: .wifi, proxies: nil)
    #expect(lines.preferred?.kind == .ethernet)
    #expect(current.outletDescription(in: lines) == "当前出口 · Wi-Fi en0")
    let split = NetworkRoute(ipv4: "en7", ipv6: "en4", kind: .ethernet, proxies: nil)
    #expect(split.outletDescription(in: lines) == "IPv4 · 网口 en7    IPv6 · iPhone USB")
    let vpn = NetworkRoute(ipv4: "utun3", ipv6: "en0", kind: .tunnel, proxies: [])
    #expect(vpn.outletDescription(in: lines) == "IPv4 · 虚拟接口    IPv6 · Wi-Fi en0")
    let v6 = NetworkRoute(ipv4: nil, ipv6: "en4", kind: .iphone, proxies: nil)
    #expect(v6.outletDescription(in: lines) == "当前出口 · iPhone USB")
}
