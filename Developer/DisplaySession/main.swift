import AppKit
import UUDisplay

// Optional, session-only companion for a busy 1.8.0. No ToolRegistry, login
// item, clipboard lock, preferences, installer or network service is started.
@MainActor
final class DisplaySession: NSObject, NSApplicationDelegate {
    static let identifier = "local.fairycat.CatToolbox.DisplaySession"
    private let host: NSRunningApplication
    private var monitor: UUDisplayMonitor?
    private var exitSource: DispatchSourceProcess?
    private var item: NSStatusItem?
    private let status = NSMenuItem(title: "正在检查", action: nil, keyEquivalent: "")

    init?(pid: pid_t) {
        let url = URL(fileURLWithPath: "/Applications/Cat的工具箱.app", isDirectory: true)
        guard Bundle.main.bundleIdentifier == Self.identifier,
            let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated,
            app.bundleIdentifier == "local.fairycat.CatToolbox", app.bundleURL == url,
            Bundle(url: url)?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String == "1.8.0"
        else { return nil }
        host = app
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard !host.isTerminated,
            NSRunningApplication.runningApplications(withBundleIdentifier: Self.identifier)
                .allSatisfy({ $0.processIdentifier == getpid() || $0.isTerminated })
        else {
            NSApp.terminate(nil)
            return
        }
        exitSource = watchExit(host.processIdentifier) { NSApp.terminate(nil) }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        self.item = item
        item.button?.image = NSImage(
            systemSymbolName: "rectangle.on.rectangle", accessibilityDescription: "UU 临时镜像")
        let menu = NSMenu()
        menu.addItem(withTitle: "UU 临时镜像", action: nil, keyEquivalent: "")
        menu.addItem(status)
        menu.addItem(withTitle: "随本次工具箱退出", action: nil, keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "结束临时镜像管理", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
            .target = NSApp
        item.menu = menu
        let monitor = UUDisplayMonitor { [weak self] in
            guard let self, !self.host.isTerminated else { return false }
            return true
        }
        self.monitor = monitor
        monitor.start { [weak self] state in
            self?.status.title = state.text
            self?.item?.button?.toolTip = "UU 临时镜像 · " + state.text
            if self?.host.isTerminated == true { NSApp.terminate(nil) }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        monitor?.stop()
        exitSource?.cancel()
        if let item { NSStatusBar.system.removeStatusItem(item) }
    }
}

@MainActor
func watchExit(_ pid: pid_t, finish: @escaping @MainActor @Sendable () -> Void) -> DispatchSourceProcess {
    let source = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .main)
    source.setEventHandler { MainActor.assumeIsolated { finish() } }
    source.resume()
    return source
}

let args = CommandLine.arguments
if args.count == 3, args[1] == "--follow", let pid = pid_t(args[2]), pid > 1 {
    let application = NSApplication.shared
    guard let session = DisplaySession(pid: pid) else { exit(75) }
    application.setActivationPolicy(.accessory)
    application.delegate = session
    withExtendedLifetime(session) { application.run() }
} else if args.dropFirst() == ["--check-lifetime"] {
    // Exercise the same exit handler with a disposable process, without
    // opening a menu, starting a monitor or touching any display.
    let child = Process()
    child.executableURL = URL(fileURLWithPath: "/bin/sleep")
    child.arguments = ["0.5"]
    try child.run()
    let source = watchExit(child.processIdentifier) {
        print("companion lifetime OK")
        exit(0)
    }
    withExtendedLifetime(source) { RunLoop.main.run(until: .now.addingTimeInterval(4)) }
    exit(1)
} else {
    print(UUDisplayMonitor.diagnostic())
}
