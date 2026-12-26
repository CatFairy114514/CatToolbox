import AppKit
import ClipboardCore
import Observation
import ServiceManagement
import SwiftUI
import ToolboxKit
import UUDisplay

@main
struct CatToolboxApplication {
    @MainActor static func main() {
        umask(0o077)
        #if RESOURCE_LAB
            if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--watch-lab" {
                WatchLab.main(CommandLine.arguments[2])
                return
            }
        #endif
        if CommandLine.arguments.dropFirst().first == "--network-lines" {
            LineInventory.printCoverage()
            return
        }
        if CommandLine.arguments.dropFirst().first == "--check-network-service" {
            guard LineServiceClient.verifyBundle() else { exit(1) }
            print("signed network service verified", LineServiceClient.status.rawValue)
            return
        }
        if CommandLine.arguments.dropFirst().first == "--dashboard-check" {
            DashboardReader.printCoverage()
            return
        }
        if CommandLine.arguments.dropFirst().first == "--lid-check" {
            // Probe the notification registration with an inert callback only.
            let driver = SystemLidDriver()
            guard driver.start({ _ in }) else {
                print("lid observer unavailable")
                exit(1)
            }
            print("lid observer ready", driver.snapshot())
            driver.stop()
            return
        }
        if CommandLine.arguments.dropFirst().first == "--uu-display-check" {
            print(UUDisplayMonitor.diagnostic())
            return
        }
        if CommandLine.arguments.dropFirst().first == "--resource-check" {
            ResourceReader.printCoverage()
            return
        }
        if CommandLine.arguments.dropFirst().first == "--status" {
            printStatus()
            return
        }
        let application = NSApplication.shared
        let delegate = AppDelegate()
        application.delegate = delegate
        application.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { application.run() }
    }

    /// A read-only check for local installs. Never print clipboard, account or binding identifiers.
    @MainActor private static func printStatus() {
        let login: String =
            switch SMAppService.mainApp.status {
            case .enabled: "enabled"
            case .notRegistered: "notRegistered"
            case .requiresApproval: "requiresApproval"
            case .notFound: "notFound"
            @unknown default: "unknown"
            }
        let id = Bundle.main.bundleIdentifier ?? "local.fairycat.CatToolbox"
        let count = NSRunningApplication.runningApplications(withBundleIdentifier: id)
            .filter { $0.processIdentifier != getpid() && !$0.isTerminated }.count
        let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
            "Library/Application Support")
        let current = FileManager.default.fileExists(
            atPath: root.appendingPathComponent("UU-Unic/paused-revision").path)
        var data: [String: Any] = [
            "login": login, "runningInstances": count, "hasPauseReceipt": current,
            "networkAccess": LineServiceClient.status.rawValue,
            "version": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
                ?? "development",
        ]
        if CommandLine.arguments.contains("--check-update-idle") {
            let running = NSRunningApplication.runningApplications(withBundleIdentifier: "com.netease.uuremote")
            data["updateIdle"] = RemoteState.updateIdle(uu: running.isEmpty ? .stopped : .running, support: root)
        }
        if let output = try? JSONSerialization.data(withJSONObject: data, options: [.sortedKeys]) {
            print(String(decoding: output, as: UTF8.self))
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private(set) var host: Host!
    private var statusItem: NSStatusItem?
    private var popover: ControlPanelWindow?
    private var lastClosed: TimeInterval = -1
    private var window: NSWindow?
    private var monitor: NSWindow?
    private var previousMonitorFrame: CGRect?
    private var isExiting = false
    private var preparingQuit = false
    private var readyToQuit = false
    private var systemAwaitingReply = false
    private var terminateSignal: DispatchSourceSignal?
    private var lifecycleObservers: [NSObjectProtocol] = []
    private var screenOff: ScreenOff?
    private let instance = AppInstance()
    private let watchAlerts = WatchAlertRouter()
    #if DEBUG
        var captureDirectory: URL?
        func attachPreviewMonitor(_ board: NSWindow?) {
            guard captureDirectory != nil, host.preview, board?.alphaValue ?? 0 == 0 else { return }
            monitor?.delegate = nil
            monitor = board
            monitor?.delegate = self
            updateMonitorFrame()
        }
    #endif

    func applicationDidFinishLaunching(_ notification: Notification) {
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("CatToolbox")
        var directory = root
        var mock: String?
        let dashboard: DashboardModel?
        #if DEBUG
            let launchArgs = CommandLine.arguments
            if let i = launchArgs.firstIndex(of: "--fixture"), i + 1 < launchArgs.count {
                mock = launchArgs[i + 1]
            }
            if let i = launchArgs.firstIndex(of: "--render"), i + 1 < launchArgs.count {
                captureDirectory = URL(fileURLWithPath: launchArgs[i + 1])
                mock = mock ?? "ready"
            }
            // Double-clicking the isolated preview should be useful even if the installed
            // copy is busy. It never claims the production lock or starts the six services.
            let lab = Bundle.main.bundleIdentifier == "local.fairycat.CatToolbox.preview"
            let direct =
                !launchArgs.contains("--fixture") && captureDirectory == nil
                && !launchArgs.contains("--show") && !launchArgs.contains("--quick")
            let verifying = captureDirectory != nil && launchArgs.contains("--check-live-preview")
            dashboard = lab && (direct || verifying) ? DashboardModel() : nil
            if mock != nil || Bundle.main.bundleIdentifier != "local.fairycat.CatToolbox" {
                mock = mock ?? "ready"
                directory = FileManager.default.temporaryDirectory.appendingPathComponent(
                    "catbox-preview-" + UUID().uuidString)
            }
        #else
            dashboard = nil
        #endif
        if mock == nil {
            guard instance.claim(directory: root) else {
                NSApp.terminate(nil)
                return
            }
        }
        host = Host(directory: directory, mock: mock, dashboard: dashboard)
        if host.previewingSystem { host.setProcessPrivacy(true) }
        host.show = { [weak self] page in self?.openWindow(page) }
        host.shouldQuit = { [weak self] in self?.requestQuit() }
        host.openMonitor = { [weak self] in self?.openDesktopMonitor() }
        host.resizeMonitor = { [weak self] in self?.toggleDesktopFrame() }
        host.didChangeAppearance = { [weak self] in self?.applyAppearance() }
        host.didChangeLayout = { [weak self] in self?.popover?.requestMeasure() }
        if !host.preview {
            let scenes = host.registry.module(SceneTool.info.id) as? SceneTool
            watchAlerts.openScenes = { [weak scenes] in scenes?.context.openDetails() }
            screenOff = ScreenOff(awake: host.registry.module(AwakeTool.info.id) as? AwakeTool) {
                [weak self, weak scenes] message in
                guard let host = self?.host else { return }
                scenes?.displayFeedback(message)
                host.screenOffProblem = message
                if let message { host.journal.append(title: "一键熄屏", message: message, kind: .warning) }
            }
            host.turnOffDisplay = { [weak self, weak scenes] in
                guard let self, !self.isExiting, !self.preparingQuit else { return }
                // A second indefinite hold would defeat the scene's battery deadline.
                self.screenOff?.request(keepAwake: scenes?.isEnabled != true)
            }
            if let watch = host.registry.module(ResourceWatchTool.info.id) as? ResourceWatchTool {
                watchAlerts.open = { [weak watch] route in watch?.show(route) }
            }
            watchAlerts.install()
        }
        applyAppearance()
        makeAppMenu()
        host.start()
        #if DEBUG
            if let folder = captureDirectory {
                Task { @MainActor [self] in
                    do {
                        try await Capture.draw(
                            host: host, folder: folder, checkLayout: launchArgs.contains("--check-layout"))
                    } catch {
                        FileHandle.standardError.write(Data("Render failed: \(error)\n".utf8))
                        exit(3)
                    }
                    try? FileManager.default.removeItem(at: directory)
                    exit(0)
                }
                return
            }
            if host.previewingSystem {
                NSApp.setActivationPolicy(.regular)
                trackLifecycle()
                openPreview()
                return
            }
        #endif
        makeStatusItem()
        trackLifecycle()
        #if DEBUG
            if launchArgs.contains("--show") {
                openWindow(launchArgs.contains("--settings") ? .settings : nil)
            } else if launchArgs.contains("--quick") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in self?.showPopover() }
            }
        #endif
    }
    private func trackLifecycle() {
        // Give local updates the same cleanup behavior as Quit in the menu.
        signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler { [weak self] in self?.beginQuit() }
        source.resume()
        terminateSignal = source
        let center = NSWorkspace.shared.notificationCenter
        let pauses: [(Notification.Name, DashboardModel.Suspension, Bool)] = [
            (NSWorkspace.willSleepNotification, .sleep, true),
            (NSWorkspace.didWakeNotification, .sleep, false),
            (NSWorkspace.screensDidSleepNotification, .display, true),
            (NSWorkspace.screensDidWakeNotification, .display, false),
            (NSWorkspace.sessionDidResignActiveNotification, .session, true),
            (NSWorkspace.sessionDidBecomeActiveNotification, .session, false),
        ]
        for (name, reason, suspended) in pauses {
            lifecycleObservers.append(
                center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    Task { @MainActor in
                        if reason == .display {
                            self?.screenOff?.displayChanged(asleep: suspended)
                        } else if suspended {
                            self?.screenOff?.stop()
                        }
                        self?.host.dashboard.suspend(reason, suspended)
                        if suspended {
                            self?.popover?.close()
                            (self?.host.registry.module("campus") as? CampusTool)?.banner.dismiss()
                        }
                        if suspended && reason == .session,
                            let tool = self?.host.registry.module(NetworkTool.info.id) as? NetworkTool
                        {
                            await tool.lines.clearAuthorization()
                        }
                    }
                })
        }
        for (note, reason) in [
            (NSWorkspace.didWakeNotification, RefreshReason.wake),
            (NSWorkspace.sessionDidBecomeActiveNotification, .wake),
        ] {
            lifecycleObservers.append(
                center.addObserver(forName: note, object: nil, queue: .main) { [weak self] _ in
                    Task { @MainActor in self?.host.registry.refresh(reason) }
                })
        }
        for note in [
            NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification,
        ] {
            lifecycleObservers.append(
                center.addObserver(forName: note, object: nil, queue: .main) { [weak self] info in
                    guard let app = info.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                        let bundle = app.bundleIdentifier
                    else { return }
                    Task { @MainActor in self?.host.registry.applicationChanged(bundle) }
                })
        }
    }

    private func applyAppearance() {
        NSApp.appearance = host.preferences.theme.appearance
        window?.appearance = NSApp.appearance
        monitor?.appearance = NSApp.appearance
        popover?.appearance = NSApp.appearance
    }

    private func makeAppMenu() {
        let menu = NSMenu()
        let main = NSMenuItem()
        menu.addItem(main)
        let app = NSMenu()
        app.addItem(withTitle: "设置…", action: #selector(showSettings), keyEquivalent: ",").target = self
        app.addItem(.separator())
        app.addItem(
            withTitle: "退出 \(Host.name)", action: #selector(requestQuit), keyEquivalent: "q"
        ).target = self
        main.submenu = app
        let edit = NSMenuItem()
        menu.addItem(edit)
        let edits = NSMenu(title: "编辑")
        for (title, action, key) in [
            ("撤销", "undo:", "z"), ("剪切", "cut:", "x"), ("复制", "copy:", "c"),
            ("粘贴", "paste:", "v"), ("全选", "selectAll:", "a"),
        ] {
            edits.addItem(withTitle: title, action: NSSelectorFromString(action), keyEquivalent: key)
        }
        edits.addItem(.separator())
        edits.addItem(withTitle: "搜索设置", action: #selector(findSettings), keyEquivalent: "f").target = self
        edit.submenu = edits
        let windows = NSMenuItem()
        menu.addItem(windows)
        let windowMenu = NSMenu(title: "窗口")
        windowMenu.addItem(withTitle: "打开工具箱", action: #selector(showMain), keyEquivalent: "1").target = self
        windowMenu.addItem(withTitle: "活动记录", action: #selector(showActivity), keyEquivalent: "2").target = self
        windowMenu.addItem(withTitle: "独立监控窗口", action: #selector(showMonitor), keyEquivalent: "3").target = self
        windowMenu.addItem(.separator())
        windowMenu.addItem(withTitle: "后退", action: #selector(back), keyEquivalent: "[").target = self
        windowMenu.addItem(withTitle: "前进", action: #selector(forward), keyEquivalent: "]").target = self
        let sidebarItem = windowMenu.addItem(
            withTitle: "切换侧边栏", action: #selector(NSSplitViewController.toggleSidebar(_:)), keyEquivalent: "s")
        sidebarItem.keyEquivalentModifierMask = [.command, .control]
        windowMenu.addItem(.separator())
        windowMenu.addItem(withTitle: "关闭", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowMenu.addItem(
            withTitle: "最小化", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windows.submenu = windowMenu
        NSApp.mainMenu = menu
    }

    private func makeStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.autosaveName = "CatToolbox"
        statusItem = item
        guard let button = item.button else { return }
        button.image = CatMark.statusImage()
        button.imagePosition = .imageOnly
        button.setAccessibilityLabel(Host.name)
        button.toolTip = Host.name
        button.target = self
        button.action = #selector(statusClick(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        (host.registry.module("campus") as? CampusTool)?.banner.attach(to: button, host: host)
        observeStatus()
    }

    private func observeStatus() {
        guard !isExiting, let button = statusItem?.button else { return }
        let text = withObservationTracking {
            host.registry.quickModules.map { $0.descriptor.name + " · " + $0.summary.label }
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeStatus() }
        }
        let updated = ([Host.name] + text).joined(separator: "\n")
        if button.toolTip != updated { button.toolTip = updated }
    }

    @objc private func statusClick(_ sender: NSStatusBarButton) {
        (host.registry.module("campus") as? CampusTool)?.banner.dismiss()
        let e = NSApp.currentEvent
        if e?.type == .rightMouseUp || e?.modifierFlags.contains(.control) == true {
            popover?.close()
            let menu = NSMenu(title: Host.name)
            menu.addItem(withTitle: "打开工具箱", action: #selector(showMain), keyEquivalent: "1").target = self
            menu.addItem(withTitle: "活动记录", action: #selector(showActivity), keyEquivalent: "2").target = self
            menu.addItem(withTitle: "独立监控窗口", action: #selector(showMonitor), keyEquivalent: "3").target = self
            menu.addItem(withTitle: "设置…", action: #selector(showSettings), keyEquivalent: ",").target = self
            menu.addItem(.separator())
            menu.addItem(
                withTitle: "退出 \(Host.name)", action: #selector(requestQuit), keyEquivalent: "q"
            ).target = self
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 3), in: sender)
            return
        }
        if popover?.isVisible == true {
            popover?.close()
        } else if ProcessInfo.processInfo.systemUptime - lastClosed > 0.16 {
            showPopover()
        }
    }

    private func showPopover() {
        guard let button = statusItem?.button, button.window != nil, statusItem?.isVisible == true else {
            openWindow(nil)
            return
        }
        if popover?.isVisible == true { return }
        guard let window = button.window, let screen = window.screen else { return }
        let anchor = window.convertToScreen(button.convert(button.bounds, to: nil))
        host.popoverVisible = true
        let panel = ControlPanelWindow(host: host, anchor: anchor, visible: screen.visibleFrame)
        popover = panel
        panel.didDismiss = { [weak self, weak panel] in
            guard let self, let panel, self.popover === panel else { return }
            self.host.popoverVisible = false
            self.statusItem?.button?.highlight(false)
            self.lastClosed = ProcessInfo.processInfo.systemUptime
            self.popover = nil
        }
        panel.present(
            animated: host.preferences.animate && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        button.highlight(true)
    }
    static func makePanel(host: Host, available: CGFloat) -> NSViewController {
        // NSHostingView otherwise centers the new, taller content in the old
        // frame for a layout pass. Only the panel owns its top-anchored size.
        let panel = QuickPanel(host: host, availableHeight: available)
            #if DEBUG
                .environment(\.panelTestID, host.buildingPanelID)
            #endif
            .frame(minHeight: 0, maxHeight: .infinity, alignment: .top)
        let content = NSHostingController(rootView: panel)
        content.sizingOptions = [.preferredContentSize]
        return content
    }
    func applicationDidChangeScreenParameters(_ notification: Notification) {
        popover?.close()
        if let monitor, let screen = monitor.screen ?? NSScreen.main, !monitor.styleMask.contains(.fullScreen) {
            let safe = screen.visibleFrame
            let newFrame =
                host.monitorFillsDesktop ? safe : MonitorWindow.restoredFrame(monitor.frame, inside: safe)
            if monitor.frame != newFrame { monitor.setFrame(newFrame, display: true) }
            updateMonitorFrame()
        }
    }
    @objc private func back() { if window?.isKeyWindow == true { host.goBack() } }
    @objc private func forward() { if window?.isKeyWindow == true { host.goForward() } }
    @objc private func showMonitor() { host.openMonitor() }
    @objc private func findSettings() {
        if window?.isKeyWindow != true { openWindow(host.destination) }
        (window?.contentViewController as? ToolboxController)?.search()
    }
    @objc private func showMain() {
        host.showOverview()
        openWindow(.dashboard)
    }
    @objc private func showSettings() { openWindow(.settings) }
    @objc private func showActivity() { openWindow(.activity) }
    private func openWindow(_ destination: Destination?) {
        if let destination { host.destination = destination } else { host.showOverview() }
        let w: NSWindow
        if let existing = window {
            w = existing
        } else {
            w = Self.makeWindow(host: host)
            window = w
            w.delegate = self
            w.center()
            if !host.preview { w.setFrameAutosaveName("CatToolbox.Main") }
        }
        if w.isMiniaturized { w.deminiaturize(nil) }
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
        host.windowVisible = w.occlusionState.contains(.visible) && !w.isMiniaturized
        popover?.close()
    }
    static func makeWindow(host: Host, staticPreview: Bool = false) -> NSWindow {
        let w = NSWindow(
            contentRect: NSRect(origin: .zero, size: ToolMetrics.mainSize),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false)
        w.title = Host.name
        w.titleVisibility = .hidden
        w.titlebarAppearsTransparent = true
        w.isReleasedWhenClosed = false
        w.isMovableByWindowBackground = true
        w.backgroundColor = .windowBackgroundColor
        w.hasShadow = true
        w.animationBehavior = .documentWindow
        w.contentMinSize = ToolMetrics.minimumSize
        w.collectionBehavior = [.moveToActiveSpace, .fullScreenPrimary]
        let controller = ToolboxController(host: host, staticPreview: staticPreview)
        let originalFrame = w.frame
        w.contentViewController = controller
        controller.configure(w)
        w.setFrame(originalFrame, display: false)
        return w
    }
    private func openDesktopMonitor() {
        guard !isExiting, !preparingQuit else { return }
        let board: NSWindow
        if let monitor {
            board = monitor
        } else {
            board = MonitorWindow.make(host: host)
            monitor = board
            board.delegate = self
            if let screen = window?.screen ?? NSScreen.main {
                let available = screen.visibleFrame
                board.setFrame(available, display: false)
            }
            if !host.preview { board.setFrameAutosaveName("CatToolbox.Monitor") }
        }
        if board.isMiniaturized { board.deminiaturize(nil) }
        NSApp.activate(ignoringOtherApps: true)
        board.makeKeyAndOrderFront(nil)
        host.monitorVisible = board.occlusionState.contains(.visible) && !board.isMiniaturized
        updateMonitorFrame()
        popover?.close()
    }

    private func updateMonitorFrame() {
        guard let monitor, let screen = monitor.screen else { return }
        host.monitorFullScreen = monitor.styleMask.contains(.fullScreen)
        host.monitorFillsDesktop = MonitorWindow.fills(monitor.frame, available: screen.visibleFrame)
    }

    private func toggleDesktopFrame() {
        guard let monitor, let screen = monitor.screen else { return }
        if monitor.styleMask.contains(.fullScreen) {
            monitor.toggleFullScreen(nil)
            return
        }
        let available = screen.visibleFrame
        if MonitorWindow.fills(monitor.frame, available: available) {
            monitor.setFrame(MonitorWindow.restoredFrame(previousMonitorFrame, inside: available), display: true)
        } else {
            previousMonitorFrame = monitor.frame
            monitor.setFrame(available, display: true)
        }
        updateMonitorFrame()
    }

    func windowDidResize(_ notification: Notification) { updateMonitorFrame() }
    func windowDidMove(_ notification: Notification) { updateMonitorFrame() }
    func windowDidEnterFullScreen(_ notification: Notification) { updateMonitorFrame() }
    func windowDidExitFullScreen(_ notification: Notification) { updateMonitorFrame() }
    func windowDidChangeOcclusionState(_ notification: Notification) {
        guard let changed = notification.object as? NSWindow else { return }
        let shown =
            changed.isVisible && changed.occlusionState.contains(.visible) && !changed.isMiniaturized
            && !isExiting
        if changed === window { host.windowVisible = shown }
        if changed === monitor { host.monitorVisible = shown }
    }
    func windowDidMiniaturize(_ notification: Notification) { conceal(notification) }
    func windowDidDeminiaturize(_ notification: Notification) { windowDidChangeOcclusionState(notification) }
    func windowWillClose(_ notification: Notification) { conceal(notification) }
    private func conceal(_ notification: Notification) {
        guard let changed = notification.object as? NSWindow else { return }
        if changed === window { host.windowVisible = false }
        if changed === monitor { host.monitorVisible = false }
    }
    func windowDidBecomeKey(_ notification: Notification) {
        guard let changed = notification.object as? NSWindow, changed === window else { return }
        host.login.refresh()
        host.refreshPresentation()
    }
    /// A dedicated UI sample can start in the simulated panes. Only the isolated
    /// preview bundle can opt in and its independent monitor remains available.
    private func openPreview() {
        #if DEBUG
            if host.previewingSystem, Bundle.main.bundleIdentifier == "local.fairycat.CatToolbox.preview",
                Bundle.main.object(forInfoDictionaryKey: "CatPreviewSettingsFirst") as? Bool == true
            {
                openWindow(window == nil ? .tool(AwakeTool.info.id) : host.destination)
                return
            }
        #endif
        openDesktopMonitor()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard host != nil else { return true }
        if host.previewingSystem {
            openPreview()
        } else if window?.isVisible == true {
            openWindow(host.destination)
        } else {
            showPopover()
        }
        return true
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        host?.previewingSystem == true
    }
    /// Give a user-initiated restore time for Touch ID or an administrator prompt.
    /// Shutdown, logout and SIGTERM always take the bounded path below, even during a prompt.
    @objc private func requestQuit() {
        guard !isExiting, !preparingQuit, let host else { return }
        guard let scene = host.registry.module(SceneTool.info.id) as? SceneTool,
            scene.needsInteractiveQuit
        else { return beginQuit() }
        preparingQuit = true
        popover?.close()
        Task { @MainActor in
            await scene.restoreBeforeUserQuit()
            preparingQuit = false
            beginQuit()
        }
    }

    /// AppKit can spin a nested modal loop inside terminate(). Starting that loop from
    /// a main-queue callback would prevent an asynchronous module's cleanup from running.
    /// For our own menu actions and signals, clean up first and then terminate synchronously.
    private func beginQuit() {
        guard !isExiting, let host else { return }
        isExiting = true
        screenOff?.stop(quitting: true)
        screenOff = nil
        host.windowVisible = false
        host.monitorVisible = false
        popover?.close()
        host.popoverVisible = false
        for token in lifecycleObservers { NSWorkspace.shared.notificationCenter.removeObserver(token) }
        lifecycleObservers = []
        let deadline = Timer(
            timeInterval: 8, target: self, selector: #selector(finishQuit), userInfo: nil, repeats: false)
        RunLoop.main.add(deadline, forMode: .common)
        RunLoop.main.add(deadline, forMode: .modalPanel)
        Task { @MainActor in
            await host.registry.stop()
            finishQuit()
        }
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard host != nil, !readyToQuit else { return .terminateNow }
        systemAwaitingReply = true
        beginQuit()
        return .terminateLater
    }
    @objc private func finishQuit() {
        guard !readyToQuit else { return }
        readyToQuit = true
        if systemAwaitingReply {
            NSApp.reply(toApplicationShouldTerminate: true)
        } else {
            NSApp.terminate(nil)
        }
    }
    func applicationWillTerminate(_ notification: Notification) {
        if let item = statusItem { NSStatusBar.system.removeStatusItem(item) }
        if let host, host.preview { try? FileManager.default.removeItem(at: host.directory) }
    }
}

private final class AppInstance {
    private var fd: Int32 = -1
    func claim(directory: URL) -> Bool {
        do {
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        } catch { return false }
        fd = open(directory.appendingPathComponent("instance.lock").path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        return fd >= 0 && flock(fd, LOCK_EX | LOCK_NB) == 0
    }
    deinit { if fd >= 0 { close(fd) } }
}
