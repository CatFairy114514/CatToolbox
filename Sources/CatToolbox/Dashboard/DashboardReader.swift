import Darwin
import Foundation

/// Base sampler uses only read-only kernel counters. The separate aggregate CLI check also measures census coverage.
enum DashboardReader {
    static let chip: String = {
        var buffer = [CChar](repeating: 0, count: 128)
        var size = buffer.count
        guard sysctlbyname("machdep.cpu.brand_string", &buffer, &size, nil, 0) == 0,
            size > 1, size <= buffer.count
        else { return "Mac" }
        return String(decoding: buffer.prefix(size - 1).map(UInt8.init(bitPattern:)), as: UTF8.self)
    }()

    @concurrent static func capture() async -> DashboardSnapshot {
        var result = snapshot()
        result.detail.names = await DashboardRawDetails.names(result.traffic, uptime: result.uptime)
        return result
    }

    /// Standalone, before AppKit starts. Report only aggregate values, never interface identifiers.
    static func printCoverage() {
        var history = DashboardHistory()
        history.add(snapshot(), interval: 1)
        Thread.sleep(forTimeInterval: 1)
        var sample = snapshot()
        var device = MachineSampler()
        let machine = device.capture(into: &sample, interval: 1, showNames: false)
        history.add(sample, interval: 1)
        guard let point = history.points.last else { return }
        let report: [String: Double?] = [
            "cpuFraction": point.cpu, "memoryUsed": point.memory.map { Double($0.used) },
            "memoryTotal": point.memory.map { Double($0.total) },
            "swapUsed": point.swap.map(Double.init), "diskAvailable": point.disk.map { Double($0.available) },
            "diskTotal": point.disk.map { Double($0.total) }, "bytesReceivedPerSecond": point.rate?.download,
            "bytesSentPerSecond": point.rate?.upload,
            "coreReadings": Double(point.detail.cores.compactMap { $0 }.count),
            "userFraction": point.detail.processor?.user, "systemFraction": point.detail.processor?.system,
            "anonymous": point.detail.memory.map { Double($0.anonymous) },
            "wired": point.detail.memory.map { Double($0.wired) },
            "compressed": point.detail.memory.map { Double($0.compressed) },
            "diskReadPerSecond": point.detail.io?.read, "diskWrittenPerSecond": point.detail.io?.write,
            "graphicsFraction": point.detail.graphics?.usage, "rendererFraction": point.detail.graphics?.renderer,
            "tilerFraction": point.detail.graphics?.tiler,
            "graphicsCores": point.detail.graphics?.cores.map(Double.init),
            "logicalCores": machine.map { Double($0.hardware.logical) },
            "performanceCores": machine?.hardware.performance.map(Double.init),
            "efficiencyCores": machine?.hardware.efficiency.map(Double.init),
            "oneMinuteLoad": machine?.load.first, "onlineDisplays": machine?.display?.online.map(Double.init),
            "displayHz": machine?.display?.hertz, "batteryPercent": machine?.power?.percent.map(Double.init),
            "batteryCycles": machine?.cycles.map(Double.init),
            "processes": machine?.processes.map { Double($0.total) },
            "readableProcesses": machine?.processes.map { Double($0.readable) },
        ]
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        if let json = try? encoder.encode(report) { print(String(decoding: json, as: UTF8.self)) }
    }

    private static func snapshot() -> DashboardSnapshot {
        let port = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, port) }
        let processors = processorSnapshot(port)
        let ram = memorySnapshot(port)
        let io = DiskCounters.current()
        let traffic = interfaces()
        let date = Date.now
        let uptime = ProcessInfo.processInfo.systemUptime
        let disk = (try? SystemSpace.dataSpace().get()).flatMap {
            DashboardCapacity(used: $0.total - $0.available, total: $0.total)
        }
        return DashboardSnapshot(
            date: date, uptime: uptime, ticks: processors?.total, memory: ram?.capacity,
            swap: try? SystemSpace.swap().get(), disk: disk, traffic: traffic,
            detail: DashboardRawDetails(
                cores: processors?.cores ?? [], memory: ram, pressure: .current(),
                heat: SceneMetrics(thermal: ProcessInfo.processInfo.thermalState).heat, storage: io))
    }

    // HOST_CPU_LOAD_INFO can repeat the exact same cached snapshot across
    // rapid reopenings. Read the logical CPUs together and sum the counters.
    static func processor(_ port: host_t) -> ProcessorTicks? { processorSnapshot(port)?.total }

    private static func processorSnapshot(_ port: host_t) -> (total: ProcessorTicks, cores: [ProcessorTicks])? {
        var cores: natural_t = 0
        var data: processor_info_array_t?
        var count: mach_msg_type_number_t = 0
        let code = host_processor_info(port, PROCESSOR_CPU_LOAD_INFO, &cores, &data, &count)
        guard code == KERN_SUCCESS, let data else { return nil }
        defer {
            vm_deallocate(
                mach_task_self_, vm_address_t(UInt(bitPattern: data)),
                vm_size_t(count) * UInt(MemoryLayout<integer_t>.stride))
        }
        let buffer = UnsafeBufferPointer(start: data, count: Int(count))
        guard let total = processorTotals(buffer, cores: Int(cores)) else { return nil }
        let width = Int(CPU_STATE_MAX)
        let breakdown = (0..<Int(cores)).compactMap { index in
            processorTotals(UnsafeBufferPointer(rebasing: buffer[index * width..<(index + 1) * width]), cores: 1)
        }
        return (total, breakdown)
    }

    static func processorTotals(_ readings: UnsafeBufferPointer<integer_t>, cores: Int) -> ProcessorTicks? {
        let width = Int(CPU_STATE_MAX)
        guard cores > 0, readings.count % width == 0, cores == readings.count / width else { return nil }
        // Keep the unsigned counters and rollover semantics used by ProcessorTicks.
        func ticks(_ state: Int32) -> UInt32 {
            stride(from: Int(state), to: readings.count, by: width).reduce(UInt32(0)) {
                $0 &+ UInt32(bitPattern: readings[$1])
            }
        }
        return ProcessorTicks(
            user: ticks(CPU_STATE_USER), system: ticks(CPU_STATE_SYSTEM),
            idle: ticks(CPU_STATE_IDLE), nice: ticks(CPU_STATE_NICE))
    }

    static func memory(_ port: host_t) -> DashboardCapacity? { memorySnapshot(port)?.capacity }

    private static func memorySnapshot(_ port: host_t) -> MemoryBreakdown? {
        var info = vm_statistics64_data_t()
        let size = MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.size
        var count = mach_msg_type_number_t(size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: size) {
                host_statistics64(port, HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS, count == size,
            let total = Int64(exactly: ProcessInfo.processInfo.physicalMemory)
        else { return nil }
        // Estimate resident app + wired + compressed pages. Cached files and swap are not added.
        let anonymous = max(0, Int64(info.internal_page_count) - Int64(info.purgeable_count))
        return MemoryBreakdown(
            anonymousPages: anonymous, wiredPages: Int64(info.wire_count),
            compressedPages: Int64(info.compressor_page_count), page: Int64(getpagesize()), total: total)
    }

    /// NET_RT_IFLIST2 provides 64-bit counters, including on high-throughput connections.
    private static func interfaces() -> TrafficCounters.Interfaces? {
        var query: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        let count = UInt32(query.count)
        var length = 0
        guard sysctl(&query, count, nil, &length, nil, 0) == 0, (1...4_194_304).contains(length) else {
            return nil
        }
        var bytes = Data(count: length + 4096)
        length = bytes.count
        let result = bytes.withUnsafeMutableBytes { buffer in
            sysctl(&query, count, buffer.baseAddress, &length, nil, 0)
        }
        guard result == 0, length <= bytes.count else { return nil }
        return bytes.withUnsafeBytes { buffer in
            parseInterfaces(UnsafeRawBufferPointer(rebasing: buffer[..<length])) { index in
                var name = [CChar](repeating: 0, count: Int(IF_NAMESIZE))
                guard if_indextoname(UInt32(index), &name) != nil else { return false }
                // Count Wi-Fi, Ethernet and USB networking once, not their VPN/loopback overlays.
                return name.withUnsafeBufferPointer {
                    guard let start = $0.baseAddress, let label = String(validatingCString: start) else {
                        return false
                    }
                    return label.hasPrefix("en") && UInt32(label.dropFirst(2)) != nil
                }
            }
        }
    }

    static func parseInterfaces(
        _ buffer: UnsafeRawBufferPointer, include: (UInt16) -> Bool
    ) -> TrafficCounters.Interfaces? {
        var output = TrafficCounters.Interfaces()
        var offset = 0
        while offset < buffer.count {
            guard buffer.count - offset >= 4 else { return nil }
            let length = Int(buffer.loadUnaligned(fromByteOffset: offset, as: UInt16.self))
            guard length >= 4, length <= buffer.count - offset else { return nil }
            defer { offset += length }
            guard buffer[offset + 3] == RTM_IFINFO2 else { continue }
            guard length >= MemoryLayout<if_msghdr2>.size else { return nil }
            let row = buffer.loadUnaligned(fromByteOffset: offset, as: if_msghdr2.self)
            let required = IFF_UP | IFF_RUNNING
            guard row.ifm_flags & (required | IFF_LOOPBACK) == required, include(row.ifm_index) else { continue }
            output[row.ifm_index] = TrafficCounters(
                received: row.ifm_data.ifi_ibytes, sent: row.ifm_data.ifi_obytes)
        }
        return output
    }
}
