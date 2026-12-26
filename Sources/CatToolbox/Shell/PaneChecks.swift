#if DEBUG
    import AppKit

    extension Capture {
        static func checkPanes(host: Host, folder: URL) async throws {
            guard host.preview, let network = host.registry.module("network") as? NetworkTool,
                network.lines.isFixture,
                let awake = host.registry.module("awake") as? AwakeTool, !awake.isEnabled,
                let clipboard = host.registry.module("clipboard") as? ClipboardTool,
                let watch = host.registry.module("resources") as? ResourceWatchTool, watch.preview,
                let campus = host.registry.module("campus") as? CampusTool
            else { throw RenderError.unavailable }
            var requests = 0
            var monitors = 0
            host.turnOffDisplay = { requests += 1 }
            host.openMonitor = { monitors += 1 }
            let layout = host.registry.layout
            host.setAppearance(.light)
            NSApp.appearance = InterfaceStyle.light.appearance
            host.windowVisible = true
            let window = AppDelegate.makeWindow(host: host, staticPreview: true)
            defer {
                host.windowVisible = false
                window.close()
            }
            try presentForLayout(window)
            guard let frame = window.contentView?.superview else { throw RenderError.unavailable }
            func check(_ ok: Bool, _ label: String) throws {
                if !ok { throw RenderError.invalidLayout("Settings: " + label) }
            }
            func tap(_ name: String) async throws {
                try await press(name, in: window)
            }
            func save(_ name: String) throws {
                try write(frame, to: folder.appendingPathComponent(name + ".png"))
            }
            func toolbar(_ id: String) async throws {
                guard
                    let item = window.toolbar?.items.first(where: {
                        $0.itemIdentifier.rawValue == "CatToolbox." + id
                    }),
                    item.isEnabled, let action = item.action, let target = item.target,
                    NSApp.sendAction(action, to: target, from: item)
                else {
                    throw RenderError.invalidLayout("Missing active toolbar item " + id)
                }
                try await Task.sleep(for: .milliseconds(180))
            }
            try await tap("board.window")
            try check(monitors == 1 && host.destination == .dashboard, "Independent monitor action")
            try await tap("arrange.custom")
            try check(host.arrangement == .custom && host.destination == .dashboard, "Custom list")
            try await tap("arrange.categories")
            try check(host.arrangement == .categories && host.registry.layout == layout, "Grouping")
            try await tap("sidebar.off")
            try check(requests == 1 && host.destination == .dashboard, "Screen off missed")
            try save("sidebar-screen-off")
            try await tap("sidebar.settings")
            try check(host.destination == .settings && requests == 1, "Settings hit screen off")
            try await toolbar("Monitor")
            try check(monitors == 2 && host.destination == .settings, "Toolbar monitor action")
            try await tap("settings.privacy")
            try check(host.dashboard.hideProcessNames, "Hide process names before showing dashboard")
            try await tap("settings.privacy")
            try check(!host.dashboard.hideProcessNames, "Restore name choice")
            try await tap("sidebar.dashboard")
            try check(host.destination == .dashboard, "Dashboard missed after screen off")
            print("sidebar screen off and settings OK")
            host.searchText = "UU"
            settle(window)
            try save("search")
            try await tap("result.awake")
            try check(
                host.destination == .tool("awake") && window.title == "屏幕管理" && host.searchText.isEmpty,
                "Search routing")
            try await toolbar("Back")
            try check(host.destination == .dashboard, "Native Back")
            try await toolbar("Forward")
            try check(host.destination == .tool("awake"), "Native Forward")
            try check(
                !awake.lid.enabled && awake.remote.enabled && awake.remote.status == .idle, "Display defaults")
            try await tap("tab.awake.automation")
            try await tap("awake.lid")
            try check(awake.lid.enabled && !awake.isEnabled, "Lid switch did not act independently")
            try save("lid-enabled")
            try await tap("awake.lid")
            try check(!awake.lid.enabled && !awake.isEnabled, "Lid switch did not turn off")
            print("lid display default off, independent toggle and reset OK")
            try await tap("awake.remote")
            try check(!awake.remote.enabled && !awake.isEnabled && !awake.lid.enabled, "UU switch isolation")
            try await tap("awake.remote")
            try check(awake.remote.enabled && !awake.isEnabled && !awake.lid.enabled, "UU switch restore")
            print("UU display default on, independent toggle and reset OK")
            host.searchText = "UU 镜像"
            settle(window)
            try await tap("result.awake")
            _ = try locate("awake.builtin", in: window)
            try await tap("disclose.awake.displayProfile")
            try await tap("tab.awake.custom")
            _ = try locate("awake.custom", in: window)
            try await tap("tab.awake.until")
            _ = try locate("awake.until", in: window)
            try await tap("tab.awake.timer")
            try check(
                !awake.isEnabled && awake.remote.enabled, "Inspecting timer or display options started an action")
            try await tap("awake.minutes.15")
            try await tap("awake.begin")
            try check(awake.isEnabled && awake.lastMinutes == 15 && awake.remote.enabled, "Duration start")
            try await tap("awake.finish")
            try check(!awake.isEnabled, "Duration end")
            try await tap("related.clipboard")
            try check(host.destination == .tool("clipboard"), "Related clipboard")
            let initialEnabled = clipboard.isEnabled
            try await tap("clip.auto")
            try check(clipboard.isEnabled != initialEnabled, "Clipboard toggle")
            try await tap("clip.auto")
            try check(clipboard.isEnabled == initialEnabled, "Clipboard reset")
            try await tap("tab.clip.rules")
            try await tap("tab.clip.channel")
            try await tap("tab.clip.sync")
            try check(clipboard.isEnabled == initialEnabled, "Changing clipboard tabs altered rules")
            try await tap("related.events")
            try check(
                host.destination == .activity && host.activitySource == "clipboard", "Related activity filter")
            try await toolbar("Back")
            try check(host.destination == .tool("clipboard"), "Activity back")
            try await toolbar("Forward")
            try check(host.activitySource == "clipboard", "Activity forward lost filter")
            print("search, history, native navigation, clipboard and timer OK")
            try await tap("sidebar.campus")
            try check(host.destination == .tool("campus") && !campus.showAccount, "Opening campus ran an action")
            _ = try locate("campus.account", in: window)
            _ = try locate("campus.http", in: window)
            let clearOnLimit = campus.settings.clearsFullList
            host.searchText = "认证窗口"
            settle(window)
            try await tap("result.campus")
            _ = try locate("campus.clearOnLimit", in: window)
            try await tap("tab.campus.access")
            _ = try locate("campus.account", in: window)
            try check(
                clearOnLimit == campus.settings.clearsFullList && !campus.showAccount,
                "Connection disclosure changed campus settings")
            let initialWatch = watch.settings
            host.searchText = "预警条件"
            settle(window)
            try await tap("result.resources")
            try check(host.destination == .tool("resources"), "Alert search")
            try await Task.sleep(for: .milliseconds(250))
            _ = try locate("watch.rule.disk", in: window)
            try save("watch-rules")
            try await tap("disclose.watch.rules")
            try check((try? locate("watch.rule.disk", in: window)) == nil, "Hidden rules still exposed")
            try await tap("disclose.watch.services")
            try check(initialWatch == watch.settings && watch.sampleCount == 0, "Disclosure changed watch state")
            try await tap("sidebar.scenes")
            let scene = host.registry.module("scenes") as? SceneTool
            let previous = scene?.isEnabled
            try await tap("tab.scene.energy")
            try await tap("disclose.scene.battery")
            try await tap("tab.scene.restore")
            try await tap("tab.scene.overview")
            try check(previous == scene?.isEnabled && requests == 1, "Power disclosure side effect")
            print("campus, alert lookup and server disclosure OK")
            try await tap("sidebar.network")
            let lines = network.lines
            let initial = lines.status
            try check((try? locate("net.line.iphone", in: window)) == nil, "Line change exposed on overview")
            try await tap("tab.net.lines")
            try await tap("net.line.iphone")
            try check(lines.selected?.kind == .iphone && lines.status == initial, "Selecting edited the order")
            try save("network-select-phone")
            try await tap("net.cancel")
            try check(lines.pending == nil && lines.status == initial, "Selection cancellation")
            try await tap("net.line.wifi")
            try check(lines.canApply && lines.selected?.kind == .wifi, "Wi-Fi not selected")
            try await tap("net.apply")
            try check(lines.status?.lines.preferred?.kind == .wifi && lines.canRestore, "Apply control failed")
            try check(network.report == nil && !network.running, "Stale or unsolicited diagnosis")
            try save("network-restore")
            try await tap("net.restore")
            try check(lines.status == initial, "Restore did not recover original order")
            print("network line selection, cancel, apply, diagnostic invalidation and restore OK")
            let service = network.access
            guard service.simulated && service.state == .off else {
                throw RenderError.invalidLayout("Network service check requires isolation")
            }
            try await tap("net.authorize")
            try check(service.state == .approval && !service.busy, "Registration must not imply approval")
            try save("access-approval")
            try await tap("net.approve")
            try check(service.state == .approval, "Settings did not wait for consent")
            try await tap("net.withdraw")
            try check(service.state == .off, "Withdraw pending request")
            service.loadFixture("access-enabled")
            settle(window)
            try save("access-enabled")
            try await tap("net.disable")
            try check(
                service.state == .off && lines.status == initial && !network.running,
                "Disable must preserve order and leave the diagnostic idle")
            try check(host.registry.layout == layout && requests == 1, "Menu or screen off changed unexpectedly")
            print("network service fixture registration, user consent, withdrawal and disable OK")
        }
    }
#endif
