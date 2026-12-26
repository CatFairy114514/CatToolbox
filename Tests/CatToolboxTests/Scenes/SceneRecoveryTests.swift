import Foundation
import Testing
import ToolboxKit

@testable import CatToolbox

@MainActor struct SceneRecoveryTests {
    @Test func separatePowerSourcesAndDoNotInventValues() {
        let result = SceneSettings.parse(
            """
            Battery Power:
              Sleep On Power Button 1
              lowpowermode 1
              displaysleep 10
              sleep 1
            UPS Power:
              sleep 19
            AC Power:
              disksleep 77
              sleep 0
              displaysleep 0
              lowpowermode 0
            """)
        #expect(result.battery == .init(sleep: 1, display: 10, lowPower: true))
        #expect(result.ac == .init(sleep: 0, display: 0, lowPower: false))
        #expect(result.globalSleepDisabled == nil)
        #expect(SceneSettings.parse("AC Power:\n sleep -1\nlowpowermode 2\ndisplaysleep NaN").ac == .init())
        #expect(SceneSettings.parse("sleep 1\nBattery Power:\nnotakey 10\n").battery == .init())
    }

    @Test func fixedAuthorizationScriptsCompileWithoutRunningAndAffectACOnly() throws {
        for restoring in [true, false] {
            let script = SceneSettingsIO.script(restoring: restoring)
            #expect(script.contains("/usr/bin/pmset -c lowpowermode \(restoring ? 1 : 0)"))
            #expect(script.contains("/usr/bin/pmset -g custom"))
            for term in ["-b ", "-a ", "SleepDisabled", "disablesleep", "sudo", "displaysleep", "password"] {
                #expect(!script.contains(term))
            }
            let target = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".scpt")
            defer { try? FileManager.default.removeItem(at: target) }
            let compiler = Process()
            compiler.executableURL = URL(fileURLWithPath: "/usr/bin/osacompile")
            compiler.arguments = ["-o", target.path, "-e", script]
            try compiler.run()
            compiler.waitUntilExit()
            #expect(compiler.terminationStatus == 0)
        }
    }

    @Test func dynamicBackupRequiredBeforeAnyOperation() async throws {
        let f = SceneHarness()
        defer { f.cleanup() }
        let tool = f.make()
        tool.start()
        f.readable = false
        tool.setEnabled(true)
        try await f.wait { tool.phase == .idle }
        #expect(!tool.isEnabled && tool.recovery.problem != nil && !f.active)
        f.readable = true
        try Data().write(to: f.context.directory.deletingLastPathComponent(), options: .atomic)
        tool.setEnabled(true)
        try await f.wait { tool.phase == .idle }
        #expect(!tool.isEnabled && f.asks == 0 && f.changes.isEmpty && !f.active)
        await tool.stop()
    }

    @Test func lowPowerChangeIsVerifiedAndRestoredOnModuleStop() async throws {
        let f = SceneHarness()
        defer { f.cleanup() }
        f.policy.ac.lowPower = true
        f.source.lowPower = true
        let original = f.policy
        let tool = try await f.launch()
        try await f.wait { tool.recovery.receipt?.acLowPower == .changed }
        #expect(f.changes == [false] && !tool.recovery.writing && f.policy.ac.lowPower == false)
        #expect(f.receipt.read(SceneReceipt.self)?.baseline == original)
        f.unplug()
        f.plug()
        #expect(f.changes == [false] && f.policy.battery == original.battery)
        await tool.stop()
        #expect(f.changes == [false, true] && f.policy == original && !tool.recovery.pending)
    }

    @Test func promptDeniedOrWriteNotAppliedDoesNotClaimOwnership() async throws {
        for result in [SceneWrite.denied, .unchanged, .applied] {
            let f = SceneHarness()
            defer { f.cleanup() }
            f.policy.ac.lowPower = true
            f.source.lowPower = true
            f.result = result
            f.pretendWrite = true
            let tool = try await f.launch()
            try await f.wait { tool.recovery.receipt?.acLowPower == .relinquished }
            #expect(tool.summary.health == .needsAttention && f.active && tool.recovery.problem != nil)
            f.unplug()
            f.plug()
            tool.setEnabled(false)
            try await f.wait { tool.phase == .idle }
            #expect(f.changes == [false] && !tool.recovery.pending)
            await tool.stop()
        }
    }

    @Test func preserveExternalChangesIncludingObservedRoundTrip() async throws {
        let f = SceneHarness()
        defer { f.cleanup() }
        f.policy.ac.lowPower = true
        f.source.lowPower = true
        let tool = try await f.launch()
        try await f.wait { tool.recovery.receipt?.acLowPower == .changed }
        f.policy.ac.lowPower = true
        f.source.lowPower = true
        f.callback?(.power)
        try await f.wait { tool.recovery.receipt?.acLowPower == .relinquished }
        f.policy.ac.lowPower = false
        f.source.lowPower = false
        f.policy.battery.display = 20
        f.policy.ac.sleep = 42
        f.callback?(.power)
        await tool.stop()
        #expect(f.policy.ac.lowPower == false && f.policy.battery.display == 20 && f.policy.ac.sleep == 42)
        #expect(f.changes == [false])
    }

    @Test func failureToRestoreSurvivesRelaunchAndDoesNotPromptInBackground() async throws {
        let f = SceneHarness()
        defer { f.cleanup() }
        f.policy.ac.lowPower = true
        f.source.lowPower = true
        let first = try await f.launch()
        try await f.wait { first.recovery.receipt?.acLowPower == .changed }
        f.result = .denied
        first.setEnabled(false)
        try await f.wait { first.phase == .idle }
        #expect(first.needsRecovery && !first.canSwitch && !f.active)
        await first.stop()
        let next = f.make()
        next.start()
        try await f.wait { next.phase == .idle }
        next.setEnabled(true)
        #expect(!next.isEnabled && next.needsRecovery && f.changes == [false, true])
        #expect(next.quickAlert() != nil && next.summary.health == .needsAttention)
        f.result = .applied
        next.restore()
        try await f.wait { next.phase == .idle }
        #expect(f.changes == [false, true, true] && f.policy.ac.lowPower == true)
        #expect(!next.needsRecovery && next.canSwitch)
        await next.stop()
    }

    @Test func quitDuringAuthorizationSerializesCleanupAfterACompletedWrite() async throws {
        let f = SceneHarness()
        defer { f.cleanup() }
        f.policy.ac.lowPower = true
        f.source.lowPower = true
        f.waitForWrite = true
        let tool = try await f.launch()
        try await f.wait { f.pending != nil }
        let quit = Task { await tool.stop() }
        try await f.wait { !f.active }
        #expect(f.receipt.read(SceneReceipt.self)?.acLowPower == .preparing)
        f.pending?.resume()
        f.pending = nil
        await quit.value
        #expect(!tool.recovery.pending && f.policy.ac.lowPower == true && f.changes == [false, true])
    }

    @Test func menuQuitReleasesHoldThenAwaitsTheSameRestorationPrompt() async throws {
        let f = SceneHarness()
        defer { f.cleanup() }
        f.policy.ac.lowPower = true
        f.source.lowPower = true
        let tool = try await f.launch()
        try await f.wait { tool.recovery.receipt?.acLowPower == .changed }
        f.waitForWrite = true
        #expect(tool.needsInteractiveQuit)
        let quit = Task { await tool.restoreBeforeUserQuit() }
        try await f.wait { f.pending != nil }
        let second = Task { await tool.restoreBeforeUserQuit() }
        await Task.yield()
        #expect(!f.active && tool.phase == .restoring && !tool.canSwitch)
        #expect(f.changes == [false, true])
        f.pending?.resume()
        f.pending = nil
        await quit.value
        await second.value
        #expect(!tool.needsInteractiveQuit && !tool.recovery.pending && f.policy.ac.lowPower == true)
        await tool.stop()
        #expect(f.changes == [false, true] && f.releases == 1)
    }

    @Test func menuQuitDoesNotRepeatDeclinedRestoreOrTouchUnchangedPower() async throws {
        let f = SceneHarness()
        defer { f.cleanup() }
        let tool = try await f.launch()
        #expect(!tool.needsInteractiveQuit)
        await tool.restoreBeforeUserQuit()
        #expect(f.active && f.changes.isEmpty)
        await tool.stop()
        f.policy.ac.lowPower = true
        f.source.lowPower = true
        let next = try await f.launch()
        try await f.wait { next.recovery.receipt?.acLowPower == .changed }
        f.result = .denied
        await next.restoreBeforeUserQuit()
        #expect(next.needsRecovery && !next.needsInteractiveQuit && !f.active)
        await next.restoreBeforeUserQuit()
        await next.stop()
        #expect(f.changes == [false, true] && next.needsRecovery)
    }

    @Test func interruptedReadOnlySessionClearsWithoutPrivilegedWrite() async throws {
        let f = SceneHarness()
        defer { f.cleanup() }
        try f.receipt.write(SceneReceipt(profileID: "mc", baseline: f.policy, created: .now))
        let next = f.make()
        next.start()
        try await f.wait { next.phase == .idle }
        #expect(!next.isEnabled && !next.needsRecovery && f.changes.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: f.receipt.file.path))
        await next.stop()
    }

    @Test func uncertainOrDamagedReceiptNeverOverwritesASetting() async throws {
        let f = SceneHarness()
        defer { f.cleanup() }
        var baseline = f.policy
        baseline.ac.lowPower = true
        try f.receipt.write(
            SceneReceipt(profileID: "mc", baseline: baseline, created: .now, acLowPower: .preparing))
        for corrupt in [false, true] {
            if corrupt { try f.receipt.write("not a receipt") }
            let next = f.make()
            next.start()
            try await f.wait { next.phase == .idle }
            #expect(next.needsRecovery && !next.canSwitch)
            next.restore()
            try await f.wait { next.phase == .idle }
            #expect(f.changes.isEmpty && next.needsRecovery && next.recovery.problem != nil)
            next.keepCurrentSettings()
            #expect(next.canSwitch && !next.needsRecovery)
            await next.stop()
        }
    }
}
