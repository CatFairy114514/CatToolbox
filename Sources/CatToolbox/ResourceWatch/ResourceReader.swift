import Darwin
import Foundation

struct ProcessID: Hashable, Sendable, Codable {
    let pid: Int32
    let start: UInt64
}

struct ProcessReading: Sendable {
    let pid: Int32
    let start: UInt64?
    let name: String?
    let footprint: Int64?
    let issue: SampleIssue?
    var id: ProcessID? { start.map { ProcessID(pid: pid, start: $0) } }
}

struct ResourceSample: Sendable {
    typealias Bytes = Result<Int64, SampleIssue>
    let disk: Bytes
    let swap: Bytes
    let processes: Result<[ProcessReading], SampleIssue>
}

enum ResourceReader {
    static let targets = ["powerlogHelperd", "PerfPowerServicesSignpostReader"]

    static func disk() -> ResourceSample.Bytes { SystemSpace.dataSpace().map(\.available) }
    static func swap() -> ResourceSample.Bytes { SystemSpace.swap() }

    static func usage(_ pid: Int32) -> Result<rusage_info_v2, SampleIssue> {
        var info = rusage_info_v2()
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(pid, RUSAGE_INFO_V2, $0)
            }
        }
        guard status == 0 else { return .failure(SampleIssue(errno)) }
        guard info.ri_proc_exit_abstime == 0 else { return .failure(.exited) }
        return .success(info)
    }

    // proc_name may truncate the 31-byte service name. Resolve a long name from a
    // transient buffer, retaining neither the executable path nor program arguments.
    static func processName(_ pid: Int32, buffer: inout [UInt8]) -> String? {
        let count = buffer.withUnsafeMutableBytes { proc_name(pid, $0.baseAddress!, UInt32($0.count)) }
        if count > 0 && count < 31 {
            return String(decoding: buffer.prefix(Int(count)), as: UTF8.self)
        }
        let short = count > 0 ? String(decoding: buffer.prefix(Int(count)), as: UTF8.self) : nil
        let size = buffer.withUnsafeMutableBytes { proc_pidpath(pid, $0.baseAddress!, UInt32($0.count)) }
        guard size > 0 else {
            // Never turn the prefix of a longer, inaccessible executable into a service match.
            guard let short, !targets.contains(short) else { return nil }
            return short + "…"
        }
        let bytes = buffer.prefix(Int(size)).prefix { $0 != 0 }
        guard let last = bytes.lastIndex(of: 47), last + 1 < bytes.endIndex else { return nil }
        return String(decoding: bytes[(last + 1)...], as: UTF8.self)
    }

    static func list() -> Result<[Int32], SampleIssue> {
        let count = Int(proc_listallpids(nil, 0))
        guard count > 0 else { return .failure(.temporary) }
        var size = count + max(128, count / 4)
        for _ in 0..<3 {
            var buffer = [Int32](repeating: 0, count: size)
            let n = Int(buffer.withUnsafeMutableBytes { proc_listallpids($0.baseAddress, Int32($0.count)) })
            guard n > 0 else { return .failure(.temporary) }
            if n < size { return .success(Array(buffer.prefix(n))) }
            size *= 2
        }
        // An incomplete census cannot establish that a process has exited.
        return .failure(.temporary)
    }

    // An exited child awaiting collection can return EPERM for rusage and
    // no executable name. Do not infer exit from either failure alone.
    static func isZombie(_ pid: Int32) -> Bool {
        guard pid > 0 else { return false }
        var query = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        guard sysctl(&query, 4, &info, &size, nil, 0) == 0 else { return false }
        return confirmsExit(info, size: size, pid: pid)
    }

    static func confirmsExit(_ info: kinfo_proc, size: Int, pid: Int32) -> Bool {
        size == MemoryLayout<kinfo_proc>.stride && info.kp_proc.p_pid == pid && info.kp_proc.p_stat == SZOMB
    }

    static func processes() -> Result<[ProcessReading], SampleIssue> {
        list().flatMap { ids in
            var buffer = [UInt8](repeating: 0, count: 4096)
            var seen = Set<Int32>()
            var rows = [ProcessReading]()
            rows.reserveCapacity(ids.count)
            for pid in ids where pid > 0 && seen.insert(pid).inserted {
                if Task.isCancelled { return .failure(.temporary) }
                let first = usage(pid)
                let name = processName(pid, buffer: &buffer)
                switch first {
                case .failure(let error):
                    let ended = error == .exited || (name == nil && isZombie(pid))
                    rows.append(
                        ProcessReading(
                            pid: pid, start: nil, name: name, footprint: nil, issue: ended ? .exited : error))
                case .success(let info):
                    let stamp = info.ri_proc_start_abstime
                    let bytes = Int64(exactly: info.ri_phys_footprint)
                    if let name, targets.contains(name),
                        (try? usage(pid).get().ri_proc_start_abstime) != stamp
                    {
                        rows.append(
                            ProcessReading(pid: pid, start: nil, name: name, footprint: nil, issue: .temporary))
                        continue
                    }
                    let complete = stamp > 0 && bytes != nil
                    rows.append(
                        ProcessReading(
                            pid: pid, start: complete ? stamp : nil, name: name,
                            footprint: complete ? bytes : nil,
                            issue: complete ? nil : .temporary))
                }
            }
            return .success(rows)
        }
    }

    // Run inside the signed release app. Only aggregate counts and byte values leave this function.
    static func printCoverage() {
        let start = ContinuousClock.now
        let disk = disk()
        let swap = swap()
        let processes = processes()
        print("Data bytes", disk, "swap used bytes", swap)
        let sample = ResourceSample(disk: disk, swap: swap, processes: processes)
        let point = WatchFrame(sample, time: .now, tick: 0).point
        print("coverage", point.monitoringState, point.coverageLabel, "重点服务", point.focusLabel)
        if let rows = try? processes.get() {
            let live = rows.filter { $0.issue != .exited }
            let readable = live.filter { $0.footprint != nil }
            print(
                "counts", rows.count, "alive", live.count, "footprints", readable.count, "unknown name",
                live.filter { $0.name == nil }.count, "long names",
                live.filter { ($0.name?.utf8.count ?? 0) >= 31 }.count,
                "denied", live.filter { $0.issue == .denied }.count, "pid1 readable",
                readable.contains { $0.pid == 1 })
            for name in targets {
                print(
                    name, "present", live.filter { $0.name == name }.count, "readable",
                    readable.filter { $0.name == name }.count)
            }
        } else {
            print("process list unavailable")
        }
        print("time", start.duration(to: .now))
    }
}
