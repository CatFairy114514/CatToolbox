import Foundation

@testable import CatToolbox

enum WatchFixture {
    static let start = Date(timeIntervalSince1970: 1_797_498_270)
    static let gb = WatchLimits.gb
    static func process(
        _ pid: Int32, _ value: Int64?, name: String = "ExampleApp", start: UInt64 = 100,
        issue: SampleIssue = .denied
    ) -> ProcessReading {
        ProcessReading(
            pid: pid, start: value == nil ? nil : start, name: name, footprint: value,
            issue: value == nil ? issue : nil)
    }

    static func sample(
        disk: Int64? = 30 * gb, swap: Int64? = gb, rows: [ProcessReading]? = [], issue: SampleIssue = .denied
    ) -> ResourceSample {
        ResourceSample(
            disk: disk.map { .success($0) } ?? .failure(issue),
            swap: swap.map { .success($0) } ?? .failure(issue),
            processes: rows.map { .success($0) } ?? .failure(issue))
    }

    static func service(_ pid: Int32 = 1, _ value: Int64?) -> ProcessReading {
        process(pid, value, name: ResourceReader.targets[pid == 1 ? 0 : 1])
    }
}

extension ResourceRules {
    @discardableResult
    mutating func feed(
        _ minute: Int, disk: Int64? = 30 * WatchLimits.gb, swap: Int64? = WatchLimits.gb,
        rows: [ProcessReading]? = [], extra: Bool = false, wallShift: Double = 0
    ) -> WatchEvaluation {
        let tick = Double(minute * 60)
        return evaluate(
            WatchFixture.sample(disk: disk, swap: swap, rows: rows),
            at: WatchFixture.start.addingTimeInterval(tick + wallShift), tick: tick, extra: extra)
    }
}
