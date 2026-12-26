#if DEBUG
    import AppKit

    extension Capture {
        /// This path does not make the application active, post system events, save a live screenshot
        /// or touch production settings. Only the read-only machine monitor is real.
        static func checkLivePreview(host: Host) async throws {
            guard host.previewingSystem, host.dashboard.hideProcessNames,
                host.directory.lastPathComponent.hasPrefix("catbox-preview-"),
                let network = host.registry.module("network") as? NetworkTool, network.lines.isFixture,
                let clipboard = host.registry.module("clipboard") as? ClipboardTool, clipboard.simulated,
                !clipboard.mayOpenApplications,
                let campus = host.registry.module("campus") as? CampusTool,
                let resources = host.registry.module("resources") as? ResourceWatchTool, resources.preview,
                let awake = host.registry.module("awake") as? AwakeTool, !awake.isEnabled,
                let scene = host.registry.module("scenes") as? SceneTool, scene.preview
            else { throw RenderError.invalidLayout("Live preview isolation") }
            let monitor = MonitorWindow.make(host: host)
            let main = AppDelegate.makeWindow(host: host)
            var presented = [Destination]()
            host.show = { [weak host] page in
                if let page {
                    presented.append(page)
                    host?.destination = page
                }
            }
            defer {
                host.monitorVisible = false
                host.windowVisible = false
                host.show = { _ in }
                monitor.close()
                main.close()
            }
            try presentForLayout(monitor)
            host.monitorVisible = true
            for _ in 0..<100 where host.dashboard.priming { try await Task.sleep(for: .milliseconds(20)) }
            guard let sample = host.dashboard.displayedPoint, sample.cpu != nil, sample.memory != nil,
                let device = host.dashboard.machine, !monitor.title.isEmpty, monitor.title.contains("预览"),
                device.processes?.leaders.allSatisfy({ $0.name == nil }) != false
            else { throw RenderError.invalidLayout("Live preview data") }
            try await press("card.CPU", in: monitor)
            host.windowVisible = true
            try presentForLayout(main)
            guard host.inspecting, presented.last == .dashboard, main.title.contains("实时预览")
            else { throw RenderError.invalidLayout("Preview drill-down") }
            try await press("board.tool.awake", in: monitor)
            settle(main)
            guard presented.last == .tool("awake"), main.title.contains("模拟设置"), !awake.isEnabled,
                !network.running, resources.sampleCount == 0, host.dashboard.sampling
            else { throw RenderError.invalidLayout("Unintended preview operation") }
            host.monitorVisible = false
            guard !host.dashboard.sampling, host.dashboard.machine == nil else {
                throw RenderError.invalidLayout("Lingering preview readings")
            }
            let initial = campus.settings
            try await press("sidebar.campus", in: main)
            try await press("tab.campus.options", in: main)
            _ = try locate("campus.clearOnLimit", in: main)
            try await press("campus.clearOnLimit", in: main)
            try await press("tab.campus.access", in: main)
            try await press("campus.account", in: main)
            guard campus.settings == initial, !campus.showAccount, !host.dashboard.sampling else {
                throw RenderError.invalidLayout("Read-only campus settings")
            }
            print("isolated real monitor with hidden names, navigation, simulated tools and hidden stop OK")
            print("campus option tabs change while account, preferences and external launch stay locked OK")
        }

        /// These are actual AppKit windows. Only send local events to this transparent, isolated fixture.
        private static func checkBoardGuide(in window: NSWindow, folder: URL) async throws {
            let name = "guide.hit.CPU"
            guard window.alphaValue == 0, let content = window.contentView, let frame = content.superview else {
                throw RenderError.unavailable
            }
            let target = try locate(name, in: window)
            let position = CGPoint(
                x: target.minX + target.width * 0.43,
                y: window.frame.height - target.midY)
            func pointer(_ view: NSView) -> PlotPointer.PointerView? {
                if let input = view as? PlotPointer.PointerView,
                    input.convert(input.bounds, to: nil).contains(position)
                {
                    return input
                }
                for sub in view.subviews { if let item = pointer(sub) { return item } }
                return nil
            }
            guard let input = pointer(content),
                let event = NSEvent.mouseEvent(
                    with: .mouseMoved, location: position,
                    modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 0, pressure: 0)
            else { throw RenderError.invalidLayout("Missing chart cursor") }
            input.mouseMoved(with: event)
            try await Task.sleep(for: .milliseconds(120))
            for metric in DashboardMetric.allCases {
                _ = try locate("guide." + metric.rawValue, in: window)
            }
            try write(frame, to: folder.appendingPathComponent("monitor-compare.png"))
            input.mouseExited(with: event)
            try await Task.sleep(for: .milliseconds(90))
            guard (try? locate("guide.GPU", in: window)) == nil else {
                throw RenderError.invalidLayout("Stuck chart cursor")
            }
            print("monitor five synchronized historical markers and clear on exit OK")
        }

        static func checkMonitor(host: Host, folder: URL, interactive: Bool) async throws {
            guard host.preview, host.dashboard.preview, let delegate = NSApp.delegate as? AppDelegate,
                delegate.host === host
            else { throw RenderError.unavailable }
            let saved = host.registry.layout
            let model = host.dashboard
            let window = MonitorWindow.make(host: host, stylePreview: true)
            var presented: [Destination] = []
            host.show = { [weak host] page in
                if let page {
                    presented.append(page)
                    host?.destination = page
                }
            }
            host.windowVisible = false
            host.monitorVisible = true
            defer {
                host.show = { _ in }
                delegate.attachPreviewMonitor(nil)
                host.monitorVisible = false
                window.orderOut(nil)
                window.close()
            }
            try presentForLayout(window)
            guard let frame = window.contentView?.superview else { throw RenderError.unavailable }
            func require(_ ok: Bool, _ reason: String) throws {
                if !ok { throw RenderError.invalidLayout("Monitor " + reason) }
            }
            func save(_ name: String) throws {
                try write(frame, to: folder.appendingPathComponent("monitor-" + name + ".png"))
            }
            func resize(_ width: CGFloat, _ height: CGFloat, _ style: InterfaceStyle, _ name: String) throws {
                host.setAppearance(style)
                window.appearance = style.appearance
                NSApp.appearance = style.appearance
                window.setContentSize(NSSize(width: width, height: height))
                settle(window)
                try save(name)
                guard let bounds = window.contentView?.bounds else { throw RenderError.unavailable }
                let plan = BoardLayout(size: bounds.size, monitor: true)
                print("content", name, bounds.size, "cell", plan.primaryWidth, plan.primaryHeight)
                try require(bounds.width == width && bounds.height == height, name + " size")
                let controls = try ["board.pause", "board.window"].map { try locate($0, in: window) }
                try require(
                    !controls[0].intersects(controls[1]) && controls.last!.maxX <= width, name + " controls")
                guard plan.boardHeight <= height else { return }
                let ids =
                    DashboardMetric.allCases.map { "card." + $0.rawValue }
                    + ["dashboard.processes", "dashboard.status"]
                var rects: [CGRect] = []
                for id in ids {
                    let rect = try locate(id, in: window)
                    let expected: CGSize
                    if let metric = DashboardMetric.allCases.first(where: { "card." + $0.rawValue == id }) {
                        expected = plan.size(for: metric)
                    } else {
                        expected = id == "dashboard.status" ? plan.statusSize : plan.processSize
                    }
                    let target = expected.height
                    let span = expected.width
                    try require(
                        abs(rect.height - target) < 2 && abs(rect.width - span) < 2
                            && rect.minX >= 0 && rect.maxX <= width + 1
                            && rect.minY >= controls[0].maxY
                            && rect.maxY <= window.frame.height - plan.bottom + 1,
                        "\(name) clipped \(id) \(rect) wanted \(span) × \(target)")
                    try require(!rects.contains { $0.intersects(rect) }, name + " overlap " + id)
                    rects.append(rect)
                }
                for key in ["board.activity"]
                    + host.arrangedTools.prefix(6).map({ "board.tool." + $0.descriptor.id })
                {
                    let rect = try locate(key, in: window)
                    try require(
                        rect.height >= 23 && rects.last!.insetBy(dx: -1, dy: -1).contains(rect), "Footer " + key)
                }
            }
            try resize(1140, 675, .light, "rail-threshold")
            try resize(600, 850, .dark, "portrait-threshold")
            try resize(960, 550, .dark, "landscape-threshold")
            try resize(1220, 770, .light, "normal")
            try resize(1440, 830, .light, "light")
            try resize(1920, 1000, .dark, "dark")
            try resize(1280, 650, .light, "laptop")
            try resize(1024, 620, .dark, "compact")
            try resize(1280, 550, .dark, "short")
            try resize(800, 1190, .light, "portrait")
            try resize(510, 400, .light, "narrow")
            try resize(1440, 830, .dark, "desktop")
            print("monitor 510–1920 pt, native frames, three gauges, two transfer plots, table and inspector OK")
            guard interactive else { return }

            func tap(_ key: String, at fraction: CGFloat = 0.5) async throws {
                try await press(key, in: window, at: fraction)
            }
            let config = model.interval
            try await tap("board.range", at: 0.85)
            try require(model.range == .fifteen, "Shared time scale")
            try await tap("board.range", at: 0.5)
            try require(model.range == .five, "Five minute time scale")
            try await tap("board.range", at: 0.15)
            try require(model.range == .minute, "Restore one minute")
            try await tap("board.pause")
            try require(model.paused, "Pause")
            try await checkBoardGuide(in: window, folder: folder)
            try await tap("process.privacy")
            try require(model.hideProcessNames && host.preferences.hideProcesses == true, "Privacy")
            try save("privacy")
            try await tap("process.privacy")
            try await tap("board.pause")
            try require(!model.hideProcessNames && !model.paused && model.interval == config, "Resume")
            for order in [ProcessOrder.memory, .io, .cpu] {
                try await tap("process." + order.rawValue)
                _ = try locate("sorting." + order.rawValue, in: window)
            }
            for metric in DashboardMetric.allCases {
                try await tap("card." + metric.rawValue)
                try require(
                    presented.last == .dashboard && host.inspecting && model.metric == metric,
                    "Drill-down for " + metric.rawValue)
                _ = try locate("dashboard.processes", in: window)
            }
            for tool in host.arrangedTools.prefix(6) {
                let key = tool.descriptor.id
                try await tap("board.tool." + key)
                try require(presented.last == .tool(key), "Link " + key)
            }
            try await tap("board.activity")
            try require(
                presented.last == .activity && !host.inspecting && host.monitorVisible
                    && saved == host.registry.layout,
                "No changes to layout")
            print("monitor sorting, hide names while paused, independent details, shortcuts and range OK")
            guard let screen = window.screen else { throw RenderError.unavailable }
            let safe = screen.visibleFrame
            let small = MonitorWindow.restoredFrame(nil, inside: safe)
            window.setFrame(small, display: true)
            delegate.attachPreviewMonitor(window)
            settle(window)
            if small != safe {
                try await tap("board.window")
                try require(
                    MonitorWindow.fills(window.frame, available: safe) && host.monitorFillsDesktop, "Zoom")
                try await tap("board.window")
                try require(
                    MonitorWindow.fills(window.frame, available: small) && !host.monitorFillsDesktop, "Restore")
            }
            host.monitorVisible = true
            window.close()
            try require(!host.monitorVisible && !host.windowVisible, "Close")
            print("monitor zoom, restore and independent close OK")
        }
    }
#endif
