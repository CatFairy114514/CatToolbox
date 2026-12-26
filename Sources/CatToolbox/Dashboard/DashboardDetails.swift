import Darwin
import Foundation
import IOKit
import IOKit.storage
import SystemConfiguration

struct ProcessorSplit: Sendable, Equatable {
    let user: Double
    let system: Double
    let idle: Double
    let busy: Double

    init?(_ current: ProcessorTicks, since old: ProcessorTicks) {
        guard current.user >= old.user, current.nice >= old.nice,
            current.system >= old.system, current.idle >= old.idle
        else { return nil }
        let foreground = Double(current.user - old.user) + Double(current.nice - old.nice)
        let kernel = Double(current.system - old.system)
        let free = Double(current.idle - old.idle)
        let total = foreground + kernel + free
        guard total > 0 else { return nil }
        user = foreground / total
        system = kernel / total
        idle = free / total
        busy = (foreground + kernel) / total
    }
}

struct MemoryBreakdown: Sendable, Equatable {
    let anonymous: Int64
    let wired: Int64
    let compressed: Int64
    let capacity: DashboardCapacity

    init?(anonymousPages: Int64, wiredPages: Int64, compressedPages: Int64, page: Int64, total: Int64) {
        guard page > 0, total > 0 else { return nil }
        let limit = total / page
        guard (0...limit).contains(anonymousPages), (0...(limit - anonymousPages)).contains(wiredPages),
            (0...(limit - anonymousPages - wiredPages)).contains(compressedPages)
        else { return nil }
        anonymous = anonymousPages * page
        wired = wiredPages * page
        compressed = compressedPages * page
        guard let capacity = DashboardCapacity(used: anonymous + wired + compressed, total: total) else {
            return nil
        }
        self.capacity = capacity
    }
}

struct DiskCounters: Sendable, Equatable {
    typealias Devices = [UInt64: DiskCounters]
    let read: UInt64
    let written: UInt64

    // Read only byte counters. Driver registry IDs are ephemeral baseline keys.
    // Do not ask for volume labels, file paths or hardware serial numbers.
    static func current() -> Devices? {
        var iterator: io_iterator_t = 0
        guard let match = IOServiceMatching("IOBlockStorageDriver"),
            IOServiceGetMatchingServices(kIOMainPortDefault, match, &iterator) == KERN_SUCCESS
        else { return nil }
        defer { IOObjectRelease(iterator) }
        var result: Devices = [:]
        while true {
            let driver = IOIteratorNext(iterator)
            guard driver != IO_OBJECT_NULL else { break }
            defer { IOObjectRelease(driver) }
            var key: UInt64 = 0
            guard IORegistryEntryGetRegistryEntryID(driver, &key) == KERN_SUCCESS,
                let properties = IORegistryEntryCreateCFProperty(
                    driver, kIOBlockStorageDriverStatisticsKey as CFString, kCFAllocatorDefault, 0
                )?.takeRetainedValue() as? [String: Any],
                let input = properties[kIOBlockStorageDriverStatisticsBytesReadKey] as? UInt64,
                let output = properties[kIOBlockStorageDriverStatisticsBytesWrittenKey] as? UInt64
            else { return nil }
            result[key] = .init(read: input, written: output)
        }
        return result.isEmpty || IOIteratorIsValid(iterator) == 0 ? nil : result
    }
}

struct DiskSpeed: Sendable, Equatable {
    let read: Double
    let write: Double
    static func between(_ old: DiskCounters.Devices, _ new: DiskCounters.Devices, elapsed: Double) -> Self? {
        guard elapsed > 0, elapsed.isFinite, !new.isEmpty, old.keys == new.keys else { return nil }
        var input = 0.0
        var output = 0.0
        for (key, value) in new {
            guard let last = old[key], value.read >= last.read, value.written >= last.written else { return nil }
            input += Double(value.read - last.read)
            output += Double(value.written - last.written)
        }
        guard (input / elapsed).isFinite, (output / elapsed).isFinite else { return nil }
        return .init(read: input / elapsed, write: output / elapsed)
    }
}

struct InterfaceLabel: Sendable, Equatable, Hashable {
    let device: String
    let kind: String
    var title: String { kind.isEmpty ? device : kind + " · " + device }
}

/// Resolve interface types off the main thread, and only when a new interface appears.
/// No SSID, network service nickname, addresses, traffic contents or remote probes.
private actor InterfaceCatalog {
    static let shared = InterfaceCatalog()
    private var indices = Set<UInt16>()
    private var labels = [UInt16: InterfaceLabel]()
    private var checked = -Double.infinity

    func names(for indices: Set<UInt16>, uptime: TimeInterval) -> [UInt16: InterfaceLabel] {
        if self.indices == indices && (0..<60).contains(uptime - checked) { return labels }
        self.indices = indices
        checked = uptime
        labels = [:]
        guard !indices.isEmpty else { return [:] }
        let interfaces = SCNetworkInterfaceCopyAll() as? [SCNetworkInterface] ?? []
        for index in indices {
            var name = [CChar](repeating: 0, count: Int(IF_NAMESIZE))
            guard if_indextoname(UInt32(index), &name) != nil,
                let device = name.withUnsafeBufferPointer({
                    $0.baseAddress.flatMap { String(validatingCString: $0) }
                }),
                device.hasPrefix("en"), UInt32(device.dropFirst(2)) != nil
            else { continue }
            let service = interfaces.first { SCNetworkInterfaceGetBSDName($0) as String? == device }
            let kind = NetworkRoute.Kind.identify(
                device: device, type: service.flatMap { SCNetworkInterfaceGetInterfaceType($0) as String? },
                hardware: service.flatMap { SCNetworkInterfaceGetLocalizedDisplayName($0) as String? })
            labels[index] = InterfaceLabel(device: device, kind: kind == .other ? "" : kind.label)
        }
        return labels
    }
}

struct DashboardRawDetails: Sendable {
    var cores: [ProcessorTicks] = []
    var memory: MemoryBreakdown?
    var pressure = SceneMetrics.Pressure.unknown
    var heat: String?
    var storage: DiskCounters.Devices?
    var names: [UInt16: InterfaceLabel] = [:]
    var graphics: GraphicsReading?

    static func names(_ traffic: TrafficCounters.Interfaces?, uptime: TimeInterval) async -> [UInt16:
        InterfaceLabel]
    {
        await InterfaceCatalog.shared.names(for: Set((traffic ?? [:]).keys), uptime: uptime)
    }
}

struct DashboardDetails: Equatable, Sendable {
    let processor: ProcessorSplit?
    let cores: [Double?]
    let memory: MemoryBreakdown?
    let pressure: SceneMetrics.Pressure
    let heat: String?
    let graphics: GraphicsReading?
    let io: DiskSpeed?
    let interfaces: [InterfaceLabel: TransferRate]
    let duration: TimeInterval

    init(_ next: DashboardSnapshot, since old: DashboardSnapshot?) {
        memory = next.detail.memory
        pressure = next.detail.pressure
        heat = next.detail.heat
        graphics = next.detail.graphics
        guard let old else {
            processor = nil
            cores = []
            io = nil
            interfaces = [:]
            duration = 0
            return
        }
        let elapsed = next.uptime - old.uptime
        duration = elapsed
        processor = next.ticks.flatMap { new in old.ticks.flatMap { ProcessorSplit(new, since: $0) } }
        cores =
            next.detail.cores.count == old.detail.cores.count
            ? zip(next.detail.cores, old.detail.cores).map { $0.utilization(since: $1) } : []
        io = next.detail.storage.flatMap { new in
            old.detail.storage.flatMap { DiskSpeed.between($0, new, elapsed: elapsed) }
        }
        var rates: [InterfaceLabel: TransferRate] = [:]
        if let counters = next.traffic, let prior = old.traffic {
            for (key, current) in counters {
                guard let before = prior[key], let label = next.detail.names[key],
                    old.detail.names[key] == label
                else { continue }
                rates[label] = TransferRate.between([key: before], [key: current], elapsed: elapsed)
            }
        }
        interfaces = rates
    }
}
