import Foundation

struct WatchFrame {
    let time: Date
    let tick: TimeInterval
    var point = WatchPoint()
    var values: [ProcessID: Int64] = [:]
    var rows: [Int32: ProcessReading] = [:]

    init(_ sample: ResourceSample, time: Date, tick: TimeInterval) {
        self.time = time
        self.tick = tick
        switch sample.disk {
        case .success(let bytes): point.disk = bytes
        case .failure(let issue): point.diskIssue = issue
        }
        switch sample.swap {
        case .success(let bytes): point.swap = bytes
        case .failure(let issue): point.swapIssue = issue
        }
        switch sample.processes {
        case .failure(let issue): point.censusIssue = issue
        case .success(let list):
            rows.reserveCapacity(list.count)
            values.reserveCapacity(list.count)
            for row in list where row.issue != .exited {
                // One live instance per PID in a census. Duplicates never double count a service.
                if let existing = rows[row.pid] {
                    if existing.id != row.id { point.censusIssue = .temporary }
                    continue
                }
                rows[row.pid] = row
                point.count += 1
                if row.name == nil { point.unknownNames += 1 }
                if row.issue == .denied { point.denied += 1 }
                let valid = row.issue == nil && row.id != nil && row.footprint != nil
                if valid, let id = row.id, let bytes = row.footprint {
                    point.readable += 1
                    values[id] = bytes
                }
                if let index = point.targets.firstIndex(where: { $0.name == row.name }) {
                    point.targets[index].count += 1
                    if valid, let bytes = row.footprint {
                        point.targets[index].bytes += bytes
                        point.targets[index].readable += 1
                    }
                }
            }
        }
    }

    func didExit(_ id: ProcessID) -> Bool {
        guard point.censusIssue == nil else { return false }
        guard let row = rows[id.pid] else { return true }
        guard let start = row.start else { return false }
        return start != id.start
    }
}

struct GrowthWindow {
    let first: Int64
    let since: Date
    let rises: Int
    let net: Int64
    var triggered: Bool { rises >= WatchLimits.rises && net >= WatchLimits.growth }
}

struct ResourceWindow {
    private struct Minute {
        let time: Date
        let tick: TimeInterval
        var disk: Int64?
        var swap: Int64?
        var focus: Int64?
        var values: [ProcessID: Int64]
    }
    private var minutes: [Minute] = []

    mutating func clear() { minutes.removeAll(keepingCapacity: false) }

    /// A manual recheck can reveal an immediate risk. It never manufactures a minute or a recovery vote.
    mutating func append(_ frame: inout WatchFrame, extra: Bool) -> (minute: Bool, gap: Bool) {
        var gap = false
        if let previous = minutes.last {
            let elapsed = frame.tick - previous.tick
            let wall = frame.time.timeIntervalSince(previous.time)
            if elapsed < 0 || elapsed > WatchLimits.stale || abs(wall - elapsed) > 5 {
                clear()
                gap = true
            }
        }
        let minute = !extra && (minutes.last.map { frame.tick - $0.tick >= 50 } ?? true)
        if minute {
            let sample = Minute(
                time: frame.time, tick: frame.tick, disk: frame.point.disk, swap: frame.point.swap,
                focus: frame.point.focusComplete ? frame.point.focus : nil,
                values: frame.point.censusIssue == nil ? frame.values : [:])
            if minutes.count == WatchLimits.window { minutes.removeFirst() }
            minutes.append(sample)
        } else if let i = minutes.indices.last {
            // Missing intermediates must interrupt a trend, even on an unscheduled recheck.
            if frame.point.disk == nil { minutes[i].disk = nil }
            if frame.point.swap == nil { minutes[i].swap = nil }
            if !frame.point.focusComplete { minutes[i].focus = nil }
            if frame.point.censusIssue != nil {
                minutes[i].values.removeAll()
            } else {
                minutes[i].values = minutes[i].values.filter { frame.values[$0.key] != nil }
            }
        }
        frame.point.windowCount = minutes.count
        frame.point.recheck = !minute
        guard full, let start = minutes.first, WatchLimits.span.contains(frame.tick - start.tick) else {
            return (minute, gap)
        }
        // A fresh recheck may observe an abrupt drop. Compare the visible value with the
        // old baseline, without altering the scheduled growth and recovery windows.
        frame.point.diskChange = delta(\.disk, current: frame.point.disk)
        frame.point.swapChange = delta(\.swap, current: frame.point.swap)
        frame.point.focusChange = delta(\.focus, current: frame.point.focusComplete ? frame.point.focus : nil)
        return (minute, gap)
    }

    private var full: Bool {
        guard minutes.count == WatchLimits.window, let start = minutes.first, let end = minutes.last else {
            return false
        }
        return WatchLimits.span.contains(end.tick - start.tick)
    }

    private func delta(_ key: KeyPath<Minute, Int64?>, current: Int64?) -> Int64? {
        guard let first = minutes.first?[keyPath: key], let current,
            minutes.allSatisfy({ $0[keyPath: key] != nil })
        else { return nil }
        return current - first
    }

    func growth(_ id: ProcessID) -> GrowthWindow? {
        guard full, let start = minutes.first, let first = start.values[id] else { return nil }
        var previous = first
        var rises = 0
        for minute in minutes.dropFirst() {
            guard let bytes = minute.values[id] else { return nil }
            if bytes > previous { rises += 1 }
            previous = bytes
        }
        return GrowthWindow(first: first, since: start.time, rises: rises, net: previous - first)
    }
}
