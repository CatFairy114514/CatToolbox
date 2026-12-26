import Foundation

enum AwakeSchedule: Equatable, Sendable {
    static let choices = [15, 30, 60, 120]
    static let limits = 1...1440
    case minutes(Int)
    case until(hour: Int, minute: Int)

    static func parseMinutes(_ text: String) -> Int? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 4,
            let digits = trimmed.applyingTransform(.fullwidthToHalfwidth, reverse: false),
            digits.allSatisfy({ $0.isASCII && $0.isNumber }),
            let value = Int(digits), limits.contains(value)
        else { return nil }
        return value
    }

    func end(from now: Date, calendar: Calendar = .autoupdatingCurrent) -> Date? {
        switch self {
        case .minutes(let value):
            guard Self.limits.contains(value) else { return nil }
            return now.addingTimeInterval(TimeInterval(value * 60))
        case .until(let h, let m):
            guard (0...23).contains(h), (0...59).contains(m) else { return nil }
            return calendar.nextDate(
                after: now, matching: DateComponents(hour: h, minute: m, second: 0),
                matchingPolicy: .nextTime, repeatedTimePolicy: .first)
        }
    }

    static func durationLabel(_ minutes: Int) -> String {
        if minutes < 60 { return "\(minutes) 分钟" }
        let hours = minutes / 60
        let left = minutes % 60
        return left > 0 ? "\(hours) 小时 \(left) 分钟" : "\(hours) 小时"
    }

    static func endLabel(_ end: Date, now: Date, calendar: Calendar = .autoupdatingCurrent) -> String {
        let prefix = calendar.isDate(end, inSameDayAs: now) ? "" : "明天 "
        return prefix
            + String(
                format: "%02d:%02d", calendar.component(.hour, from: end), calendar.component(.minute, from: end))
    }
}

struct AwakeSession: Equatable, Sendable {
    let schedule: AwakeSchedule
    let end: Date
    let length: TimeInterval
    let deadline: ContinuousClock.Instant

    init?(
        schedule: AwakeSchedule, now: Date, instant: ContinuousClock.Instant,
        calendar: Calendar = .autoupdatingCurrent
    ) {
        guard let end = schedule.end(from: now, calendar: calendar), end > now else { return nil }
        self.schedule = schedule
        self.end = end
        length = end.timeIntervalSince(now)
        deadline = instant.advanced(by: .seconds(length))
    }

    /// A duration includes sleep, independent of wall-clock adjustments. An explicit time also stops
    /// if the clock jumps past it, and a backward jump cannot extend the original power request.
    func remaining(at now: Date, instant: ContinuousClock.Instant) -> TimeInterval {
        let delta = instant.duration(to: deadline).components
        let elapsedBound = max(0, Double(delta.seconds) + Double(delta.attoseconds) / 1e18)
        switch schedule {
        case .minutes: return elapsedBound
        case .until: return max(0, min(end.timeIntervalSince(now), elapsedBound))
        }
    }

    func timeLabel(now: Date, instant: ContinuousClock.Instant) -> String {
        // Reading Date and ContinuousClock is not atomic. Keep an exact hh:mm boundary stable.
        let projected = now.addingTimeInterval(remaining(at: now, instant: instant))
        let target = abs(projected.timeIntervalSince(end)) < 0.5 ? end : projected
        return AwakeSchedule.endLabel(target, now: now)
    }

    static func countdown(_ remaining: TimeInterval) -> String {
        let seconds = max(0, Int(remaining.rounded(.up)))
        if seconds >= 3600 {
            return String(format: "%d:%02d:%02d", seconds / 3600, (seconds / 60) % 60, seconds % 60)
        }
        return String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }
}
