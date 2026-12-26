import Foundation
import Testing

@testable import CatToolbox

@Test func networkServiceValidatesPhysicalSlotsAndFreshness() throws {
    let fixture = LinesFixture()
    let lines = try fixture.read()
    for id in ["wifi", "phone", "spare"] {
        let order = try lines.preferring(id)
        let cmd = LineCommand(before: lines, proposal: order, preferred: id, now: 24)
        let data = try cmd.encoded()
        let text = String(decoding: data, as: UTF8.self)
        #expect(!text.contains("校园") && !text.contains("任意名称") && !text.contains("LAN"))
        let decoded = try LineCommand.decode(data)
        #expect(try decoded.validate(lines, now: 25) == order)
        #expect(throws: LineIssue.changed) { try decoded.validate(lines, now: 31) }
        #expect(throws: LineIssue.changed) { try decoded.validate(lines, now: 23) }
        #expect(throws: LineIssue.changed) { try decoded.validate(fixture.read(location: "other"), now: 25) }
        #expect(throws: LineIssue.changed) { try decoded.validate(fixture.read(order), now: 25) }
        let changed = try fixture.read(order)
        let restore = LineCommand(before: changed, proposal: lines.order, preferred: nil)
        #expect(try restore.validate(changed) == fixture.order)
    }
}

@Test func networkServiceRejectsDisabledForeignOrUnexpectedMoves() throws {
    let fixture = LinesFixture()
    let lines = try fixture.read()
    for position in [1, 4, 5] {
        var order = lines.order
        order.swapAt(0, position)
        let cmd = LineCommand(before: lines, proposal: order, preferred: nil)
        #expect(throws: LineIssue.changed) { try cmd.validate(lines) }
    }
    let wrong = try LineCommand(before: lines, proposal: lines.preferring("phone"), preferred: "wifi")
    #expect(throws: LineIssue.changed) { try wrong.validate(lines) }
    let duplicate = LineCommand(
        before: lines, proposal: Array(repeating: "wifi", count: lines.order.count), preferred: nil)
    #expect(throws: LineIssue.changed) { try duplicate.validate(lines) }
    var services = fixture.services
    services[0] = NetworkLine(
        id: "wired", kind: .ethernet, device: "bridge8", name: "LAN", enabled: true, connected: true)
    let virtual = try NetworkLines(location: lines.location, order: lines.order, services: services)
    let unsafe = try LineCommand(before: virtual, proposal: virtual.preferring("wifi"), preferred: "wifi")
    #expect(throws: LineIssue.unsupported) { try unsafe.validate(virtual) }
    #expect(throws: LineIssue.unsupported) { try LineCommand.decode(Data("{}".utf8)) }
    #expect(throws: LineIssue.unsupported) { try LineCommand.decode(Data(count: 65537)) }
}

@Test func networkServiceAcceptsOnlyActiveOwner() {
    #expect(LineServiceIdentity.accepts(user: 501, owner: 501, console: 501))
    #expect(!LineServiceIdentity.accepts(user: 502, owner: 501, console: 502))
    #expect(!LineServiceIdentity.accepts(user: 501, owner: 501, console: 502))
    #expect(!LineServiceIdentity.accepts(user: 0, owner: 0, console: 0))
    #expect(!LineServiceIdentity.accepts(user: .max, owner: .max, console: .max))
}

@Test func networkServiceKeepsRecoveryAcrossMissingReply() async throws {
    let directory = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = LineOrderStore(directory: directory)
    let initial = try LinesFixture().read()
    let request = LineRequest(before: store.status(initial), goal: .prefer("wifi"))
    let edited = try LinesFixture().read(initial.preferring("wifi"))
    do {
        try await store.transfer(request, current: initial) { command in
            let proposal = try command.validate(initial)
            #expect(proposal == edited.order)
            #expect(store.status(edited).recovery?.original == initial.order)
            throw LineIssue.service
        }
        Issue.record("Lost reply reported success")
    } catch { #expect(error as? LineIssue == .service) }
    let reopened = LineOrderStore(directory: directory)
    let restore = LineRequest(before: reopened.status(edited), goal: .restore)
    #expect(try restore.proposal(for: reopened.status(edited)) == initial.order)
    try await reopened.transfer(restore, current: edited) { command in
        let proposal = try command.validate(edited)
        #expect(proposal == initial.order)
    }
    #expect(reopened.status(initial).recovery == nil)
    #expect(reopened.status(edited).recovery == nil)
    do {
        try await reopened.transfer(request, current: initial) { _ in throw LineIssue.authorization }
        Issue.record("Denied request reported success")
    } catch { #expect(error as? LineIssue == .authorization) }
    #expect(reopened.status(edited).recovery == nil)
    let noop = LineRequest(before: reopened.status(initial), goal: .prefer("wired"))
    try await reopened.transfer(noop, current: initial) { _ in Issue.record("Unexpected service invocation") }
}

private final class OrderPeer: NSObject, NSXPCListenerDelegate, LineServiceWire, Sendable {
    let sample: NetworkLines
    init(sample: NetworkLines) { self.sample = sample }
    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        connection.exportedInterface = NSXPCInterface(with: LineServiceWire.self)
        connection.exportedObject = self
        connection.resume()
        return true
    }
    func changeOrder(_ command: Data, reply: @escaping @Sendable (String) -> Void) {
        do {
            _ = try LineCommand.decode(command).validate(sample)
            reply(LineServiceIdentity.success)
        } catch {
            reply(((error as? LineIssue) ?? .service).rawValue)
        }
    }
}

@Test func networkServiceXPCWithIsolatedListener() async throws {
    let lines = try LinesFixture().read()
    let peer = OrderPeer(sample: lines)
    let listener = NSXPCListener.anonymous()
    listener.delegate = peer
    listener.resume()
    defer {
        listener.invalidate()
        withExtendedLifetime(peer) {}
    }
    let order = try lines.preferring("phone")
    let command = LineCommand(before: lines, proposal: order, preferred: "phone")
    try await LineServiceClient.exchange(command, using: NSXPCConnection(listenerEndpoint: listener.endpoint))
    do {
        let wrong = LineCommand(before: lines, proposal: order, preferred: "wifi")
        try await LineServiceClient.exchange(wrong, using: NSXPCConnection(listenerEndpoint: listener.endpoint))
        Issue.record("Wrong service goal accepted")
    } catch { #expect(error as? LineIssue == .changed) }
}

@MainActor private final class ApprovalState {
    var current: LineServiceState = .off
    var operations: [Bool] = []
    var settings = 0
    var denied = false

    var driver: LineServiceControl.Driver {
        LineServiceControl.Driver(
            read: { self.current },
            configure: { enabled in
                self.operations.append(enabled)
                if self.denied { throw LineIssue.authorization }
                self.current = enabled ? .approval : .off
            }, settings: { self.settings += 1 })
    }
}

@Test @MainActor func networkServiceRegistrationIsExplicitAndRevocable() async throws {
    let initial = try LineStatus(LinesFixture().read())
    let lines = LineSelection(
        operations: LineOperations(
            load: { initial },
            change: { _ in
                Issue.record("Registration must never commit network changes")
                return initial
            }))
    let sample = ApprovalState()
    let control = LineServiceControl(driver: sample.driver)
    control.refresh()
    control.settings()
    #expect(sample.operations.isEmpty && sample.settings == 0 && control.state == .off)
    await control.configure(true, lines: lines)
    #expect(control.state == .approval && sample.settings == 1)
    await control.configure(true, lines: lines)
    #expect(sample.operations == [true] && sample.settings == 1)
    sample.current = .enabled
    control.refresh()
    #expect(control.state == .enabled)
    await control.configure(false, lines: lines)
    #expect(sample.operations == [true, false] && control.state == .off)
    sample.denied = true
    await control.configure(true, lines: lines)
    #expect(control.error != nil && control.state == .off && !control.busy && sample.settings == 1)
    sample.current = .unavailable
    control.refresh()
    await control.configure(true, lines: lines)
    #expect(control.error == nil && sample.operations == [true, false, true])
}
