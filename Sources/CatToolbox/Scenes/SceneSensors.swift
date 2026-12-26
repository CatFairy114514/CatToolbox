import AppKit
import IOKit
import IOKit.ps
import IOKit.pwr_mgt
import Network
import SystemConfiguration

enum SceneSensors {
    static func rootFlag(_ key: String) -> Bool? {
        let root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard root != 0 else { return nil }
        defer { IOObjectRelease(root) }
        return IORegistryEntryCreateCFProperty(root, key as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? Bool
    }

    static func power() -> ScenePower {
        var result = ScenePower(
            lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled,
            globalSleepDisabled: rootFlag("SleepDisabled"))
        guard let data = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
            let source = IOPSGetProvidingPowerSourceType(data)?.takeUnretainedValue() as String?
        else { return result }
        switch source {
        case kIOPSACPowerValue: result.source = .ac
        case kIOPSBatteryPowerValue: result.source = .battery
        default: break
        }
        guard let list = IOPSCopyPowerSourcesList(data)?.takeRetainedValue() as? [AnyObject] else {
            return result
        }
        for item in list {
            guard
                let details = IOPSGetPowerSourceDescription(data, item)?.takeUnretainedValue() as? [String: Any],
                details[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                details[kIOPSIsPresentKey] as? Bool != false
            else { continue }
            if let current = details[kIOPSCurrentCapacityKey] as? Int,
                let maximum = details[kIOPSMaxCapacityKey] as? Int,
                maximum > 0, (0...maximum).contains(current)
            {
                result.percent = Int((Double(current) / Double(maximum) * 100).rounded())
            }
            if details[kIOPSIsChargingKey] as? Bool == true {
                result.charge = .charging
            } else if result.source == .battery {
                result.charge = .discharging
            } else if details[kIOPSIsChargedKey] as? Bool == true {
                result.charge = .full
            } else if details[kIOPSIsChargingKey] as? Bool == false {
                result.charge = .idle
            }
            break
        }
        return result
    }
}

struct SceneNetwork: Equatable, Sendable {
    struct Link: Sendable {
        let device: String
        let kind: NetworkRoute.Kind
        let active: Bool?
        let address: String?
    }

    var outlet = "暂未识别"
    var wired: Bool?
    var address: String?
    var wiredAddress: String?

    static func resolve(primary: String?, links: [Link]) -> Self {
        let route = links.first { $0.device == primary }
        let ethernet = links.filter { $0.kind == .ethernet }
        let active = ethernet.filter { $0.active ?? ($0.address != nil) }
        let wiredAddress = active.first { $0.device == primary }?.address ?? active.compactMap(\.address).first
        // Never present the tunnel endpoint as the Mac's LAN address.
        let primaryAddress = route?.kind == .tunnel ? nil : route?.address
        let wireless = links.first { $0.kind == .wifi && $0.active != false && $0.address != nil }?.address
        return Self(
            outlet: route?.kind.label ?? (primary == nil ? "无默认出口" : "其他接口"),
            wired: !active.isEmpty, address: primaryAddress ?? wireless, wiredAddress: wiredAddress)
    }

    /// Read link state separately from the default route. USB tethering and
    /// tunnels must never be counted as a dock cable. Addresses stay in memory.
    @concurrent static func read() async -> Self {
        guard let interfaces = SCNetworkInterfaceCopyAll() as? [SCNetworkInterface],
            let store = SCDynamicStoreCreate(nil, "Cat · 情景模式" as CFString, nil, nil)
        else { return Self() }
        func state(_ key: String) -> [String: Any]? {
            SCDynamicStoreCopyValue(store, "State:/Network/\(key)" as CFString) as? [String: Any]
        }
        let primary =
            (state("Global/IPv4") ?? [:])["PrimaryInterface"] as? String
            ?? state("Global/IPv6")?["PrimaryInterface"] as? String
        func link(_ device: String, _ kind: NetworkRoute.Kind) -> Link {
            let prefix = "Interface/\(device)/"
            let live = state(prefix + "Link")?["Active"] as? Bool
            let v4 = state(prefix + "IPv4")?["Addresses"] as? [String]
            let v6 = state(prefix + "IPv6")?["Addresses"] as? [String]
            let address =
                v4?.first(where: { !$0.hasPrefix("169.254.") && !$0.hasPrefix("127.") && $0 != "0.0.0.0" })
                ?? v6?.first(where: { !$0.lowercased().hasPrefix("fe80:") && $0 != "::1" })
            return Link(device: device, kind: kind, active: live, address: live == false ? nil : address)
        }
        var links: [Link] = interfaces.compactMap { interface in
            guard let name = SCNetworkInterfaceGetBSDName(interface) as String? else { return nil }
            let kind = NetworkRoute.Kind.identify(
                device: name, type: SCNetworkInterfaceGetInterfaceType(interface) as String?,
                hardware: SCNetworkInterfaceGetLocalizedDisplayName(interface) as String?)
            guard kind == .ethernet || kind == .wifi || name == primary else { return nil }
            return link(name, kind)
        }
        if let primary, !links.contains(where: { $0.device == primary }) {
            links.append(link(primary, .identify(device: primary, type: nil, hardware: nil)))
        }
        return resolve(primary: primary, links: links)
    }
}

enum SceneEvent: Sendable {
    case power, network
    case display(Bool)
    case sleeping(Bool)
    case sessionInactive(Bool)
    case thermal
}

@MainActor protocol SceneListening: AnyObject {
    func start(_ notify: @escaping @MainActor (SceneEvent) -> Void) -> Bool
    func stop()
}

@MainActor final class SceneEvents: SceneListening {
    private var source: CFRunLoopSource?
    private var linkSource: CFRunLoopSource?
    private var linkStore: SCDynamicStore?
    private var monitors = [NWPathMonitor]()
    private var observers = [(NotificationCenter, NSObjectProtocol)]()
    private var notify: (@MainActor (SceneEvent) -> Void)?

    func start(_ notify: @escaping @MainActor (SceneEvent) -> Void) -> Bool {
        stop()
        self.notify = notify
        source = IOPSNotificationCreateRunLoopSource(
            { opaque in
                guard let opaque else { return }
                let owner = Unmanaged<SceneEvents>.fromOpaque(opaque).takeUnretainedValue()
                MainActor.assumeIsolated { owner.notify?(.power) }
            }, Unmanaged.passUnretained(self).toOpaque())?.takeRetainedValue()
        if let source { CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes) }

        // A non-default dock port may lose carrier without changing the default
        // route. Observe carrier and DHCP events separately from path changes.
        var context = SCDynamicStoreContext(
            version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil, release: nil, copyDescription: nil)
        let patterns = ["State:/Network/Interface/[^/]+/(Link|IPv4|IPv6)$"]
        if let store = SCDynamicStoreCreate(
            nil, "Cat · 有线网络" as CFString,
            { _, _, opaque in
                guard let opaque else { return }
                let owner = Unmanaged<SceneEvents>.fromOpaque(opaque).takeUnretainedValue()
                MainActor.assumeIsolated { owner.notify?(.network) }
            }, &context),
            SCDynamicStoreSetNotificationKeys(store, nil, patterns as CFArray),
            let link = SCDynamicStoreCreateRunLoopSource(nil, store, 0)
        {
            linkStore = store
            linkSource = link
            CFRunLoopAddSource(CFRunLoopGetMain(), link, .commonModes)
        }
        monitors = [NWPathMonitor()]
        if linkSource == nil { monitors.append(NWPathMonitor(requiredInterfaceType: .wiredEthernet)) }
        for monitor in monitors {
            monitor.pathUpdateHandler = { [weak self] _ in
                Task { @MainActor in self?.notify?(.network) }
            }
            monitor.start(queue: .global(qos: .utility))
        }
        func observe(_ name: Notification.Name, _ event: SceneEvent, _ center: NotificationCenter) {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.notify?(event) }
            }
            observers.append((center, token))
        }
        let workspace = NSWorkspace.shared.notificationCenter
        observe(NSWorkspace.screensDidSleepNotification, .display(true), workspace)
        observe(NSWorkspace.screensDidWakeNotification, .display(false), workspace)
        observe(NSWorkspace.willSleepNotification, .sleeping(true), workspace)
        observe(NSWorkspace.didWakeNotification, .sleeping(false), workspace)
        observe(NSWorkspace.sessionDidResignActiveNotification, .sessionInactive(true), workspace)
        observe(NSWorkspace.sessionDidBecomeActiveNotification, .sessionInactive(false), workspace)
        observe(.NSProcessInfoPowerStateDidChange, .power, .default)
        observe(ProcessInfo.thermalStateDidChangeNotification, .thermal, .default)
        return source != nil
    }

    func stop() {
        notify = nil
        for source in [source, linkSource].compactMap({ $0 }) {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            CFRunLoopSourceInvalidate(source)
        }
        source = nil
        linkSource = nil
        linkStore = nil
        for monitor in monitors { monitor.cancel() }
        monitors.removeAll()
        for (center, token) in observers { center.removeObserver(token) }
        observers.removeAll()
    }

    isolated deinit { stop() }
}
