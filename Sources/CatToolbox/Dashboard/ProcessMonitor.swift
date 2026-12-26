import Darwin
import Foundation

/// Only the previous accounting counters are needed for CPU deltas. Never store names, paths,
/// arguments or per-process observations in the dashboard's time series.
struct ProcessCounter: Sendable {
    let id: ProcessID
    let ticks: UInt64
    let footprint: Int64
    let read: UInt64
    let written: UInt64

    init(id: ProcessID, ticks: UInt64, footprint: Int64, read: UInt64 = 0, written: UInt64 = 0) {
        self.id = id
        self.ticks = ticks
        self.footprint = footprint
        self.read = read
        self.written = written
    }

    init?(_ pid: Int32, _ usage: rusage_info_v2) {
        let (time, overflow) = usage.ri_user_time.addingReportingOverflow(usage.ri_system_time)
        guard !overflow, pid > 0, usage.ri_proc_start_abstime > 0, usage.ri_proc_exit_abstime == 0,
            let footprint = Int64(exactly: usage.ri_phys_footprint)
        else { return nil }
        self.init(
            id: .init(pid: pid, start: usage.ri_proc_start_abstime), ticks: time,
            footprint: footprint, read: usage.ri_diskio_bytesread, written: usage.ri_diskio_byteswritten)
    }
}

struct MonitorProcess: Identifiable, Sendable, Equatable {
    let id: ProcessID
    var name: String?
    let fraction: Double?
    let memory: Int64
    let io: Double?

    // rusage_info_v2 and mach_absolute_time use the same Mach timebase.
    // 1.0 corresponds to one fully utilized logical CPU, as in Activity Monitor.
    init(_ sample: ProcessCounter, previous: ProcessCounter?, elapsed: UInt64?, seconds: Double?) {
        id = sample.id
        memory = sample.footprint
        guard let previous, previous.id == sample.id, let elapsed, elapsed > 0,
            let seconds, seconds.isFinite, seconds > 0
        else {
            fraction = nil
            io = nil
            return
        }
        fraction = sample.ticks < previous.ticks ? nil : Double(sample.ticks - previous.ticks) / Double(elapsed)
        if sample.read >= previous.read, sample.written >= previous.written {
            let bytes = Double(sample.read - previous.read) + Double(sample.written - previous.written)
            io = (bytes / seconds).isFinite ? bytes / seconds : nil
        } else {
            io = nil
        }
    }

    var cpuLabel: String {
        guard let fraction, fraction.isFinite, fraction >= 0 else { return "—" }
        return DashboardValue.number(fraction * 100, digits: 1) + "%"
    }
}

enum ProcessOrder: String, CaseIterable, Sendable {
    case cpu = "CPU"
    case memory = "内存"
    case io = "读写"

    func ranksBefore(_ lhs: MonitorProcess, _ rhs: MonitorProcess) -> Bool {
        if self == .cpu, lhs.fraction != rhs.fraction { return (lhs.fraction ?? -1) > (rhs.fraction ?? -1) }
        if self == .io, lhs.io != rhs.io { return (lhs.io ?? -1) > (rhs.io ?? -1) }
        if lhs.memory != rhs.memory { return lhs.memory > rhs.memory }
        return lhs.id.pid < rhs.id.pid
    }
}

struct ProcessSummary: Sendable, Equatable {
    let total: Int
    let readable: Int
    let leaders: [MonitorProcess]

    var anonymized: Self {
        Self(
            total: total, readable: readable,
            leaders: leaders.map {
                var result = $0
                result.name = nil
                return result
            })
    }

    func ranked(by order: ProcessOrder, count: Int) -> [MonitorProcess] {
        Array(leaders.sorted(by: order.ranksBefore).prefix(max(0, min(count, ProcessSampler.limit))))
    }
}

/// A sample is collected on the dashboard worker only when a full-size window is visible.
/// Read only the small set of names that can be displayed, verifying PID identity after reading.
struct ProcessSampler: Sendable {
    static let limit = 10
    private var last: [ProcessID: ProcessCounter] = [:]
    private var timestamp: UInt64?
    private static let secondsPerTick: Double = {
        var timebase = mach_timebase_info_data_t()
        guard mach_timebase_info(&timebase) == KERN_SUCCESS, timebase.denom != 0 else { return 0 }
        return Double(timebase.numer) / Double(timebase.denom) * 1e-9
    }()

    mutating func capture(interval: Int, showNames: Bool) -> ProcessSummary? {
        guard let ids = try? ResourceReader.list().get() else {
            self = ProcessSampler()
            return nil
        }
        let now = mach_absolute_time()
        let elapsed = timestamp.flatMap { now > $0 ? now - $0 : nil }
        let seconds = elapsed.map { Double($0) * Self.secondsPerTick }
        let usable = (seconds ?? 0) <= Double(interval) * 2.5
        var counters = [ProcessID: ProcessCounter]()
        var rows = [MonitorProcess]()
        let unique = Set(ids.filter { $0 > 0 })
        counters.reserveCapacity(unique.count)
        rows.reserveCapacity(unique.count)
        for pid in unique {
            if Task.isCancelled { return nil }
            guard let usage = try? ResourceReader.usage(pid).get(),
                let counter = ProcessCounter(pid, usage)
            else { continue }
            counters[counter.id] = counter
            rows.append(
                MonitorProcess(
                    counter, previous: usable ? last[counter.id] : nil,
                    elapsed: elapsed, seconds: seconds))
        }
        last = counters
        timestamp = now
        var names = [MonitorProcess]()
        var included = Set<ProcessID>()
        var buffer = [UInt8](repeating: 0, count: 4096)
        for order in ProcessOrder.allCases {
            for var row in rows.sorted(by: order.ranksBefore).prefix(Self.limit) {
                if Task.isCancelled { return nil }
                guard included.insert(row.id).inserted else { continue }
                if showNames {
                    let raw = ResourceReader.processName(row.id.pid, buffer: &buffer)
                    guard let verified = try? ResourceReader.usage(row.id.pid).get(),
                        verified.ri_proc_start_abstime == row.id.start
                    else { continue }
                    if let raw {
                        row.name = String(raw.filter { !$0.isNewline && !$0.isASCIIControl }.prefix(80))
                    }
                }
                names.append(row)
            }
        }
        return ProcessSummary(total: unique.count, readable: rows.count, leaders: names)
    }
}

extension Character {
    fileprivate var isASCIIControl: Bool {
        guard let asciiValue else { return false }
        return asciiValue < 32 || asciiValue == 127
    }
}
