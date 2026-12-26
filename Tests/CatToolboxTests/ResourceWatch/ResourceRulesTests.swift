import Darwin
import Foundation
import Testing

@testable import CatToolbox

struct ResourceRulesTests {
    typealias F = WatchFixture
    let gb = WatchLimits.gb

    @Test func observedDataVolumeHistoryUsesBinaryUnitsAndNoInventedProcesses() throws {
        // Only the disk observations are replayed. Seconds are relative to 17:04:30 local time.
        func gib(_ value: Double) -> Int64 { Int64((value * 1_073_741_824).rounded()) }
        var rules = ResourceRules()
        var notifications: [WatchLevel] = []
        func check(_ offset: Double, _ bytes: Int64, extra: Bool = false) -> WatchEvaluation {
            let result = rules.evaluate(
                F.sample(disk: bytes, swap: nil, rows: nil),
                at: F.start.addingTimeInterval(offset), tick: offset, extra: extra)
            if result.notify, let level = result.event?.level { notifications.append(level) }
            return result
        }
        for (offset, value) in [(0.0, 25.75), (600, 25.58), (3661, 20.54)] {
            #expect(check(offset, gib(value)).event == nil)
        }
        #expect(check(9284, gib(13.14)).event?.level == .orange)
        #expect(check(11684, gib(14.37)).event?.level == .orange)
        #expect(check(17084, gib(8.94)).event?.level == .orange)
        #expect(check(20084, gib(4.08)).event?.level == .red)
        #expect(check(24355.783, 340_615_168).event?.level == .red)
        _ = check(24634.577, 11_620_000_000, extra: true)
        _ = check(24638.491, 27_740_000_000, extra: true)
        // 23:55:08.704 was an application exit, not a second capacity reading.
        #expect(rules.active?.level == .red)
        #expect(check(24645.226, 29_770_000_000, extra: true).event?.level == .red)
        #expect(check(24705.226, 30 * gb).event?.level == .red)
        let ended = try #require(check(24765.226, 30 * gb).event)
        #expect(!ended.ongoing && ended.minimumDisk == 340_615_168)
        #expect(ended.causes.map(\.key) == [.disk])
        #expect(notifications == [.orange, .red])
    }

    @Test func sevenSyntheticMinutesProduceThreeNotificationsAndOneRecovery() throws {
        // Decimal megabytes. No historical group accounting is attributed to either artificial PID.
        let input: [(Int64, Int64, Int64, Int64)] = [
            (300, 500, 1200, 26000), (300, 1800, 1300, 25000), (300, 2500, 8500, 14000),
            (300, 3500, 9000, 4380), (300, 4000, 9500, 341), (300, 400, 1300, 27740), (300, 400, 1200, 30800),
        ]
        var rules = ResourceRules()
        var events: [WatchIncident] = []
        var sent: [WatchLevel] = []
        let mb: Int64 = 1_000_000
        for (i, x) in input.enumerated() {
            let result = rules.feed(
                i, disk: x.3 * mb, swap: x.2 * mb,
                rows: [F.service(1, x.0 * mb), F.service(2, x.1 * mb)])
            if let event = result.event {
                events.append(event)
                if result.notify { sent.append(event.level) }
            }
        }
        #expect(sent == [.yellow, .orange, .red])
        #expect(events.map(\.level) == [.yellow, .orange, .red, .red, .red, .clear])
        #expect(Set(events.map(\.id)).count == 1)
        let ended = try #require(events.last)
        #expect(ended.causes.map(\.key) == [.disk, .swap, .services])
        #expect(ended.minimumDisk == 341 * mb && ended.maximumSwap == 9500 * mb)
        #expect(ended.causes.last?.worst == 4300 * mb && !ended.ongoing)
        #expect(ended.causes.last?.targetsAtPeak?.map(\.bytes) == [300 * mb, 4000 * mb])
        #expect(ended.causes.last?.worstAt == F.start.addingTimeInterval(240))
        #expect(ended.causes.last?.firstValue == 2100 * mb)
        #expect(rules.active == nil && events.filter { !$0.ongoing }.count == 1)
    }

    @Test func t01RawByteBoundariesAndUniqueInstances() {
        for d: Int64 in [-1, 0, 1] {
            var a = ResourceRules()
            let row = F.service(1, 2 * gb + d)
            let r = a.feed(0, rows: [row, row, F.process(9, 80 * gb, name: "PerfPowerServices")])
            #expect(r.notify == (d > 0) && r.point.focus == 2 * gb + d)
            var c = ResourceRules()
            #expect(c.feed(0, swap: 8 * gb + d).notify == (d > 0))
            var low = ResourceRules()
            #expect(low.feed(0, disk: 15 * gb + d).notify == (d < 0))
            var red = ResourceRules()
            #expect(red.feed(0, disk: 5 * gb + d).event?.level == (d < 0 ? .red : .orange))
        }
        #expect(WatchValue.disk(5 * gb - 1) == "低于 5 GB")
        #expect(WatchValue.disk(340_615_168) == "340.62 MB")
        #expect(WatchValue.reading(8 * gb + 1, for: .swap) == "高于 8 GB")
        #expect(WatchValue.reading(2 * gb + 1, for: .services) == "高于 2 GB")
        var swap = xsw_usage()
        swap.xsu_total = UInt64(12 * gb)
        swap.xsu_used = UInt64(gb)
        var noAllocatedSwapInput = ResourceRules()
        #expect(SystemSpace.usedBytes(swap) == .success(gb))
        #expect(noAllocatedSwapInput.feed(0, swap: try? SystemSpace.usedBytes(swap).get()).event == nil)
        #expect(ResourceReader.targets.last?.utf8.count == 31)
    }

    @Test func t02FullGrowthWindowUsesEveryProcessAndThreeValidRecoveryWindows() throws {
        var rules = ResourceRules()
        let stable = (10...150).map { F.process(Int32($0), 3 * gb) }
        for m in 0...13 {
            let value = gb + Int64(min(m, 10)) * 100_000_000
            let result = rules.feed(m, rows: stable + [F.process(1, value)])
            #expect(result.notify == (m == 10))
            if m < 10 { #expect(result.event == nil) }
            if m == 10 {
                let first = try #require(result.event?.causes.first)
                #expect(first.key == .growth(ProcessID(pid: 1, start: 100)))
                #expect(first.baseline == gb && first.value == 2 * gb && first.trendStart == F.start)
                #expect(result.point.windowCount == 11)
            }
            if m >= 10 { #expect(result.event?.ongoing == (m < 13)) }
        }
        #expect(rules.active == nil)
    }

    @Test func t02RejectSpikeSevenRisesAndSmallNetGain() {
        var rules = ResourceRules()
        for m in 0...10 {
            let values: [Int64] = [
                5 * gb, m == 6 ? 7 * gb : gb, Int64(min(m, 7)) * 300_000_000, Int64(m) * 99_999_999,
            ]
            let result = rules.feed(
                m, rows: values.enumerated().map { F.process(Int32($0.offset + 1), $0.element) })
            #expect(result.event == nil)
        }
    }

    @Test func t02ExactlyEightRisesWithMixedCoverage() throws {
        var rules = ResourceRules()
        for minute in 0...10 {
            let amount = gb + Int64(min(minute, 8)) * 125_000_000
            let result = rules.feed(
                minute,
                rows: [
                    F.process(1, amount), F.process(2, minute == 3 ? nil : amount),
                    F.process(3, amount, start: minute < 6 ? 77 : 78),
                ])
            #expect(result.point.readable == (minute == 3 ? 2 : 3))
            if minute < 10 {
                #expect(!result.notify && result.point.evaluatedProcesses == nil)
            } else {
                #expect(result.notify && result.point.evaluatedProcesses == 1)
                let record = try #require(result.event)
                #expect(record.causes.map(\.key) == [.growth(ProcessID(pid: 1, start: 100))])
            }
        }
    }

    @Test func t03ManualRecheckUsesLatestDiskButNeverAddsAMinute() throws {
        var rules = ResourceRules()
        for m in 0...10 {
            rules.feed(m, disk: (30 - Int64(m)) * gb, rows: [F.process(1, gb)])
        }
        let sample = F.sample(disk: 4 * gb, swap: 2 * gb, rows: [F.process(1, 2 * gb)])
        let sudden = rules.evaluate(sample, at: F.start.addingTimeInterval(630), tick: 630, extra: true)
        #expect(sudden.notify && sudden.point.diskChange == -26 * gb && sudden.point.swapChange == gb)
        #expect(sudden.point.recheck == true && sudden.point.evaluatedProcesses == nil)
        let event = try #require(sudden.event)
        #expect(WatchNotice.risk(event).body.contains("减少 26.00 GB"))
        #expect(rules.feed(11, disk: 17 * gb).event?.level == .red)
        #expect(rules.feed(11, disk: 17 * gb, extra: true).event?.level == .red)
        #expect(rules.feed(12, disk: 17 * gb).event?.ongoing == false)
    }

    @Test func t06EscalationDuringRecoveryDoesNotDescribeADecreaseAsGrowth() throws {
        var rules = ResourceRules()
        for m in 0...10 { rules.feed(m, rows: [F.process(1, gb + Int64(m) * 100_000_000)]) }
        let r = rules.feed(11, disk: 3 * gb, rows: [F.process(1, gb / 2)])
        #expect(r.notify)
        let event = try #require(r.event)
        let text = WatchNotice.risk(event).body
        #expect(text.contains("当前足迹 500.00 MB") && !text.contains("增至"))
        #expect(!text.contains("ExampleApp"))
    }

    @Test func t03TrendBreaksOnChangesAndFailedReadings() {
        for mode in 0...5 {
            var rules = ResourceRules()
            for m in 0...10 {
                if mode == 0 && m == 6 { rules.interrupt() }
                let changed = m >= 5
                let row = F.process(
                    mode == 1 && changed ? 22 : 11, mode == 2 && m == 6 ? nil : gb + Int64(m) * 120_000_000,
                    start: mode == 3 && changed ? 111 : 100)
                let r = rules.feed(
                    mode == 4 && changed ? m + 1 : m, rows: [row], wallShift: mode == 5 && changed ? 3600 : 0)
                #expect(r.event == nil)
            }
            rules.interrupt()
            #expect(rules.feed(15, disk: 3 * gb).event?.level == .red)
        }
    }

    @Test func t04PermissionsPreserveUnknownCausesAndAllowIndependentAlerts() throws {
        var rules = ResourceRules()
        let partial = rules.feed(0, rows: [F.service(1, 3 * gb), F.service(2, nil)])
        #expect(partial.notify && partial.point.focus == 3 * gb && !partial.point.focusComplete)
        #expect(partial.event?.causes.first?.lowerBound == true)
        let unknown = rules.feed(1, rows: [F.service(1, nil), F.service(2, nil)])
        #expect(unknown.point.focus == nil && unknown.event?.unknown == true && !unknown.notify)
        let disk = rules.feed(2, disk: 4 * gb, swap: nil, rows: nil)
        #expect(disk.event?.level == .red && disk.notify)
        let swap = rules.feed(3, disk: nil, swap: 9 * gb, rows: nil)
        #expect(swap.notify && swap.event?.level == .yellow && swap.event?.unknown == true)
        let back = rules.feed(4, disk: 4 * gb, swap: 9 * gb)
        #expect(!back.notify && back.event?.level == .red)
        #expect(back.event?.causes.first(where: { $0.key == .services })?.active == false)
        #expect(back.event?.causes.first(where: { $0.key == .disk })?.active == true)
    }

    @Test func t05IndependentDowngradesBoundariesAndRestart() throws {
        var rules = ResourceRules()
        let first = rules.feed(0, disk: 4 * gb)
        #expect(first.notify && first.event?.level == .red)
        rules = ResourceRules(restored: first.event)
        #expect(rules.active?.unknown == true)
        for m in 1...4 {
            let r = rules.feed(m, disk: 5 * gb + (m.isMultiple(of: 2) ? 100_000_000 : -100_000_000))
            #expect(!r.notify && r.event?.level == .red && r.event?.id == first.event?.id)
        }
        #expect(rules.feed(5, disk: 7 * gb).event?.level == .red)
        #expect(rules.feed(6, disk: 7 * gb).event?.level == .orange)
        #expect(rules.feed(7, disk: 18 * gb).event?.ongoing == true)
        let closed = rules.feed(8, disk: 18 * gb)
        #expect(closed.event?.ongoing == false && !closed.notify)
        let next = rules.feed(9, disk: 4 * gb)
        #expect(next.notify && next.event?.id != first.event?.id)
    }

    @Test func t05SafetyVotesDoNotSurviveUnknownSamplesOrSleep() {
        var rules = ResourceRules()
        rules.feed(0, disk: 4 * gb)
        rules.feed(1)
        rules.feed(2, disk: nil)
        #expect(rules.feed(3).event?.level == .red)
        #expect(rules.feed(4, extra: true).event?.level == .red)
        #expect(rules.feed(5).event?.level == .red)
        rules.interrupt()
        #expect(rules.feed(6).event?.level == .red)
        #expect(rules.feed(7).event?.ongoing == false)
    }

    @Test func t05ServiceOverlapAndConfirmedExit() throws {
        var rules = ResourceRules()
        for m in 0...10 {
            let row = F.service(1, 2 * gb + 1 + Int64(m) * 100_000_000)
            let r = rules.feed(m, rows: [row, row])
            #expect(r.notify == (m == 0))
            #expect(r.point.focus == row.footprint)
        }
        #expect(rules.active?.causes.count == 2)
        #expect(rules.feed(11, rows: [F.service(1, nil)]).event?.unknown == true)
        let end = rules.feed(12, rows: [F.process(1, gb, start: 101)])
        #expect(end.event?.ongoing == false && !end.notify)
        #expect(end.event?.causes.allSatisfy { $0.confirmedExit == true } == true)
    }

    @Test func t05ExactRecoveryLevelsAreInclusiveAndIndependent() throws {
        var rules = ResourceRules()
        rules.feed(0, disk: 4 * gb, swap: 9 * gb, rows: [F.service(1, 3 * gb)])
        for m in 1...2 {
            let r = rules.feed(
                m, disk: 6 * gb - 1, swap: 7 * gb + 1, rows: [F.service(1, 1_600_000_001)])
            #expect(r.event?.level == .red && r.event?.causes.filter(\.active).count == 3)
        }
        for m in 3...4 {
            let r = rules.feed(m, disk: 6 * gb, swap: 7 * gb, rows: [F.service(1, 1_600_000_000)])
            #expect(!r.notify && r.event?.level == (m == 3 ? .red : .orange))
        }
        #expect(rules.active?.causes.filter(\.active).map(\.key) == [.disk])
        #expect(rules.feed(5, disk: 17 * gb - 1).event?.level == .orange)
        #expect(rules.feed(6, disk: 17 * gb).event?.level == .orange)
        let closed = try #require(rules.feed(7, disk: 17 * gb).event)
        #expect(!closed.ongoing && closed.peak == .red && closed.minimumDisk == 4 * gb)
    }
}
