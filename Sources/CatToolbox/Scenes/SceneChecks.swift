#if DEBUG
    import SwiftUI
    import ToolboxKit

    extension Capture {
        /// Exercises the real non-activating window, with rendering and actions
        /// isolated to the preview host. System commands never run from a fixture.
        static func checkScenes(host: Host, folder: URL) async throws {
            guard host.preview, let scene = host.registry.module(SceneTool.info.id) as? SceneTool,
                scene.preview, scene.isEnabled
            else { throw RenderError.unavailable }
            host.popoverVisible = true
            let pinned = host.registry.layout.visible
            for (name, style) in [("light", InterfaceStyle.light), ("dark", .dark)] {
                host.setAppearance(style)
                NSApp.appearance = style.appearance
                try panel(
                    host: host, style: style, available: 724,
                    out: folder.appendingPathComponent("all-\(name).png"))
                try panel(
                    host: host, style: style, available: 700,
                    out: folder.appendingPathComponent("dense-\(name).png"))
                for id in pinned where id != scene.descriptor.id { host.togglePin(id, value: false) }
                try panel(
                    host: host, style: style, available: 700,
                    out: folder.appendingPathComponent("quick-\(name).png"))
                try panel(
                    host: host, style: style, available: 320, solid: true,
                    out: folder.appendingPathComponent("short-\(name).png"))
                for id in pinned { host.togglePin(id, value: true) }
                let page = scene.detailView().frame(width: 630).padding(24)
                    .background(WindowWash())
                    .environment(\.inSettings, true)
                    .environment(\.locale, Locale(identifier: "zh-Hans-CN"))
                    .environment(\.colorScheme, style == .dark ? .dark : .light)
                    .environment(\.catStaticPreview, true)
                let view = NSHostingView(rootView: page)
                try standalone(
                    view, style: style, size: view.fittingSize,
                    out: folder.appendingPathComponent("full-\(name).png"))
            }
            // Exercise the new grouped layout with every built-in pinned. It must
            // remain directly accessible without changing the user's layout.
            for available: CGFloat in [724, 700] {
                host.popoverVisible = true
                let all = makeControlWindow(host: host, height: available)
                defer { all.close() }
                var allRequests = 0
                var allPages = [Destination]()
                host.turnOffDisplay = { allRequests += 1 }
                host.show = { if let page = $0 { allPages.append(page) } }
                try presentForLayout(all)
                try await Task.sleep(for: .milliseconds(260))
                settle(all)
                let row = try quickPosition(host, "scenes", 34)
                guard pinned.count == 6,
                    host.toolGroups().first?.tools.first?.descriptor.id == scene.descriptor.id,
                    all.frame.height < available, all.frame.height > 500, !all.hasShadow,
                    (host.controlFrames["network"]?.maxY ?? .infinity) < all.frame.height
                        - ToolMetrics.quickFooter
                else { throw RenderError.invalidLayout("Scene full panel \(all.frame)") }
                if available == 724 {
                    guard let left = host.controlFrames["clipboard"], let right = host.controlFrames["campus"],
                        let big = host.controlFrames["scenes"], let small = host.controlFrames["resources"],
                        let network = host.controlFrames["network"],
                        left.maxX + 9 <= right.minX, abs(left.minY - right.minY) < 1,
                        big.maxX + 9 <= small.minX, big.width > small.width, big.height == small.height,
                        let clipboard = host.registry.module("clipboard") as? ClipboardTool, clipboard.simulated
                    else { throw RenderError.invalidLayout("Grouped control geometry \(host.controlFrames)") }
                    let original = all.frame
                    let rules = clipboard.rules
                    try await clickFixture(all, x: left.maxX - 20, y: left.midY)
                    try await Task.sleep(for: .milliseconds(400))
                    settle(all)
                    guard host.expandedQuickTool == "clipboard", all.frame.height > original.height + 80,
                        all.frame.height <= available, abs(original.maxY - all.frame.maxY) <= 1,
                        host.controlFrames["campus"] == right,
                        let moved = host.controlFrames["network"], moved.minY > network.minY + 80,
                        moved.maxY < all.frame.height - ToolMetrics.quickFooter,
                        clipboard.rules == rules, !all.hasShadow
                    else {
                        throw RenderError.invalidLayout(
                            "Grouped disclosure layout: \(all.frame) \(host.controlFrames)")
                    }
                    try await clickFixture(all, x: left.maxX - 20, y: left.midY)
                    try await Task.sleep(for: .milliseconds(400))
                    settle(all)
                    guard host.expandedQuickTool == nil, all.frame == original,
                        host.controlFrames["network"] == network, clipboard.rules == rules,
                        scene.isEnabled, allRequests == 0, allPages.isEmpty
                    else { throw RenderError.invalidLayout("Closing grouped clipboard") }
                    print("independent large and small glass cards, grouped disclosure and stable top edge OK")
                }
                try await clickFixture(all, x: 185, y: row)
                guard !scene.isEnabled && allRequests == 0 && allPages.isEmpty else {
                    throw RenderError.invalidLayout("Scene full panel disable \(all.frame)")
                }
                try await clickFixture(all, x: 185, y: row)
                try await clickFixture(all, x: 164, y: all.frame.height - 26)
                try await clickFixture(all, x: 85, y: row)
                guard scene.isEnabled && allRequests == 1 && allPages == [.tool("scenes")],
                    !all.isKeyWindow, host.registry.layout.visible == pinned
                else { throw RenderError.invalidLayout("Scene full panel hit targets \(all.frame)") }
                print("scene six-card panel switch, immediate display and settings OK", all.frame.height)
            }
            host.popoverVisible = true
            for id in pinned where id != scene.descriptor.id { host.togglePin(id, value: false) }
            var requests = 0
            var destinations = [Destination]()
            host.show = { if let page = $0 { destinations.append(page) } }
            host.turnOffDisplay = { requests += 1 }
            let window = makeControlWindow(host: host)
            defer { window.close() }
            try presentForLayout(window)
            func check(_ ok: Bool, _ label: String) throws {
                guard ok && !window.isKeyWindow else { throw RenderError.invalidLayout("Scene " + label) }
            }
            try await clickFixture(window, x: 309, y: quickPosition(host, "scenes", 27))
            try check(!scene.isEnabled && requests == 0 && destinations.isEmpty, "disable")
            try await clickFixture(window, x: 309, y: quickPosition(host, "scenes", 27))
            try check(scene.isEnabled && requests == 0 && destinations.isEmpty, "enable")
            try await clickFixture(window, x: 164, y: window.frame.height - 26)
            try check(scene.isEnabled && requests == 1 && destinations.isEmpty, "display")
            try await clickFixture(window, x: 100, y: quickPosition(host, "scenes", 27))
            try await clickFixture(window, x: 57, y: quickPosition(host, "scenes", 27))
            try check(destinations == [.tool("scenes"), .tool("scenes")] && requests == 1, "details")
            host.togglePin("scenes", value: false)
            window.close()
            try check(scene.isEnabled, "hidden card")
            print("scene switch, manual display, details, hidden card and dismissal OK")
            host.destination = .tool("scenes")
            host.windowVisible = true
            let detail = AppDelegate.makeWindow(host: host, staticPreview: true)
            defer {
                detail.orderOut(nil)
                detail.close()
            }
            try presentForLayout(detail)
            try await press("scene.toggle", in: detail)
            try check(!scene.isEnabled && requests == 1, "main switch")
            try await press("scene.toggle", in: detail)
            try check(scene.isEnabled, "main reset")
            try await press("scene.off", in: detail)
            try check(requests == 2 && scene.isEnabled, "main display")
            print("scene detail controls and shared state OK")
        }
    }
#endif
