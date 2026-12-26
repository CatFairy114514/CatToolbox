import Foundation
import IOKit.pwr_mgt
import Testing
import ToolboxKit

@testable import CatToolbox

/// Opt-in exercise of this process's display request. No system preferences are changed.
@MainActor
@Suite(.serialized)
struct DisplayPowerTests {
    private func hasActiveRequest(system: Bool = false) throws -> Bool {
        var raw: Unmanaged<CFDictionary>?
        try #require(IOPMCopyAssertionsByProcess(&raw) == kIOReturnSuccess)
        let items = try #require(raw?.takeRetainedValue() as? [NSNumber: [[String: Any]]])
        let mine = items[NSNumber(value: ProcessInfo.processInfo.processIdentifier)] ?? []
        return mine.contains { item in
            item["AssertName"] as? String == (system ? IdleSleepAssertion.name : DisplayAssertion.name)
                && item["AssertType"] as? String
                    == (system ? "PreventUserIdleSystemSleep" : "PreventUserIdleDisplaySleep")
                && (item["AssertLevel"] as? Int ?? 0) > 0
        }
    }

    private func verifyActive(_ active: Bool, system: Bool = false) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        while try hasActiveRequest(system: system) != active, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }
        let actual = try hasActiveRequest(system: system)
        try #require(actual == active)
    }

    /// Verify the real system-only assertion while entirely replacing the display command.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["CAT_TEST_SCREEN_OFF"] == "1"))
    func systemStaysAwakeWithoutKeepingTheDisplayOn() async throws {
        var requests = 0
        let action = ScreenOff(
            awake: nil,
            send: {
                requests += 1
                return true
            }, feedback: { if let error = $0 { Issue.record("\(error)") } })
        defer { action.stop(quitting: true) }
        try await verifyActive(false, system: true)
        action.request()
        action.displayChanged(asleep: true)
        try await verifyActive(true, system: true)
        try await verifyActive(false)
        // Verify the same visible marker used by the local installer before it
        // replaces an app. Only read the assertion list. Never log its contents.
        let query = Process()
        let output = Pipe()
        query.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        query.arguments = ["-g", "assertions"]
        query.standardOutput = output
        try query.run()
        let facts = output.fileHandleForReading.readDataToEndOfFile()
        query.waitUntilExit()
        let visible = String(decoding: facts, as: UTF8.self).contains(IdleSleepAssertion.name)
        #expect(query.terminationStatus == 0 && visible)
        action.request()
        #expect(requests == 1)
        action.displayChanged(asleep: false)
        try await verifyActive(false, system: true)
        action.request()
        try await verifyActive(true, system: true)
        action.stop(quitting: true)
        try await verifyActive(false, system: true)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["CAT_TEST_DISPLAY"] == "1"))
    func displayRequestHasIndependentTimeout() async throws {
        let request = DisplayAssertion()
        defer { _ = request.release() }
        try #require(!request.acquire(seconds: 0))
        try #require(request.acquire(seconds: 2))
        try #require(!request.acquire(seconds: 15))
        try await verifyActive(true)
        try await Task.sleep(for: .milliseconds(2200))
        try await verifyActive(false)
        #expect(request.release())
        #expect(request.release())
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["CAT_TEST_DISPLAY"] == "1"))
    func displayRequestStopsOnManualEndAndQuit() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let tool = AwakeTool(
            context: ToolContext(
                descriptor: AwakeTool.info, root: root,
                journal: ActivityJournal(directory: root), present: { _ in }))
        defer { tool.finish() }
        tool.start()
        tool.begin(.minutes(2))
        try await verifyActive(true)
        tool.finish()
        try await verifyActive(false)
        tool.begin(.minutes(3))
        try await verifyActive(true)
        await tool.stop()
        try await verifyActive(false)
        #expect(!tool.isEnabled && tool.problem == nil)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["CAT_TEST_DISPLAY_MINUTE"] == "1"))
    func oneRealMinuteExpires() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let tool = AwakeTool(
            context: ToolContext(
                descriptor: AwakeTool.info, root: root,
                journal: ActivityJournal(directory: root), present: { _ in }))
        defer { tool.finish() }
        tool.start()
        tool.begin(.minutes(1))
        try await verifyActive(true)
        try await Task.sleep(for: .seconds(30))
        try await verifyActive(true)
        #expect(tool.isEnabled)
        try await Task.sleep(for: .seconds(31))
        try await verifyActive(false)
        #expect(!tool.isEnabled && tool.problem == nil && tool.notice == "计时已结束")
        await tool.stop()
    }
}
