import CoreGraphics
import Darwin
import Foundation
import IOKit
import SystemConfiguration

struct GraphicsReading: Sendable, Equatable {
    var usage: Double?
    var renderer: Double?
    var tiler: Double?
    var cores: Int?

    static func fraction(_ number: NSNumber?) -> Double? {
        guard let number, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        let value = number.doubleValue
        return value.isFinite && (0...100).contains(value) ? value / 100 : nil
    }

    /// Optional on Apple graphics drivers. Multiple accelerators cannot be disambiguated
    /// by registry iteration order, so don't silently present one as the whole machine.
    static func current() -> Self? {
        var iterator: io_iterator_t = 0
        guard
            IOServiceGetMatchingServices(
                kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iterator) == KERN_SUCCESS
        else { return nil }
        defer { IOObjectRelease(iterator) }
        let gpu = IOIteratorNext(iterator)
        guard gpu != 0 else { return nil }
        defer { IOObjectRelease(gpu) }
        let other = IOIteratorNext(iterator)
        if other != 0 {
            IOObjectRelease(other)
            return nil
        }
        guard IOIteratorIsValid(iterator) != 0 else { return nil }
        func property(_ key: String) -> AnyObject? {
            IORegistryEntryCreateCFProperty(gpu, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
        }
        let stats = property("PerformanceStatistics") as? [String: Any]
        let count = (property("gpu-core-count") as? NSNumber)?.intValue
        return Self(
            usage: fraction(stats?["Device Utilization %"] as? NSNumber),
            renderer: fraction(stats?["Renderer Utilization %"] as? NSNumber),
            tiler: fraction(stats?["Tiler Utilization %"] as? NSNumber),
            cores: count.flatMap { (1...4096).contains($0) ? $0 : nil })
    }
}

struct MachineDisplay: Equatable, Sendable {
    let builtIn: Bool
    let online: Int?
    let pixels: String
    let logical: String
    let hertz: Double?

    static func current() -> Self? {
        let main = CGMainDisplayID()
        guard main != kCGNullDirectDisplay, let mode = CGDisplayCopyDisplayMode(main),
            mode.pixelWidth > 0, mode.pixelHeight > 0
        else { return nil }
        var count: UInt32 = 0
        let valid = CGGetOnlineDisplayList(0, nil, &count) == .success
        let refresh = mode.refreshRate
        return Self(
            builtIn: CGDisplayIsBuiltin(main) != 0, online: valid && count > 0 ? Int(count) : nil,
            pixels: "\(mode.pixelWidth) × \(mode.pixelHeight)", logical: "\(mode.width) × \(mode.height)",
            hertz: refresh.isFinite && refresh > 0 ? refresh : nil)
    }
}

struct MachineHardware: Equatable, Sendable {
    let chip: String
    let system: String
    let logical: Int
    let performance: Int?
    let efficiency: Int?
    var product: String?

    var title: String {
        guard let name = product?.components(separatedBy: " (").first, !name.isEmpty else { return chip }
        return name + "  ·  " + chip
    }

    /// Product descriptions are shared by all machines of the model. Do not look up the
    /// computer name, hardware UUID, serial number or account information.
    private static func modelName() -> String? {
        let node = IORegistryEntryCopyFromPath(kIOMainPortDefault, "IODeviceTree:/product" as CFString)
        guard node != 0 else { return nil }
        defer { IOObjectRelease(node) }
        guard
            let bytes = IORegistryEntryCreateCFProperty(
                node, "product-name" as CFString,
                kCFAllocatorDefault, 0)?.takeRetainedValue() as? Data,
            let name = String(data: Data(bytes.prefix(while: { $0 != 0 })), encoding: .utf8),
            !name.isEmpty, name.count <= 96, !name.contains(where: { $0.isNewline })
        else { return nil }
        return name
    }

    static let current: Self = {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        let version =
            "macOS \(os.majorVersion).\(os.minorVersion)" + (os.patchVersion == 0 ? "" : ".\(os.patchVersion)")
        var groups: [String: Int] = [:]
        for index in 0..<4 {
            var name = [CChar](repeating: 0, count: 64)
            var nameSize = name.count
            var count: Int32 = 0
            var size = MemoryLayout<Int32>.size
            guard sysctlbyname("hw.perflevel\(index).name", &name, &nameSize, nil, 0) == 0,
                nameSize > 1, nameSize <= name.count,
                sysctlbyname("hw.perflevel\(index).logicalcpu", &count, &size, nil, 0) == 0, count > 0
            else { continue }
            let key = String(decoding: name.prefix(nameSize - 1).map(UInt8.init(bitPattern:)), as: UTF8.self)
            groups[key, default: 0] += Int(count)
        }
        return Self(
            chip: DashboardReader.chip, system: version, logical: ProcessInfo.processInfo.processorCount,
            performance: groups["Performance"], efficiency: groups["Efficiency"], product: modelName())
    }()
}

struct MachineStatus: Equatable, Sendable {
    var hardware: MachineHardware
    var power: ScenePower?
    var cycles: Int?
    var display: MachineDisplay?
    var load: [Double] = []
    var route: String?
    var processes: ProcessSummary?

    static func current() -> Self {
        let power = SceneSensors.power()
        var loads = [Double](repeating: 0, count: 3)
        if getloadavg(&loads, 3) != 3 || !loads.allSatisfy({ $0.isFinite && $0 >= 0 }) { loads = [] }
        return Self(
            hardware: .current, power: power, cycles: power.percent == nil ? nil : batteryCycles(),
            display: .current(), load: loads, route: primaryRoute())
    }

    private static func primaryRoute() -> String? {
        func device(_ family: String) -> String? {
            let key = "State:/Network/Global/" + family
            let item = SCDynamicStoreCopyValue(nil, key as CFString) as? [String: Any]
            guard let value = item?["PrimaryInterface"] as? String, !value.isEmpty else { return nil }
            return value
        }
        let v4 = device("IPv4")
        let v6 = device("IPv6")
        if let v4, let v6, v4 != v6 { return v4 + " / " + v6 }
        return v4 ?? v6
    }

    private static func batteryCycles() -> Int? {
        let battery = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard battery != 0 else { return nil }
        defer { IOObjectRelease(battery) }
        guard
            let value = IORegistryEntryCreateCFProperty(
                battery, "CycleCount" as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? NSNumber, (0...100_000).contains(value.intValue)
        else { return nil }
        return value.intValue
    }

    func routeLabel(_ point: DashboardPoint?) -> String {
        guard let route else { return "—" }
        if let name = point?.detail.interfaces.keys.first(where: { $0.device == route }) { return name.title }
        return route
    }
}

/// Lives inside the shared worker, never on the UI thread. Full-window observations are discarded
/// when only the small menu remains. No external commands, event taps or permission prompts.
struct MachineSampler: Sendable {
    private var census = ProcessSampler()
    private var last: MachineStatus?
    private var refreshed: Double?

    mutating func capture(into sample: inout DashboardSnapshot, interval: Int, showNames: Bool) -> MachineStatus?
    {
        guard !Task.isCancelled else { return nil }
        sample.detail.graphics = GraphicsReading.current()
        if let refreshed, (0..<2).contains(sample.uptime - refreshed) {
            // During the initial pair, renew process counters for a useful initial CPU delta.
            if sample.uptime - refreshed < 0.8 {
                last?.processes = census.capture(interval: interval, showNames: showNames)
            }
            return last
        }
        var value = MachineStatus.current()
        value.processes = census.capture(interval: max(2, interval), showNames: showNames)
        refreshed = sample.uptime
        last = value
        return value
    }
}
