#if DEBUG
    import AppKit

    extension Capture {
        /// Test the actual controls in transparent, local fixture windows at several sizes.
        static func checkDashboard(host: Host, folder: URL) async throws {
            guard host.preview, host.dashboard.preview else { throw RenderError.unavailable }
            let panel = host.dashboard
            let layout = host.registry.layout
            host.setAppearance(.light)
            NSApp.appearance = InterfaceStyle.light.appearance
            host.windowVisible = true
            let window = AppDelegate.makeWindow(host: host, staticPreview: true)
            defer {
                host.windowVisible = false
                window.orderOut(nil)
                window.close()
            }
            try presentForLayout(window)
            let normal = window.frame
            guard let frame = window.contentView?.superview else { throw RenderError.unavailable }
            func check(_ satisfied: Bool, _ message: String) throws {
                if !satisfied { throw RenderError.invalidLayout("Dashboard: " + message) }
            }
            func tap(_ key: String, _ at: CGFloat = 0.5) async throws {
                try await press(key, in: window, at: at)
            }
            func save(_ file: String) throws {
                try write(frame, to: folder.appendingPathComponent("dashboard-" + file + ".png"))
            }
            func size(_ width: CGFloat, _ height: CGFloat) {
                window.setFrame(NSRect(x: 0, y: 0, width: width, height: height), display: true)
                settle(window)
            }
            try check(
                !panel.sampling && host.destination == .dashboard && !host.inspecting, "Unexpected initial state")
            try save("embedded")
            try await tap("board.details")
            settle(window)
            let expanded = try locate("board.details.content", in: window)
            try check(expanded.height >= 245 && expanded.maxY <= normal.height, "Inline equipment details")
            _ = try locate("detail.tool.awake", in: window)
            try save("equipment")
            host.setAppearance(.dark)
            window.appearance = InterfaceStyle.dark.appearance
            NSApp.appearance = InterfaceStyle.dark.appearance
            settle(window)
            try save("equipment-dark")
            host.setAppearance(.light)
            window.appearance = InterfaceStyle.light.appearance
            NSApp.appearance = InterfaceStyle.light.appearance
            settle(window)
            try await tap("board.details.close")
            settle(window)
            try check((try? locate("board.details.content", in: window)) == nil, "Equipment still expanded")
            for item in [
                "card.CPU", "card.GPU", "card.内存", "card.网络", "card.磁盘", "dashboard.processes", "board.activity",
            ] {
                _ = try locate(item, in: window)
            }
            print("dashboard default visible metrics and inline equipment details OK")
            for height: CGFloat in [645, 638, 637, 590, 550, 510] {
                size(760, height)
                for id in host.arrangedTools.map(\.descriptor.id) {
                    let item = try locate("sidebar." + id, in: window)
                    try check(item.height >= 30 && item.width > 130, "Clipped sidebar row \(id) at \(height)")
                }
            }
            print("dashboard resized and minimum windows fit all six grouped tools OK")
            for (query, marker) in [("进程", "process.CPU"), ("电池循环", "board.activity"), ("GPU", "trace.整体")] {
                host.searchText = query
                settle(window)
                try await tap("result.dashboard")
                settle(window)
                _ = try locate(marker, in: window)
                _ = try locate("board.pause", in: window)
                if query == "GPU" {
                    try check(host.inspecting && panel.metric == .gpu, "Search trace")
                    try await tap("board.overview")
                }
            }
            size(normal.width, normal.height)
            host.searchText = "电池循环"
            settle(window)
            try await tap("result.dashboard")
            settle(window)
            _ = try locate("board.details.close", in: window)
            _ = try locate("detail.tool.resources", in: window)
            try await tap("board.details.close")
            settle(window)
            print("dashboard focused search targets and pinned controls OK")
            try await tap("board.pause")
            try check(panel.paused, "Pause missed")
            try await tap("board.pause")
            try check(!panel.paused, "Resume missed")
            size(1430, 860)
            try save("overview")
            for metric in DashboardMetric.allCases {
                try await tap("card." + metric.rawValue)
                if !host.inspecting || panel.metric != metric {
                    try save("unexpected-navigation")
                    throw RenderError.invalidLayout(
                        "Expected \(metric.rawValue), found \(panel.metric.rawValue), inspecting \(host.inspecting), \(host.destination)"
                    )
                }
                try await tap("board.overview")
                try check(!host.inspecting && host.destination == .dashboard, "Back from " + metric.rawValue)
            }
            try await tap("card.网络")
            size(normal.width, normal.height)
            for metric in DashboardMetric.allCases {
                try await tap("select." + metric.rawValue)
                try check(panel.metric == metric, "Selector " + metric.rawValue)
            }
            try await tap("select.网络")
            try await tap("trace.plot", 0.42)
            try check(
                host.fixturePinnedTime != nil && host.fixturePinnedTime != panel.displayedPoint?.date,
                "Click did not pin a historic sample")
            try save("pinned")
            try await tap("trace.unpin")
            try check(host.fixturePinnedTime == nil, "Unpin time")
            try await tap("trace.plot", 0.68)
            try check(host.fixturePinnedTime != nil, "Second pin")
            try await tap("trace.en0")
            try check(host.fixturePinnedTime == nil, "Stale pin on trace change")
            try check(panel.trace == .interface(.init(device: "en0", kind: "Wi-Fi")), "Interface filter")
            try save("interface")
            try await tap("select.网络")
            try check(panel.trace == .all, "Reselect metric to reset interface")
            try await tap("trace.en5")
            try check(panel.trace == .interface(.init(device: "en5", kind: "以太网")), "Ethernet filter")
            try await tap("trace.reset")
            try check(panel.trace == .all, "Reset interface")
            try await tap("jump.network")
            try check(host.destination == .tool("network"), "Interface diagnostics link")
            try await tap("sidebar.dashboard")
            try await tap("card.CPU")
            try save("cores")
            try await tap("trace.用户")
            try check(panel.trace == .user, "User ticks")
            try save("cpu")
            try await tap("trace.系统")
            try check(panel.trace == .system, "System ticks")
            try await tap("trace.core.0")
            try check(panel.trace == .core(0), "Core selection")
            try save("core")
            try await tap("select.GPU")
            try check(panel.metric == .gpu && panel.trace == .all, "GPU reset")
            try save("gpu")
            try await tap("trace.渲染器")
            try check(panel.trace == .renderer, "Renderer")
            try await tap("trace.分块处理")
            try check(panel.trace == .tiler, "Tiler")
            try await tap("trace.整体")
            try check(panel.trace == .all, "GPU overall")
            try await tap("select.内存")
            try check(panel.metric == .memory && panel.trace == .all, "Trace survived metric change")
            try save("memory")
            for (key, trace) in [
                ("应用估算", DashboardTrace.anonymous), ("锁定", .wired),
                ("已压缩", .compressed), ("交换空间", .swap),
            ] {
                try await tap("trace." + key)
                try check(panel.trace == trace, "Memory selection \(trace)")
            }
            try save("swap")
            try await tap("jump.resources")
            try check(host.destination == .tool("resources"), "Memory alert link")
            host.goBack()
            settle(window)
            try check(host.inspecting && panel.metric == .memory && panel.trace == .swap, "Restore detail route")
            try await tap("board.overview")
            try await tap("card.磁盘")
            try check(panel.metric == .disk && panel.trace == .io, "Open IO from overview")
            try save("io")
            try await tap("trace.启动盘可用")
            try check(panel.trace == .all, "Disk capacity")
            try await tap("trace.io", 0.25)
            try check(panel.trace == .io, "Disk read")
            try await tap("trace.reset")
            try await tap("trace.io", 0.75)
            try check(panel.trace == .io, "Disk write")
            panel.range = .fifteen
            panel.setInterval(.five)
            try await tap("board.pause")
            try save("paused")
            try await tap("board.pause")
            size(760, 510)
            try save("detail-narrow")
            size(1430, 860)
            try save("detail-wide")
            try await tap("board.overview")
            print("dashboard CPU, GPU, memory, IO, interface selection, history pin and related links OK")
            for id in host.arrangedTools.map(\.descriptor.id) {
                try await tap("board.tool." + id)
                try check(host.destination == .tool(id), "Tool link " + id)
                try await tap("sidebar.dashboard")
                try check(host.destination == .dashboard && !host.inspecting, "Could not return from " + id)
            }
            try await tap("board.activity")
            try check(host.destination == .activity, "Activity link")
            try await tap("sidebar.dashboard")
            try check(
                host.registry.layout == layout && panel.interval == .five && panel.range == .fifteen,
                "Layout or chart options changed while navigating")
            print("dashboard native controls, metrics, tool links and activity OK")
            if ProcessInfo.processInfo.environment["CAT_TEST_DASHBOARD"] == "1" {
                try await checkLiveDashboard(folder: folder)
            }
        }

        private static func checkLiveDashboard(folder: URL) async throws {
            let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: root) }
            let model = DashboardModel()
            let host = Host(directory: root, mock: "ready", dashboard: model)
            host.setProcessPrivacy(true)
            let window = AppDelegate.makeWindow(host: host)
            defer {
                host.windowVisible = false
                window.orderOut(nil)
                window.close()
            }
            try presentForLayout(window)
            let watch = host.registry.module(ResourceWatchTool.info.id) as? ResourceWatchTool
            let network = host.registry.module(NetworkTool.info.id) as? NetworkTool
            let settings = watch?.settings
            let prior = network?.report
            model.setInterval(.one)
            host.windowVisible = true
            host.refreshPresentation()
            try await Task.sleep(for: .milliseconds(2450))
            guard model.sampling, model.history.points.count >= 2, let point = model.history.points.last,
                point.cpu != nil, point.memory != nil, point.disk != nil,
                let status = model.machine, status.processes?.leaders.contains(where: { $0.name != nil }) != true,
                status.hardware.logical >= 1,
                let frame = window.contentView?.superview
            else { throw RenderError.invalidLayout("Missing live readings") }
            try write(frame, to: folder.appendingPathComponent("local-readings-fixture-tools.png"))
            host.destination = .settings
            let count = model.history.points.count
            try await Task.sleep(for: .milliseconds(1200))
            guard !model.sampling, count == model.history.points.count, settings == watch?.settings,
                watch?.sampleCount == 0, network?.running == false, prior == network?.report
            else { throw RenderError.invalidLayout("Hidden polling or side effect") }
            host.destination = .dashboard
            try await verifyFirstPair(model, after: count)
            host.windowVisible = false
            guard !model.sampling && model.machine == nil else {
                throw RenderError.invalidLayout("Background polling")
            }
            host.monitorVisible = true
            let beforeMonitor = model.history.points.count
            try await verifyFirstPair(model, after: beforeMonitor)
            host.destination = .tool("network")
            host.windowVisible = true
            guard model.sampling, model.machine != nil else {
                throw RenderError.invalidLayout("Monitor hidden by sidebar")
            }
            host.windowVisible = false
            guard model.sampling else { throw RenderError.invalidLayout("Other window close") }
            host.monitorVisible = false
            guard !model.sampling && model.machine == nil else {
                throw RenderError.invalidLayout("Hidden monitor")
            }
            for interval in [DashboardInterval.one, .two, .five] {
                model.setInterval(interval)
                let before = model.history.points.count
                let start = ProcessInfo.processInfo.systemUptime
                host.popoverVisible = true
                let panel = makeControlWindow(host: host)
                try presentForLayout(panel)
                try await verifyFirstPair(model, after: before)
                let elapsed = (ProcessInfo.processInfo.systemUptime - start) * 1000
                print("menu first CPU and network timing", Int(elapsed), "ms", interval.rawValue)
                panel.close()
                guard !model.sampling, model.machine == nil, elapsed < 850 else {
                    throw RenderError.invalidLayout("Slow menu or hidden read")
                }
            }
            print("dashboard live readings, hidden stop, reset, independent alerts and diagnosis OK")
        }

        private static func verifyFirstPair(_ model: DashboardModel, after count: Int) async throws {
            for _ in 0..<75 {
                if model.history.points.count >= count + 2 { break }
                try await Task.sleep(for: .milliseconds(10))
            }
            let pair = model.history.points.dropFirst(count).prefix(2)
            guard pair.count == 2, pair.first?.startsSegment == true, pair.first?.rate == nil,
                pair.first?.cpu == nil, pair.last?.cpu != nil, pair.last?.rate != nil, !model.priming
            else {
                let state = pair.map {
                    "segment=\($0.startsSegment) cpu=\($0.cpu != nil) rate=\($0.rate != nil) net=\($0.hasNetwork)"
                }
                throw RenderError.invalidLayout(
                    "First pair after \(count): \(state), warming \(model.priming), visible \(model.sampling)")
            }
        }
    }
#endif
