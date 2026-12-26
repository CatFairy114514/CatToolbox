#if DEBUG
    import AppKit
    import ToolboxKit

    extension Capture {
        static func makeControlWindow(host: Host, height: CGFloat = 700) -> ControlPanelWindow {
            precondition(host.preview)
            let screen = CGRect(x: 0, y: 0, width: 900, height: height + 48)
            let anchor = CGRect(x: 380, y: screen.maxY, width: 26, height: 24)
            // A single host can still have offscreen sizing views from previous renders.
            // Only the panel that will actually receive fixture events may report hit targets.
            host.controlFrames.removeAll()
            host.testedPanelID = UUID()
            host.buildingPanelID = host.testedPanelID
            defer { host.buildingPanelID = nil }
            let window = ControlPanelWindow(host: host, anchor: anchor, visible: screen)
            window.alphaValue = 0
            host.didChangeLayout = { [weak window] in window?.requestMeasure() }
            window.didDismiss = { [weak host] in host?.popoverVisible = false }
            return window
        }

        static func quickPosition(_ host: Host, _ id: String, _ y: CGFloat) throws -> CGFloat {
            guard let bounds = host.controlFrames[id], bounds.height > y, y >= 0 else {
                throw RenderError.invalidLayout(
                    "Missing quick row " + id + " at " + String(describing: host.controlFrames[id]))
            }
            return bounds.minY + y
        }

        static func checkControls(host: Host, folder: URL) async throws {
            guard host.preview, let clipboard = host.registry.module("clipboard") as? ClipboardTool,
                clipboard.simulated, let network = host.registry.module("network") as? NetworkTool,
                network.lines.isFixture, let awake = host.registry.module("awake") as? AwakeTool,
                let watch = host.registry.module("resources") as? ResourceWatchTool, watch.preview
            else { throw RenderError.unavailable }
            host.setArrangement(.custom)
            let layout = host.registry.layout
            let rules = clipboard.rules
            let monitor = host.dashboard
            var opened: [Destination] = []
            var quit = 0
            var screenOff = 0
            host.turnOffDisplay = { screenOff += 1 }
            host.show = { opened.append($0 ?? .dashboard) }
            host.shouldQuit = { quit += 1 }
            host.popoverVisible = true
            let window = makeControlWindow(host: host)
            defer { window.close() }
            try presentForLayout(window)
            func check(_ condition: Bool, _ message: String) throws {
                if !condition { throw RenderError.invalidLayout("Controls: " + message + " \(window.frame)") }
            }
            func click(_ x: CGFloat, _ y: CGFloat) async throws {
                try await clickFixture(window, x: x, y: y)
                try check(!window.isKeyWindow && window.isVisible && host.popoverVisible, "Fixture focus")
            }
            func settled() async throws {
                try await Task.sleep(for: .milliseconds(460))
                settle(window)
            }
            try await settled()
            let start = window.frame
            try check(
                window.styleMask.contains(.nonactivatingPanel) && !window.isOpaque && !window.canBecomeMain
                    && !window.hasShadow && start.height < 600 && host.expandedQuickTool == nil,
                "Incorrect initial panel")
            for (x, metric) in [(74, DashboardMetric.cpu), (175, .memory), (277, .disk)] {
                try await click(CGFloat(x), 85)
                try check(opened.last == .dashboard && monitor.metric == metric, "Meter " + metric.rawValue)
            }
            try await click(255, 32)
            try check(monitor.metric == .network && opened.count == 4, "Traffic link")
            monitor.togglePause()
            settle(window)
            try await click(270, 32)
            try check(!monitor.paused, "Resume")
            opened.removeAll()
            print("control center four metric links and resume OK")
            var origins: [CGFloat] = []
            host.monitorBounds = { origins.append($0.minY) }
            window.frameHistory.removeAll()
            func verifyTop(_ action: String) throws {
                let offset = origins.map { abs($0 - ToolMetrics.quickGap(available: 700)) }.max() ?? 0
                let shift = window.frameHistory.map { abs($0.maxY - start.maxY) }.max() ?? 0
                print(
                    "top trace", action, "header offset", offset, "window shift", shift, "resizes",
                    window.frameHistory.count)
                try check(offset <= 1 && shift <= 1, "Top-edge jump during " + action)
                origins.removeAll()
                window.frameHistory.removeAll()
            }
            try await click(135, quickPosition(host, "clipboard", 30))
            try await settled()
            let expanded = window.frame
            try verifyTop("disclosure")
            try check(
                host.expandedQuickTool == "clipboard" && expanded.height > start.height + 75
                    && start.maxY == expanded.maxY && expanded.height < 700 && rules == clipboard.rules
                    && opened.isEmpty,
                "Inline expansion did not keep the top edge fixed")
            let lidY = try quickPosition(host, "awake", 27)
            try await click(223, lidY)
            try check(
                awake.lid.enabled && !awake.isEnabled && host.expandedQuickTool == "clipboard"
                    && window.frame == expanded && opened.isEmpty, "Expanded lid switch")
            try await click(170, lidY)
            try check(!awake.lid.enabled && !awake.isEnabled, "Expanded lid label")
            try await click(97, quickPosition(host, "clipboard", 85))
            try check(!clipboard.rules.whenControlling && clipboard.rules.whenControlled, "Outbound rule")
            try await click(97, quickPosition(host, "clipboard", 85))
            try await click(251, quickPosition(host, "clipboard", 85))
            try check(clipboard.rules.whenControlling && !clipboard.rules.whenControlled, "Inbound rule")
            try await click(251, quickPosition(host, "clipboard", 85))
            try check(clipboard.rules == rules, "Direction reset")
            let previous = clipboard.feedbackVersion
            try await click(314, quickPosition(host, "clipboard", 126))
            try check(clipboard.feedbackVersion > previous && !clipboard.manual, "Refresh")
            for seconds: Int? in [900, 3600, nil] {
                clipboard.manualPause(seconds: seconds)
                try await settled()
                try check(
                    clipboard.manual && clipboard.isPaused
                        && (clipboard.report.hold.deadline != nil) == (seconds != nil),
                    "Manual pause in the clipboard controls")
                if seconds == 900 {
                    try panel(
                        host: host, style: .light, available: 700,
                        out: folder.appendingPathComponent("expanded-hold-light.png"))
                }
                try await click(237, quickPosition(host, "clipboard", 126))
                try check(!clipboard.manual && !clipboard.isPaused && clipboard.rules == rules, "Resume sync")
            }
            try await settled()
            print("control center refresh, manual pause states and resume button OK")
            try await click(177, quickPosition(host, "network", 76))
            try await settled()
            try check(
                host.expandedQuickTool == "clipboard" && window.frame.height > expanded.height
                    && network.lines.status?.lines.preferred?.kind == .iphone && network.route?.kind == .wifi
                    && opened.isEmpty, "Network buttons after disclosure")
            try await click(230, quickPosition(host, "network", 27))
            try await settled()
            try check(
                window.frame == expanded && !network.lines.canRestore
                    && network.lines.status?.lines.preferred?.kind == .ethernet,
                "Restore after disclosure")
            try verifyTop("pause and network")
            try await click(313, quickPosition(host, "clipboard", 30))
            try await settled()
            try check(host.expandedQuickTool == nil && start == window.frame, "Collapse")
            try verifyTop("collapse")
            for motion in [false, true] {
                host.setAnimate(motion)
                for _ in 0..<2 {
                    try await click(313, quickPosition(host, "clipboard", 30))
                    try await click(313, quickPosition(host, "clipboard", 30))
                }
                try await settled()
                try check(start == window.frame && host.expandedQuickTool == nil, "Repeated disclosure")
                try verifyTop(motion ? "rapid clicks" : "motion off")
            }
            host.monitorBounds = nil
            try await click(41, quickPosition(host, "clipboard", 30))
            try check(!clipboard.isEnabled && host.expandedQuickTool == nil, "Toggle disclosed the row")
            try await click(41, quickPosition(host, "clipboard", 30))
            try check(clipboard.rules == rules && opened.isEmpty, "Toggle reset")
            print(
                "control center collapsed \(Int(start.height)), expanded \(Int(expanded.height)), anchored disclosure, rules and network hit targets OK"
            )
            let minutes = awake.lastMinutes
            try await click(223, quickPosition(host, "awake", 27))
            try check(
                awake.lid.enabled && !awake.isEnabled && minutes == awake.lastMinutes && opened.isEmpty
                    && start == window.frame, "Lid switch started a timer, resized the panel or navigated")
            for (style, name) in [(InterfaceStyle.light, "light"), (.dark, "dark")] {
                try panel(
                    host: host, style: style, available: 700,
                    out: folder.appendingPathComponent("quick-lid-\(name).png"))
            }
            try await click(60, quickPosition(host, "awake", 69))
            let session = awake.session
            try check(session != nil && awake.lastMinutes == 15 && awake.lid.enabled, "Awake shortcut")
            try await click(170, quickPosition(host, "awake", 27))
            try check(!awake.lid.enabled && awake.session == session, "Lid label changed countdown")
            try await click(223, quickPosition(host, "awake", 27))
            try check(
                awake.lid.enabled && awake.session == session && awake.lid.status == "本次常亮结束后生效",
                "Lid toggle ignored active timer")
            try panel(
                host: host, style: .dark, available: 700,
                out: folder.appendingPathComponent("quick-lid-timer-dark.png"))
            try await click(292, quickPosition(host, "awake", 27))
            try check(awake.session == nil && awake.lid.enabled && window.frame == start, "End awake")
            try await click(42, quickPosition(host, "awake", 27))
            try check(awake.isEnabled && awake.lid.enabled, "Timer control changed lid option")
            try await click(42, quickPosition(host, "awake", 27))
            try check(!awake.isEnabled && awake.lid.enabled && opened.isEmpty, "Timer reset")
            try await click(95, quickPosition(host, "awake", 27))
            try await click(292, quickPosition(host, "awake", 27))
            try check(opened == [.tool("awake"), .tool("awake")] && awake.lid.enabled, "Awake detail buttons")
            opened.removeAll()
            print("control center lid label, switch, clipboard disclosure and independent timer OK")
            try await click(98, quickPosition(host, "resources", 27))
            try await click(258, quickPosition(host, "campus", 27))
            let y = window.frame.height - 32
            try await click(147, y)
            try check(
                screenOff == 1 && quit == 0 && awake.lid.enabled && !awake.isEnabled
                    && opened == [.tool("resources"), .tool("campus")], "Screen off did not act independently")
            for x in [56, 213, 266, 321] { try await click(CGFloat(x), y) }
            try check(
                opened == [.tool("resources"), .tool("campus"), .dashboard, .activity, .settings] && quit == 1
                    && screenOff == 1,
                "Paired controls or footer")
            try check(!watch.isEnabled && watch.sampleCount == 0 && layout == host.registry.layout, "Side effect")
            print(
                "control center duration, end, resource and campus details, main window, screen off, activity, settings, quit OK"
            )

            try await click(312, quickPosition(host, "clipboard", 30))
            try await settled()
            try await click(65, quickPosition(host, "clipboard", 126))
            try check(opened.last == .tool("clipboard"), "Detailed settings")
            let escape = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false,
                keyCode: 53)
            guard let escape else { throw RenderError.unavailable }
            window.sendEvent(escape)
            try await Task.sleep(for: .milliseconds(100))
            try check(
                !window.isVisible && !host.popoverVisible && host.expandedQuickTool == nil, "Escape or reset")
            // Only the expanded contents need a scroll view at this height.
            // Exercise both transitions through the viewport boundary.
            host.popoverVisible = true
            let boundary = start.height + 48
            let medium = makeControlWindow(host: host, height: boundary)
            defer { medium.close() }
            try presentForLayout(medium)
            let original = medium.frame
            try check(awake.lid.enabled && !awake.isEnabled, "Lid state lost after dismissal")
            try await clickFixture(medium, x: 223, y: quickPosition(host, "awake", 27))
            try check(!awake.lid.enabled && !awake.isEnabled, "Lid reset after reopening")
            origins.removeAll()
            medium.frameHistory.removeAll()
            host.monitorBounds = { origins.append($0.minY) }
            try await clickFixture(medium, x: 135, y: quickPosition(host, "clipboard", 30))
            try await Task.sleep(for: .milliseconds(380))
            try check(
                original.height < boundary && medium.frame.height == boundary
                    && host.expandedQuickTool == "clipboard",
                "Newly scrollable disclosure")
            try await clickFixture(medium, x: 135, y: quickPosition(host, "clipboard", 30))
            try await Task.sleep(for: .milliseconds(380))
            let drift = origins.map { abs($0 - ToolMetrics.quickGap(available: boundary)) }.max() ?? 0
            try check(
                medium.frame == original && host.expandedQuickTool == nil && drift <= 1
                    && medium.frameHistory.allSatisfy { abs($0.maxY - original.maxY) <= 1 },
                "Transition across scroll boundary")
            print("control center scroll boundary header offset", drift, "OK")
            host.monitorBounds = nil
            medium.close()
            host.popoverVisible = true
            let small = makeControlWindow(host: host, height: 340)
            defer { small.close() }
            try presentForLayout(small)
            try check(small.frame.height == 340 && host.expandedQuickTool == nil, "Short screen bounds")
            try await clickFixture(small, x: 104, y: quickPosition(host, "clipboard", 30))
            try await Task.sleep(for: .milliseconds(350))
            try check(small.frame.height == 340 && host.expandedQuickTool == "clipboard", "Short disclosure")
            try check(!small.isKeyWindow, "Invisible fixture should never take focus")
            small.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification, object: small))
            try await Task.sleep(for: .milliseconds(180))
            try check(
                !small.isVisible && host.expandedQuickTool == nil && !host.popoverVisible, "Key resignation")
            print("control center escape, reset on reopen, short panel and dismissal OK")
            // On a short screen the card may be the first item in a scrolling stack.
            host.shiftTool("awake", by: -1)
            host.shiftTool("awake", by: -1)
            host.popoverVisible = true
            let compact = makeControlWindow(host: host, height: 340)
            defer { compact.close() }
            try presentForLayout(compact)
            let compactLid =
                ToolMetrics.quickHeader(available: 340) + 2 * ToolMetrics.quickGap(available: 340) + 29
            try await clickFixture(compact, x: 223, y: compactLid)
            try check(
                awake.lid.enabled && !awake.isEnabled && compact.frame.height == 340,
                "Compact lid switch after moving card")
            try await clickFixture(compact, x: 170, y: compactLid)
            try check(!awake.lid.enabled && !awake.isEnabled, "Compact lid label")
            host.togglePin("awake", value: false)
            try await Task.sleep(for: .milliseconds(460))
            settle(compact)
            try await clickFixture(compact, x: 149, y: compact.frame.height - 30)
            try check(
                screenOff == 2 && quit == 1 && !awake.lid.enabled && !awake.isEnabled,
                "Screen off unavailable with unpinned timer")
            host.togglePin("awake", value: true)
            print("control center screen off with timer unpinned on short display OK")
            host.shiftTool("awake", by: 1)
            host.shiftTool("awake", by: 1)
            try check(host.registry.layout == layout, "Temporary card order did not reset")
            print("control center compact lid switch and label after reordering OK")
        }
    }
#endif
