import Foundation
import Testing

@testable import CatToolbox

struct AwakeScheduleTests {
    private let shanghai: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return cal
    }()

    @Test func validateTypedTime() {
        for text in ["", " ", "0", "1441", "-1", "+10", "9.9", "1 2", "abc", "60000", "二十", "∞"] {
            #expect(AwakeSchedule.parseMinutes(text) == nil)
        }
        #expect(AwakeSchedule.parseMinutes(" ０８ ") == 8)
        #expect(AwakeSchedule.parseMinutes("1") == 1)
        #expect(AwakeSchedule.parseMinutes("1440") == 1440)
        #expect(AwakeSchedule.minutes(Int.max).end(from: .now) == nil)
        #expect(AwakeSchedule.until(hour: 13, minute: -1).end(from: .now) == nil)
        #expect(AwakeSchedule.until(hour: 24, minute: 0).end(from: .now) == nil)
        #expect(AwakeSchedule.choices == [15, 30, 60, 120])
        #expect(AwakeSchedule.durationLabel(95) == "1 小时 35 分钟")
    }

    @Test func previewAndDeadlineAcrossMidnight() throws {
        let cal = shanghai
        let at = try #require(
            cal.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 23, minute: 45, second: 20)))
        let next = try #require(AwakeSchedule.until(hour: 0, minute: 15).end(from: at, calendar: cal))
        #expect(next.timeIntervalSince(at) == 1780)
        #expect(AwakeSchedule.endLabel(next, now: at, calendar: cal) == "明天 00:15")
        #expect(AwakeSchedule.endLabel(next, now: next, calendar: cal) == "00:15")
        let earlier = try #require(AwakeSchedule.until(hour: 23, minute: 45).end(from: at, calendar: cal))
        #expect(earlier.timeIntervalSince(at) == 86380)
        let evening = try #require(AwakeSchedule.until(hour: 23, minute: 59).end(from: at, calendar: cal))
        #expect(evening.timeIntervalSince(at) == 820)
        let exact = try #require(AwakeSchedule.until(hour: 0, minute: 15).end(from: next, calendar: cal))
        #expect(exact.timeIntervalSince(next) == 86400)
    }

    @Test func durationAndWallClockHandleAdjustments() throws {
        let at = Date.now
        let tick = ContinuousClock.now
        let duration = try #require(AwakeSession(schedule: .minutes(65), now: at, instant: tick))
        #expect(
            duration.remaining(at: at.addingTimeInterval(8000), instant: tick.advanced(by: .seconds(1))) == 3899)
        #expect(duration.remaining(at: at, instant: tick.advanced(by: .seconds(3900))) == 0)
        let clock = try #require(AwakeSession(schedule: .until(hour: 0, minute: 15), now: at, instant: tick))
        #expect(clock.remaining(at: clock.end, instant: tick) == 0)
        #expect(clock.remaining(at: at.addingTimeInterval(-7200), instant: tick) <= clock.length + 0.01)
        #expect(
            clock.timeLabel(now: at, instant: tick.advanced(by: .milliseconds(1)))
                == AwakeSchedule.endLabel(clock.end, now: at))
        #expect(AwakeSession.countdown(3600) == "1:00:00")
        #expect(AwakeSession.countdown(0.1) == "00:01")
        #expect(AwakeSession.countdown(-13) == "00:00")
    }
}
