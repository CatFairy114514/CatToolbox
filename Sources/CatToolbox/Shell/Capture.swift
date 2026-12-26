#if DEBUG
    import AppKit
    import SwiftUI
    import ToolboxKit

    /// Neutral wallpaper for isolated snapshots. The real window has a clear background.
    struct ControlBackdrop: View {
        let dark: Bool
        var body: some View {
            LinearGradient(
                colors: dark
                    ? [Color(rgb: 0x273362), Color(rgb: 0x315587), Color(rgb: 0x152140)]
                    : [Color(rgb: 0x96beed), Color(rgb: 0xb4d4f7), Color(rgb: 0x87a7ef)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            )
            .overlay {
                RadialGradient(
                    colors: [Color(rgb: dark ? 0x7d538e : 0xf2c2dd), .clear],
                    center: UnitPoint(x: 1.1, y: 0.12), startRadius: 4, endRadius: 362)
            }
            .overlay {
                RadialGradient(
                    colors: [Color(rgb: dark ? 0x327d94 : 0x9cedeb), .clear],
                    center: UnitPoint(x: -0.2, y: 0.74), startRadius: 0, endRadius: 315)
            }
        }
    }

    /// Only display the app's own fixture views. No screen capture, Accessibility, login item or real switch.
    @MainActor
    enum Capture {
        enum RenderError: Error {
            case unavailable
            case invalidLayout(String)
        }

        static func draw(host: Host, folder: URL, checkLayout: Bool) async throws {
            guard host.preview else { throw RenderError.unavailable }
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            if CommandLine.arguments.contains("--motion-film") {
                try await recordInteractions(host: host, folder: folder)
                return
            }
            if CommandLine.arguments.contains("--check-motion") {
                try await checkMotion(host: host, folder: folder)
                return
            }
            if CommandLine.arguments.contains("--check-live-preview") {
                try await checkLivePreview(host: host)
                return
            }
            if CommandLine.arguments.contains("--glass-fixture") {
                try await glassPreview(host: host, folder: folder)
                return
            }
            if CommandLine.arguments.contains("--scene-lab") {
                try await SceneLab.measure()
                return
            }
            if CommandLine.arguments.contains("--scene-interruption") {
                try await SceneLab.interruptOrRecover(folder)
                return
            }
            if CommandLine.arguments.contains("--dashboard-soak") {
                try await checkDashboardRetention()
                return
            }
            if CommandLine.arguments.contains("--monitor-only")
                || CommandLine.arguments.contains("--check-monitor")
            {
                try await checkMonitor(
                    host: host, folder: folder, interactive: CommandLine.arguments.contains("--check-monitor"))
                return
            }
            if CommandLine.arguments.contains("--check-sheets") {
                try await checkSheets(host: host, folder: folder)
                return
            }
            if CommandLine.arguments.contains("--check-panes") {
                try await checkPanes(host: host, folder: folder)
                return
            }
            if CommandLine.arguments.contains("--check-sidebar") {
                try await checkSidebar(folder: folder)
                return
            }
            if CommandLine.arguments.contains("--check-dashboard") {
                try await checkDashboard(host: host, folder: folder)
                return
            }
            if CommandLine.arguments.contains("--check-quick-lines") {
                try await checkQuickLines(host: host, folder: folder)
                return
            }
            if CommandLine.arguments.contains("--check-controls") {
                try await checkControls(host: host, folder: folder)
                return
            }
            if CommandLine.arguments.contains("--check-scenes") {
                try await checkScenes(host: host, folder: folder)
                return
            }
            if CommandLine.arguments.contains("--panel-only") {
                host.popoverVisible = true
                defer { host.popoverVisible = false }
                for (name, style) in [("dark", InterfaceStyle.dark), ("light", .light)] {
                    host.setAppearance(style)
                    NSApp.appearance = style.appearance
                    try panel(
                        host: host, style: style, available: 700,
                        out: folder.appendingPathComponent("panel-\(name).png"))
                    try panel(
                        host: host, style: style, available: 340,
                        out: folder.appendingPathComponent("short-panel-\(name).png"))
                    try panel(
                        host: host, style: style, available: 700, solid: true,
                        out: folder.appendingPathComponent("solid-panel-\(name).png"))
                }
                return
            }
            var pages: [(String, Destination)] = [
                ("dashboard", .dashboard),
                ("main", .tool("clipboard")), ("settings", .settings), ("events", .activity),
            ]
            for module in host.registry.modules where module.descriptor.id != "clipboard" {
                // One instance is sufficient for the collection of identical example tools.
                if module is ExampleModule && module.descriptor.id != "example-1" { continue }
                pages.append(("tool-" + module.descriptor.id, .tool(module.descriptor.id)))
            }
            host.windowVisible = true
            let dashboardOnly = CommandLine.arguments.contains("--dashboard-only")
            if dashboardOnly { pages = [("dashboard", .dashboard)] }
            for (name, style) in [("dark", InterfaceStyle.dark), ("light", .light)] {
                host.setAppearance(style)
                NSApp.appearance = style.appearance
                for (file, page) in pages {
                    host.destination = page
                    try snapshot(host: host, output: folder.appendingPathComponent("\(file)-\(name).png"))
                    if checkLayout || dashboardOnly {
                        try snapshot(
                            host: host, output: folder.appendingPathComponent("narrow-\(page.key)-\(name).png"),
                            size: ToolMetrics.minimumSize)
                    }
                }
                if dashboardOnly { continue }
                host.destination = .tool("clipboard")
                host.popoverVisible = true
                try panel(
                    host: host, style: style, available: 700,
                    out: folder.appendingPathComponent("panel-\(name).png"))
                if checkLayout {
                    try panel(
                        host: host, style: style, available: 280,
                        out: folder.appendingPathComponent("short-panel-\(name).png"))
                }
                if let watch = host.registry.module(ResourceWatchTool.info.id) as? ResourceWatchTool,
                    watch.isEnabled
                {
                    let others = host.registry.quickModules.map(\.descriptor.id).filter {
                        $0 != watch.descriptor.id
                    }
                    for id in others { host.registry.setPinned(id, false) }
                    defer { for id in others { host.registry.setPinned(id, true) } }
                    try panel(
                        host: host, style: style, available: 700,
                        out: folder.appendingPathComponent("watch-panel-\(name).png"))
                }
                host.popoverVisible = false
                if checkLayout {
                    try checkNativeLayout(host: host, name: name)
                }
                if let watch = host.registry.module(ResourceWatchTool.info.id) as? ResourceWatchTool,
                    let event = watch.book.active
                {
                    watch.page = .detail(event.id)
                    defer { watch.page = nil }
                    let view = NSHostingView(
                        rootView: WatchHistoryView(tool: watch)
                            .environment(\.catStaticPreview, true)
                            .environment(\.colorScheme, style == .dark ? .dark : .light))
                    try standalone(
                        view, style: style, size: view.fittingSize,
                        out: folder.appendingPathComponent("incident-\(name).png"))
                }
            }
            host.windowVisible = false
        }

        private static func snapshot(host: Host, output: URL, size: CGSize? = nil) throws {
            let window = AppDelegate.makeWindow(host: host, staticPreview: true)
            defer {
                window.orderOut(nil)
                window.close()
            }
            if let size { window.setFrame(NSRect(origin: .zero, size: size), display: false) }
            try presentForLayout(window)
            try validate(window: window, collapsed: false)
            // Capture the complete window including AppKit's own title bar and sidebar.
            guard let frame = window.contentView?.superview else { throw RenderError.unavailable }
            try write(frame, to: output)
        }

        private static var fixtureClickNumber = 0

        static func clickFixture(_ window: NSWindow, x: CGFloat, y: CGFloat) async throws {
            guard window.alphaValue == 0 else { throw RenderError.unavailable }
            // Enter the new control after a page switch, then send one matching
            // down/up pair. No global events or cursor movement are involved.
            fixtureClickNumber += 1
            for type in [NSEvent.EventType.mouseMoved, .leftMouseDown, .leftMouseUp] {
                guard
                    let event = NSEvent.mouseEvent(
                        with: type, location: CGPoint(x: x, y: window.frame.height - y),
                        modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                        windowNumber: window.windowNumber, context: nil, eventNumber: fixtureClickNumber,
                        clickCount: type == .mouseMoved ? 0 : 1,
                        pressure: type == .leftMouseDown ? 1 : 0)
                else { throw RenderError.unavailable }
                window.sendEvent(event)
                try await Task.sleep(for: .milliseconds(type == .mouseMoved ? 18 : 70))
            }
        }

        static func presentForLayout(_ window: NSWindow) throws {
            guard window.contentView != nil else { throw RenderError.unavailable }
            // Never let a real pointer or scroll event enter a synthetic click sequence.
            // The checks address this transparent window directly using sendEvent.
            window.alphaValue = 0
            window.ignoresMouseEvents = true
            window.orderBack(nil)
            settle(window)
        }

        static func settle(_ window: NSWindow) {
            window.contentView?.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            RunLoop.main.run(until: .now.addingTimeInterval(0.12))
            window.contentView?.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
        }

        private static func checkNativeLayout(host: Host, name: String) throws {
            // Use live glass, the actual split view and the original 1.0 window dimensions.
            let window = AppDelegate.makeWindow(host: host)
            defer {
                window.orderOut(nil)
                window.close()
            }
            guard let controller = window.contentViewController as? ToolboxController else {
                throw RenderError.unavailable
            }
            try presentForLayout(window)
            let matrix: [(CGSize, Destination)] = [
                (ToolMetrics.minimumSize, .dashboard),
                (CGSize(width: 1180, height: 760), .dashboard),
                (ToolMetrics.minimumSize, .settings),
                (ToolMetrics.minimumSize, .tool("campus")),
                (ToolMetrics.minimumSize, .tool("network")),
                (ToolMetrics.minimumSize, .tool("awake")),
                (ToolMetrics.minimumSize, .tool("resources")),
                (ToolMetrics.minimumSize, .tool("scenes")),
                (CGSize(width: 884, height: 666), .settings),
                (ToolMetrics.mainSize, .tool("clipboard")),
                (CGSize(width: 1180, height: 760), .activity),
            ]
            for (size, page) in matrix {
                host.destination = page
                window.setFrame(NSRect(origin: .zero, size: size), display: true)
                for collapsed in [false, true] {
                    controller.splitViewItems[0].isCollapsed = collapsed
                    settle(window)
                    try validate(window: window, collapsed: collapsed)
                    print(
                        "layout", name, page, Int(window.frame.width), Int(window.frame.height),
                        collapsed ? "collapsed" : "expanded", "OK")
                }
                controller.splitViewItems[0].isCollapsed = false
            }
        }

        private static func validate(window: NSWindow, collapsed: Bool) throws {
            guard let controller = window.contentViewController as? ToolboxController,
                let toolbar = window.toolbar, toolbar.isVisible,
                toolbar.items.contains(where: { $0.itemIdentifier == .toggleSidebar }),
                controller.splitViewItems.count == 2
            else {
                throw RenderError.invalidLayout("Missing the native toolbar, sidebar or toggle")
            }
            let titleHeight = window.frame.height - window.contentLayoutRect.maxY
            let sidebar = controller.sidebarController.view
            let detail = controller.detailController.view
            let sideSafe = sidebar.convert(sidebar.safeAreaRect, to: nil)
            let detailSafe = detail.convert(detail.safeAreaRect, to: nil)
            let buttons = try [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].map { type in
                guard let button = window.standardWindowButton(type), !button.isHiddenOrHasHiddenAncestor else {
                    throw RenderError.invalidLayout("Missing a standard window button")
                }
                let rect = button.convert(button.bounds, to: nil)
                return NSRect(
                    x: rect.minX, y: window.frame.height - rect.maxY, width: rect.width, height: rect.height)
            }
            let first = buttons[0]
            let spacing = buttons[1].midX - first.midX
            guard !first.isEmpty, first.minX > 0, first.minY > 0,
                abs(first.minX - first.minY) <= 1,
                buttons.allSatisfy({
                    abs($0.midY - first.midY) <= 0.5 && $0.maxY < titleHeight && $0.width < spacing
                }),
                abs((buttons[2].midX - buttons[1].midX) - spacing) <= 0.5
            else {
                throw RenderError.invalidLayout("Misaligned window buttons \(buttons), title bar \(titleHeight)")
            }
            let expectedLeft = collapsed ? 0 : sideSafe.maxX
            let contentTop = window.frame.height - detailSafe.maxY
            guard contentTop >= titleHeight - 0.5, detailSafe.width >= 500,
                abs(detailSafe.minX - expectedLeft) <= 1,
                collapsed
                    || (window.frame.height - sideSafe.maxY >= titleHeight - 0.5
                        && sideSafe.maxX > buttons[2].maxX)
            else {
                throw RenderError.invalidLayout(
                    "Unsafe sidebar \(sideSafe), detail \(detailSafe), collapsed=\(collapsed)")
            }
            print(
                "chrome left=\(first.minX) top=\(first.minY) spacing=\(spacing) reserved=\(titleHeight) contentX=\(detailSafe.minX)"
            )
        }

        static func panel(host: Host, style: InterfaceStyle, available: CGFloat, solid: Bool = false, out: URL)
            throws
        {
            let view = QuickPanel(host: host, availableHeight: available)
                .environment(\.catStaticPreview, true)
                .environment(\.catSolidPreview, solid)
                .environment(\.colorScheme, style == .dark ? .dark : .light)
            let controller = AppDelegate.makePanel(host: host, available: available)
            let natural = controller.view.fittingSize
            let staticSize = NSHostingView(rootView: view).fittingSize
            guard abs(staticSize.height - natural.height) <= 1 else {
                throw RenderError.invalidLayout("Panel differs from live host \(staticSize), \(natural)")
            }
            guard abs(natural.width - ToolMetrics.quickWidth) < 1, natural.height > 0,
                natural.height <= available + 0.5
            else {
                throw RenderError.invalidLayout("Popover \(natural) exceeds available space \(available)")
            }
            let resolved = ToolMetrics.quickSize(naturalHeight: natural.height, available: available)
            let hosted = NSHostingView(
                rootView: view.frame(width: resolved.width, height: resolved.height)
                    .background(ControlBackdrop(dark: style == .dark)))
            try standalone(hosted, style: style, size: resolved, out: out)
        }

        static func standalone<Content: View>(
            _ hosted: NSHostingView<Content>, style: InterfaceStyle, size resolved: CGSize, out: URL
        ) throws {
            let window = NSWindow(
                contentRect: NSRect(origin: .zero, size: resolved),
                styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            defer {
                window.orderOut(nil)
                window.close()
            }
            window.appearance = style.appearance
            hosted.sizingOptions = []
            hosted.frame = NSRect(origin: .zero, size: resolved)
            window.contentView = hosted
            try presentForLayout(window)
            try write(hosted, to: out)
        }

        static func write(_ view: NSView, to out: URL) throws {
            guard let image = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
                throw RenderError.unavailable
            }
            view.cacheDisplay(in: view.bounds, to: image)
            guard let data = image.representation(using: .png, properties: [:]) else {
                throw RenderError.unavailable
            }
            try data.write(to: out, options: .atomic)
            print(out.lastPathComponent, image.pixelsWide, image.pixelsHigh)
        }
    }
#endif
