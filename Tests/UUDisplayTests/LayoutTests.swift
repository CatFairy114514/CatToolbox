import ClipboardCore
import Testing

@testable import UUDisplay

private let target = DisplayMode(width: 1920, height: 1080, pixelsWide: 3840, pixelsHigh: 2160, hz: 60)
private let low = DisplayMode(width: 1920, height: 1080, pixelsWide: 1920, pixelsHigh: 1080, hz: 60)
private let uu = Display(id: 19, role: .uu, main: true, mode: target)
private let panel = Display(id: 1, role: .builtIn, mirrors: uu.id, inSet: true)

private func active(_ displays: Display...) -> DisplayDecision {
    .evaluate(.active) { displays }
}

struct LayoutTests {
    @Test func onlyPositiveInboundCanEvenInspectDisplays() {
        for inbound in [Connection.idle, .unknown] {
            let remote = RemoteState(outbound: .active, inbound: inbound)
            let result = DisplayDecision.evaluate(remote.inbound) {
                Issue.record("Outbound session reached display enumeration")
                return []
            }
            #expect(result == .report(inbound == .idle ? .idle : .unknown))
        }
        #expect(DisplayDecision.evaluate(.active) { nil } == .report(.suspended))
        #expect(active() == .report(.suspended))
    }

    @Test func identifyOnlyUUAndHandleHiddenFollower() {
        func role(_ name: String?, _ vendor: UInt32 = 0x5544, _ model: UInt32 = 0x5201) -> Display.Role {
            Display.role(builtIn: false, vendor: vendor, model: model, name: name)
        }
        #expect(role("UU远程 1") == .uu)
        #expect(role("UU 远程 2") == .uu)
        #expect(role("UU Remote 1") == .uu)
        #expect(role(nil) == .uu)
        #expect(role("UU远程 1", 123) == .other)
        #expect(role(nil, 0x5544, 12) == .other)
        #expect(role("UU远程转接器") == .other)
        #expect(role("Virtual Display") == .other)
        #expect(Display.role(builtIn: true, vendor: 0x5544, model: 0x5201, name: "UU远程 1") == .builtIn)
    }

    @Test func exactHiDPIAndRefreshRate() {
        #expect(target.matches)
        #expect(!low.matches)
        #expect(!DisplayMode(width: 3840, height: 2160, pixelsWide: 3840, pixelsHigh: 2160, hz: 60).matches)
        for hz in [0.0, 30, 50, 75, 120] {
            #expect(!DisplayMode(width: 1920, height: 1080, pixelsWide: 3840, pixelsHigh: 2160, hz: hz).matches)
        }
        #expect(DisplayMode(width: 1920, height: 1080, pixelsWide: 3840, pixelsHigh: 2160, hz: 59.94).matches)
    }

    @Test func alreadyCorrectOrLidClosedDoesNotWrite() {
        #expect(active(uu) == .report(.primary))
        #expect(active(uu, panel) == .report(.mirrored))
        #expect(active(panel, uu, Display(id: 23, role: .other)) == .report(.mirrored))
        var wrong = uu
        wrong.mode = low
        #expect(
            active(wrong)
                == .configure(
                    DisplayPlan(
                        uu: uu.id, panel: nil, detachUU: false, promote: false, mirrorPanel: false,
                        changeMode: true)))
        wrong.sleeping = true
        #expect(active(wrong) == .report(.suspended))
        var asleep = panel
        asleep.sleeping = true
        #expect(active(uu, asleep) == .report(.suspended))
    }

    @Test func waitForUUAndProtectOtherDisplays() {
        let external = Display(id: 33, role: .other, main: true)
        #expect(active(external) == .report(.waiting))
        #expect(active(uu, Display(id: 45, role: .uu)) == .report(.conflict))
        #expect(active(uu, panel, Display(id: 42, role: .builtIn)) == .report(.conflict))
        #expect(active(uu, Display(id: 45, role: .other, mirrors: uu.id)) == .report(.conflict))
        #expect(active(uu, Display(id: 1, role: .builtIn, mirrors: 33)) == .report(.conflict))
        #expect(active(external, Display(id: 42, role: .uu, mirrors: 33)) == .report(.conflict))
        #expect(active(uu, Display(id: 1, role: .builtIn, inSet: true)) == .report(.conflict))
    }

    @Test func selectOnlyNecessaryOperations() {
        let internalMain = Display(id: 1, role: .builtIn, main: true)
        let second = Display(id: 201, role: .uu, mode: target)
        #expect(
            active(internalMain, second)
                == .configure(
                    DisplayPlan(
                        uu: 201, panel: 1, detachUU: false, promote: true, mirrorPanel: true, changeMode: false)))
        #expect(
            active(uu, Display(id: 1, role: .builtIn))
                == .configure(
                    DisplayPlan(
                        uu: uu.id, panel: 1, detachUU: false, promote: false, mirrorPanel: true, changeMode: false
                    )))
        var wrong = uu
        wrong.mode = low
        #expect(
            active(wrong, panel)
                == .configure(
                    DisplayPlan(
                        uu: uu.id, panel: panel.id, detachUU: false, promote: false, mirrorPanel: false,
                        changeMode: true)))
    }

    @Test func reverseMirrorIsFixedInOneTransaction() {
        let master = Display(id: 1, role: .builtIn, main: true, inSet: true)
        let follower = Display(id: 220, role: .uu, mirrors: 1, inSet: true, mode: low)
        guard case .configure(let plan) = active(master, follower) else {
            Issue.record("Reverse mirror not detected")
            return
        }
        for modeAvailable in [true, false] {
            var steps = [DisplayPlan.Step]()
            var committed = 0
            let result = plan.submit(
                modeAvailable: modeAvailable,
                stage: {
                    steps.append($0)
                    return true
                },
                valid: { true }, cancel: { Issue.record("unexpected cancellation") },
                commit: {
                    committed += 1
                    return true
                })
            var expected: [DisplayPlan.Step] = [.detach(220), .primary(220), .mirror(1, 220)]
            if modeAvailable { expected.append(.profile(220)) }
            #expect(steps == expected)
            #expect(result == .submitted && committed == 1)
        }
    }

    @Test func failuresOrDisconnectionNeverCommitHalfATransaction() {
        let plan = DisplayPlan(
            uu: 220, panel: 1, detachUU: true, promote: true, mirrorPanel: true, changeMode: true)
        for failure in 1...6 {
            var stages = 0
            var cancelled = 0
            var committed = 0
            let result = plan.submit(
                modeAvailable: true,
                stage: { _ in
                    stages += 1
                    return stages != failure
                },
                valid: { failure != 5 }, cancel: { cancelled += 1 },
                commit: {
                    committed += 1
                    return false
                })
            #expect(stages == min(4, failure))
            #expect(result == (failure == 5 ? .stale : .failed))
            #expect(committed == (failure == 6 ? 1 : 0))
            #expect(committed + cancelled == 1)
        }
    }
}
