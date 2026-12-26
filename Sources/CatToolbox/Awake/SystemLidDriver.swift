import AppKit
import ClipboardCore
import IOKit
import IOKit.ps
import IOKit.pwr_mgt

/// No polling. Both IOKit callbacks are delivered on the main run loop and are
/// removed before the context can be released. The display command has no
/// per-monitor selector, so a second online display always vetoes it.
@MainActor
final class SystemLidDriver: LidDriver {
    private var root: io_service_t = 0
    private var token: io_object_t = 0
    private var port: IONotificationPortRef?
    private var powerSource: CFRunLoopSource?
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var event: (@MainActor (LidEvent) -> Void)?
    private var sleeping = false
    private var inactive = false

    func start(_ event: @escaping @MainActor (LidEvent) -> Void) -> Bool {
        guard self.event == nil else { return false }
        root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard root != 0, bit(kAppleClamshellStateKey) != nil,
            let port = IONotificationPortCreate(kIOMainPortDefault)
        else {
            stop()
            return false
        }
        self.port = port
        let context = Unmanaged.passUnretained(self).toOpaque()
        let result = IOServiceAddInterestNotification(
            port, root, kIOGeneralInterest,
            { opaque, _, message, argument in
                // kIOPMMessageClamshellStateChange in IOPM.h is a C macro
                // (iokit_family_msg(sub_iokit_powermanagement, 0x100)).
                guard message == 0xe003_4100, let opaque else { return }
                let driver = Unmanaged<SystemLidDriver>.fromOpaque(opaque).takeUnretainedValue()
                let closed = UInt(bitPattern: argument) & UInt(kClamshellStateBit) != 0
                MainActor.assumeIsolated { driver.event?(.lid(closed)) }
            }, context, &token)
        guard result == kIOReturnSuccess,
            let source = IONotificationPortGetRunLoopSource(port)?.takeUnretainedValue(),
            let power = IOPSNotificationCreateRunLoopSource(
                { opaque in
                    guard let opaque else { return }
                    let driver = Unmanaged<SystemLidDriver>.fromOpaque(opaque).takeUnretainedValue()
                    MainActor.assumeIsolated { driver.event?(.power) }
                }, context
            )?.takeRetainedValue()
        else {
            stop()
            return false
        }
        self.event = event
        powerSource = power
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CFRunLoopAddSource(CFRunLoopGetMain(), power, .commonModes)
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [
            NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification,
            NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.sessionDidBecomeActiveNotification,
            NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification,
            NSApplication.didChangeScreenParametersNotification,
        ] {
            let center =
                name == NSApplication.didChangeScreenParametersNotification
                ? NotificationCenter.default : workspace
            let observer = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.changed(name) }
            }
            observers.append((center, observer))
        }
        return true
    }

    private func changed(_ name: Notification.Name) {
        switch name {
        case NSWorkspace.willSleepNotification: sleeping = true
        case NSWorkspace.didWakeNotification: sleeping = false
        case NSWorkspace.sessionDidResignActiveNotification: inactive = true
        case NSWorkspace.sessionDidBecomeActiveNotification: inactive = false
        case NSWorkspace.screensDidSleepNotification:
            event?(.displaySlept)
            return
        default:
            event?(.display)
            return
        }
        event?(sleeping || inactive ? .suspend : .resume)
    }

    func stop() {
        event = nil
        for (center, observer) in observers { center.removeObserver(observer) }
        observers.removeAll()
        if let powerSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), powerSource, .commonModes)
            CFRunLoopSourceInvalidate(powerSource)
        }
        powerSource = nil
        if token != 0 { IOObjectRelease(token) }
        token = 0
        if let port { IONotificationPortDestroy(port) }
        port = nil
        if root != 0 { IOObjectRelease(root) }
        root = 0
        sleeping = false
        inactive = false
    }

    isolated deinit { stop() }

    private func bit(_ key: String) -> Bool? {
        guard root != 0 else { return nil }
        return IORegistryEntryCreateCFProperty(root, key as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? Bool
    }

    private var onAC: Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
            let source = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue()
        else { return false }
        return source as String == kIOPSACPowerValue
    }

    func snapshot() -> LidSnapshot {
        var displays = [CGDirectDisplayID](repeating: 0, count: 2)
        var count: UInt32 = 0
        let internalOnly =
            CGGetOnlineDisplayList(2, &displays, &count) == .success && count == 1
            && CGDisplayIsBuiltin(displays[0]) != 0
        return LidSnapshot(
            closed: bit(kAppleClamshellStateKey), ac: onAC, sleepDisabled: bit("SleepDisabled") == true,
            onlyInternal: internalOnly, displayAsleep: internalOnly ? CGDisplayIsAsleep(displays[0]) != 0 : nil)
    }

    private var uuRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: "com.netease.uuremote").isEmpty
    }

    func remoteIdle() async -> Bool {
        let running = uuRunning
        let idle = await RemoteState.safeToDim(uu: running ? .running : .stopped)
        return idle && running == uuRunning
    }

    func requestDisplaySleep() -> Bool {
        guard snapshot().ready, !sleeping, !inactive else { return false }
        return DisplaySleepRequest.send()
    }
}

/// One fixed command for manual, lid and scene requests. Each automatic
/// controller checks its own AC, lid and remote-control policy first.
enum DisplaySleepRequest {
    static func makeCommand() -> Process {
        let command = Process()
        command.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        command.arguments = ["displaysleepnow"]
        command.standardOutput = FileHandle.nullDevice
        command.standardError = FileHandle.nullDevice
        return command
    }

    static func send() -> Bool {
        let command = makeCommand()
        do { try command.run() } catch { return false }
        // pmset may exit successfully even when the request is rejected.
        // Callers confirm via Core Graphics or a display event.
        return true
    }
}
