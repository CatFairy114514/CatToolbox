import AppKit
import ClipboardCore
import Observation
import ServiceManagement
import SwiftUI
import ToolboxKit

@main
struct CatToolboxApplication {
    @MainActor static func main() {
        umask(0o077)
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
        let data: [String: Any] = [
            "login": login, "runningInstances": count, "hasPauseReceipt": current,
            "version": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
                ?? "development",
        ]
        if let output = try? JSONSerialization.data(withJSONObject: data, options: [.sortedKeys]) {
            print(String(decoding: output, as: UTF8.self))
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSPopoverDelegate {
    private(set) var host: Host!
    private var statusItem: NSStatusItem?
    private var popover: NSPopover?
    private var lastClosed: TimeInterval = -1
    private var window: NSWindow?
    private var isExiting = false
    private var readyToQuit = false
    private var systemAwaitingReply = false
    private var terminateSignal: DispatchSourceSignal?
    private var lifecycleObservers: [NSObjectProtocol] = []
    private let instance = AppInstance()
    #if DEBUG
        var captureDirectory: URL?
    #endif

    func applicationDidFinishLaunching(_ notification: Notification) {
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("CatToolbox")
        var directory = root
        var mock: String?
        #if DEBUG
            let launchArgs = CommandLine.arguments
            if let i = launchArgs.firstIndex(of: "--fixture"), i + 1 < launchArgs.count {
                mock = launchArgs[i + 1]
            }
            if let i = launchArgs.firstIndex(of: "--render"), i + 1 < launchArgs.count {
                captureDirectory = URL(fileURLWithPath: launchArgs[i + 1])
                mock = mock ?? "ready"
            }
            if mock != nil || Bundle.main.bundleIdentifier != "local.fairycat.CatToolbox" {
                mock = mock ?? "ready"
                directory = FileManager.default.temporaryDirectory.appendingPathComponent(
                    "catbox-preview-" + UUID().uuidString)
            }
        #endif
        if mock == nil {
            guard instance.claim(directory: root) else {
                NSApp.terminate(nil)
                return
            }
        }
        host = Host(directory: directory, mock: mock)
        host.show = { [weak self] page in self?.openWindow(page) }
        host.shouldQuit = { [weak self] in self?.requestQuit() }
        host.didChangeAppearance = { [weak self] in self?.applyAppearance() }
        host.didChangeLayout = { [weak self] in self?.measurePopover() }
        applyAppearance()
        makeAppMenu()
        host.start()
        #if DEBUG
            if let folder = captureDirectory {
                DispatchQueue.main.async { [self] in
                    do {
                        try Capture.draw(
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
        source.setEventHandler { [weak self] in self?.requestQuit() }
        source.resume()
        terminateSignal = source
        let center = NSWorkspace.shared.notificationCenter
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
        popover?.appearance = NSApp.appearance
        popover?.animates = host.preferences.animate && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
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
        edit.submenu = edits
        let windows = NSMenuItem()
        menu.addItem(windows)
        let windowMenu = NSMenu(title: "窗口")
        windowMenu.addItem(withTitle: "打开工具箱", action: #selector(showMain), keyEquivalent: "1").target = self
        windowMenu.addItem(withTitle: "活动记录", action: #selector(showActivity), keyEquivalent: "2").target = self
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
            popover?.performClose(nil)
            let menu = NSMenu(title: Host.name)
            menu.addItem(withTitle: "打开工具箱", action: #selector(showMain), keyEquivalent: "1").target = self
            menu.addItem(withTitle: "活动记录", action: #selector(showActivity), keyEquivalent: "2").target = self
            menu.addItem(withTitle: "设置…", action: #selector(showSettings), keyEquivalent: ",").target = self
            menu.addItem(.separator())
            menu.addItem(
                withTitle: "退出 \(Host.name)", action: #selector(requestQuit), keyEquivalent: "q"
            ).target = self
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 3), in: sender)
            return
        }
        if popover?.isShown == true {
            popover?.performClose(nil)
        } else if ProcessInfo.processInfo.systemUptime - lastClosed > 0.16 {
            showPopover()
        }
    }

    private func showPopover() {
        guard let button = statusItem?.button, button.window != nil, statusItem?.isVisible == true else {
            openWindow(nil)
            return
        }
        if popover?.isShown == true { return }
        let available = ToolMetrics.popoverHeight(screen: button.window?.screen?.visibleFrame.height ?? 700)
        let pop = NSPopover()
        pop.behavior = .transient
        pop.animates = host.preferences.animate && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        pop.delegate = self
        pop.appearance = NSApp.appearance
        let content = Self.makePanel(host: host, available: available)
        pop.contentViewController = content
        popover = pop
        host.popoverVisible = true
        measurePopover()
        pop.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        pop.contentViewController?.view.window?.makeKey()
        button.highlight(true)
    }
    static func makePanel(host: Host, available: CGFloat) -> NSViewController {
        let panel = QuickPanel(host: host, availableHeight: available)
        let content = NSHostingController(rootView: panel)
        content.sizingOptions = [.preferredContentSize]
        return content
    }
    private func measurePopover() {
        guard let pop = popover, let view = pop.contentViewController?.view else { return }
        let natural = view.fittingSize
        let maxHeight = ToolMetrics.popoverHeight(
            screen: statusItem?.button?.window?.screen?.visibleFrame.height ?? 700)
        pop.contentSize = ToolMetrics.quickSize(naturalHeight: natural.height, available: maxHeight)
    }
    func popoverDidClose(_ notification: Notification) {
        guard let closed = notification.object as? NSPopover, closed === popover else { return }
        host.popoverVisible = false
        statusItem?.button?.highlight(false)
        lastClosed = ProcessInfo.processInfo.systemUptime
        popover = nil
    }
    @objc private func showMain() { openWindow(host.registry.modules.first.map { .tool($0.descriptor.id) }) }
    @objc private func showSettings() { openWindow(.settings) }
    @objc private func showActivity() { openWindow(.activity) }
    private func openWindow(_ destination: Destination?) {
        popover?.performClose(nil)
        if let destination {
            host.destination = destination
        } else if let first = host.registry.quickModules.first ?? host.registry.modules.first {
            host.destination = .tool(first.descriptor.id)
        }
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
        host.windowVisible = true
        if w.isMiniaturized { w.deminiaturize(nil) }
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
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
    func windowDidChangeOcclusionState(_ notification: Notification) {
        if let window { host.windowVisible = window.occlusionState.contains(.visible) }
    }
    func windowWillClose(_ notification: Notification) {
        host.windowVisible = false
    }
    func windowDidBecomeKey(_ notification: Notification) {
        host.login.refresh()
        host.registry.refresh(.presentation)
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard host != nil else { return true }
        if window?.isVisible == true { openWindow(host.destination) } else { showPopover() }
        return true
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    /// AppKit can spin a nested modal loop inside terminate(). Starting that loop from
    /// a main-queue callback would prevent an asynchronous module's cleanup from running.
    /// For our own menu actions and signals, clean up first and then terminate synchronously.
    @objc private func requestQuit() {
        guard !isExiting, let host else { return }
        isExiting = true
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
        requestQuit()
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
