import AppKit
import CoreLocation
import CoreWLAN
import Network
import SystemConfiguration.CaptiveNetwork

@MainActor
final class CampusMonitor: NSObject, CLLocationManagerDelegate, CWEventDelegate {
    enum Event { case access, network, sleep, assistant }
    var change: (Event) -> Void = { _ in }
    private var path: NWPathMonitor?
    private var defaultPath: NWPathMonitor?
    private var observers: [NSObjectProtocol] = []
    private var location: CLLocationManager?
    private var client: CWWiFiClient?
    private(set) var registered = false
    private(set) var interface: NWInterface?

    var authorized: Bool {
        switch location?.authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse: true
        default: false
        }
    }

    func prepare() {
        guard location == nil else { return }
        let manager = CLLocationManager()
        location = manager
        manager.delegate = self
    }

    /// Called exclusively from foreground setup. No coordinates are requested.
    func askForAccess() {
        prepare()
        switch location?.authorizationStatus {
        case .notDetermined: location?.requestWhenInUseAuthorization()
        case .denied, .restricted:
            if let url = URL(
                string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices")
            {
                NSWorkspace.shared.open(url)
            }
        default: change(.access)
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor [weak self] in self?.change(.access) }
    }

    func start() {
        guard path == nil, authorized else { return }
        let monitor = NWPathMonitor(requiredInterfaceType: .wifi)
        path = monitor
        monitor.pathUpdateHandler = { [weak self, weak monitor] value in
            let device = value.availableInterfaces.first { $0.type == .wifi }
            Task { @MainActor [weak self, weak monitor] in
                guard let self, let monitor, self.path === monitor else { return }
                self.interface = device
                self.change(.network)
            }
        }
        monitor.start(queue: DispatchQueue(label: "local.fairycat.CatToolbox.campus.path", qos: .utility))
        // A wired/tunnel change can leave the Wi-Fi path and DHCP lease intact.
        let route = NWPathMonitor()
        defaultPath = route
        route.pathUpdateHandler = { [weak self, weak route] _ in
            Task { @MainActor in
                guard let self, let route, self.defaultPath === route else { return }
                self.change(.network)
            }
        }
        route.start(queue: DispatchQueue(label: "local.fairycat.CatToolbox.campus.route", qos: .utility))
        let radio = CWWiFiClient.shared()
        radio.delegate = self
        client = radio
        for event in [CWEventType.ssidDidChange, .linkDidChange, .powerDidChange] {
            try? radio.startMonitoringEvent(with: event)
        }
        let center = NSWorkspace.shared.notificationCenter
        for event in [NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            observers.append(
                center.addObserver(forName: event, object: nil, queue: .main) { [weak self] _ in
                    Task { @MainActor in self?.change(.sleep) }
                })
        }
        for event in [
            NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didActivateApplicationNotification,
        ] {
            observers.append(
                center.addObserver(forName: event, object: nil, queue: .main) { [weak self] note in
                    guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                        app.bundleIdentifier == "com.apple.CaptiveNetworkAssistant"
                    else { return }
                    Task { @MainActor in self?.change(.assistant) }
                })
        }
    }

    nonisolated func ssidDidChangeForWiFiInterface(withName interfaceName: String) { notify() }
    nonisolated func linkDidChangeForWiFiInterface(withName interfaceName: String) { notify() }
    nonisolated func powerStateDidChangeForWiFiInterface(withName interfaceName: String) { notify() }

    private nonisolated func notify() {
        Task { @MainActor [weak self] in self?.change(.network) }
    }

    // Apple treats this as an advisory registration, valid only for this process.
    @discardableResult func setQuiet(_ value: Bool) -> Bool {
        guard value != registered else { return true }
        let names = value ? CampusLink.names : []
        if CNSetSupportedSSIDs(names as CFArray) {
            registered = value
            return true
        }
        return false
    }

    func markOnline(_ link: CampusLink) {
        guard registered, link == CampusLink.current() else { return }
        _ = CNMarkPortalOnline(link.name as CFString)
    }

    /// A late-starting assistant can win the launch race even with registration.
    /// Only hide the system application during a verified campus connection.
    func hideAssistant(on link: CampusLink) {
        guard link == CampusLink.current() else { return }
        for app in NSRunningApplication.runningApplications(
            withBundleIdentifier: "com.apple.CaptiveNetworkAssistant")
        where app.bundleURL?.path == "/System/Library/CoreServices/Captive Network Assistant.app"
            && !app.isHidden && !app.isTerminated
        {
            _ = app.hide()
        }
    }

    func stop() {
        setQuiet(false)
        path?.cancel()
        path = nil
        defaultPath?.cancel()
        defaultPath = nil
        interface = nil
        if let client {
            for event in [CWEventType.ssidDidChange, .linkDidChange, .powerDidChange] {
                try? client.stopMonitoringEvent(with: event)
            }
            client.delegate = nil
        }
        client = nil
        for observer in observers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        observers.removeAll()
    }
}
