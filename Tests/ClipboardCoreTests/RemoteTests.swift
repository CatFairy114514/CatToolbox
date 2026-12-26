import Foundation
import Testing

@testable import ClipboardCore

@Test func installerWaitsForBothDirectionsAndPauseFiles() throws {
    let support = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: support) }
    let idle = RemoteState()
    #expect(idle.allowsUpdate(support: support))
    for state in [Connection.active, .unknown] {
        #expect(!RemoteState(inbound: state).allowsUpdate(support: support))
        #expect(!RemoteState(outbound: state).allowsUpdate(support: support))
    }
    #expect(!FileManager.default.fileExists(atPath: support.path))
    for name in ["UU-Unic/paused-revision", "CatToolbox/Tools/clipboard/manual-pause.json"] {
        let url = support.appendingPathComponent(name)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: url)
        #expect(!idle.allowsUpdate(support: support))
        #expect(FileManager.default.fileExists(atPath: url.path))
        try FileManager.default.removeItem(at: url)
        #expect(idle.allowsUpdate(support: support))
    }
}

@Test func displaySleepRequiresBothDirectionsToStayIdle() {
    #expect(RemoteState().allowsDisplaySleep(latestHost: .idle))
    for state in [Connection.active, .unknown] {
        #expect(!RemoteState(outbound: state).allowsDisplaySleep(latestHost: .idle))
        #expect(!RemoteState(inbound: state).allowsDisplaySleep(latestHost: .idle))
        #expect(!RemoteState().allowsDisplaySleep(latestHost: state))
    }
}

@Test func uiProcessIsNotARemoteSession() {
    #expect(
        !RemoteProbe.isUUAssertion(
            process: "CatToolbox", kind: "PreventUserIdleDisplaySleep", level: 255,
            label: "CatToolbox.DisplayAwake"))
    #expect(
        !RemoteProbe.isUUAssertion(
            process: "runningboardd", kind: "PreventUserIdleDisplaySleep", level: 1, label: "UURemote"))
    #expect(
        !RemoteProbe.isUUAssertion(
            process: "UURemoteServer", kind: "UserIsActive", level: 1, label: "Wake Up Display"))
    #expect(
        !RemoteProbe.isUUAssertion(
            process: "UURemoteServer", kind: "PreventUserIdleDisplaySleep", level: 0,
            label: "UURemote Disable Display Sleep"))
    #expect(
        RemoteProbe.isUUAssertion(
            process: "UURemoteServer", kind: "PreventUserIdleDisplaySleep", level: 255,
            label: "UURemote Disable Display Sleep"))
}
@Test func remoteCommandDecoding() throws {
    func read(_ text: String) throws -> RemoteProbe.Response {
        try JSONDecoder().decode(RemoteProbe.Response.self, from: Data(text.utf8))
    }
    #expect(try read(#"{"success":true,"data":{"hasActiveConnections":true}}"#).devices == .active)
    #expect(try read(#"{"success":true,"data":{"hasActiveConnections":false}}"#).devices == .idle)
    #expect(try read(#"{"success":false}"#).devices == .unknown)
    #expect(try read(#"{"success":true,"data":{"items":[]}}"#).assistance == .idle)
    #expect(try read(#"{"success":true,"data":{"items":[{"state":"connected"}]}}"#).assistance == .active)
    #expect(try read(#"{"success":true,"data":{"items":[{"state":"disconnected"}]}}"#).assistance == .idle)
}
@Test func noAccidentalDeviceSynchronization() throws {
    let text =
        #"{"peers":[{"device_info":{"os":"windows"},"name":"Office","bindings":[{"state":"authorized","id":"A","revision":3,"sync_enabled":true}]},{"device_info":{"os":"macos"},"bindings":[{"state":"authorized","id":"B","revision":1,"sync_enabled":true}]},{"device_info":{"os":"windows"},"bindings":[{"state":"pending","id":"C","revision":1,"sync_enabled":true}]}]}"#
    let response = try JSONDecoder().decode(UnicClient.Devices.self, from: Data(text.utf8))
    #expect(response.choices.map(\.id) == ["A"])
}
@Test func timeoutsDoNotBlockTheWorker() throws {
    let command = Command("/bin/sleep", timeout: 0.1)
    let started = Date()
    #expect(throws: BridgeIssue.timedOut) { try command.call(["5"]) }
    #expect(Date().timeIntervalSince(started) < 3)
}
