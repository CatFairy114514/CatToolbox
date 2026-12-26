#if DEBUG
    import AppKit
    import ToolboxKit

    extension Capture {
        /// Exercise the responder chain inside our own invisible window. No system events or live layout.
        static func checkSidebar(folder: URL) async throws {
            for fixture in ["ready", "many"] {
                let dir = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                defer { try? FileManager.default.removeItem(at: dir) }
                let host = Host(directory: dir, mock: fixture)
                host.setAppearance(.light)
                host.setArrangement(.custom)
                NSApp.appearance = InterfaceStyle.light.appearance
                host.togglePin("campus", value: false)
                host.windowVisible = true
                let window = AppDelegate.makeWindow(host: host, staticPreview: true)
                defer {
                    window.orderOut(nil)
                    window.close()
                }
                if fixture == "many" {
                    window.setFrame(NSRect(origin: .zero, size: ToolMetrics.minimumSize), display: false)
                }
                try presentForLayout(window)
                func findPointer(_ view: NSView) -> SidebarPointerView? {
                    if let pointer = view as? SidebarPointerView { return pointer }
                    for subview in view.subviews {
                        if let result = findPointer(subview) { return result }
                    }
                    return nil
                }
                guard let content = window.contentView, let frame = content.superview,
                    let view = findPointer(content), let viewport = view.actions?.viewport,
                    viewport.height > 0
                else { throw RenderError.invalidLayout("Missing sidebar pointer or viewport") }
                print("sidebar", fixture, view.bounds, viewport)
                let original = host.registry.layout
                var commits = 0
                host.didChangeLayout = { commits += 1 }
                let stride = SidebarLift.stride
                let first = SidebarLift.rowHeight / 2
                func check(_ value: Bool, _ message: String) throws {
                    if !value { throw RenderError.invalidLayout("Sidebar \(fixture): \(message)") }
                }
                func send(_ type: NSEvent.EventType, _ y: CGFloat, x: CGFloat = 62) throws {
                    let point = view.convert(CGPoint(x: x, y: y), to: nil)
                    guard
                        let event = NSEvent.mouseEvent(
                            with: type, location: point, modifierFlags: [],
                            timestamp: ProcessInfo.processInfo.systemUptime,
                            windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1,
                            pressure: type == .leftMouseUp ? 0 : 1)
                    else { throw RenderError.unavailable }
                    window.sendEvent(event)
                }
                func hold(_ y: CGFloat) async throws {
                    try send(.leftMouseDown, y)
                    // Wait for the application to report a lift from the single mouse-down;
                    // do not synthesize a second press when the main thread is laying out.
                    let end = ContinuousClock.now + .seconds(1)
                    while !view.lifted && ContinuousClock.now < end {
                        try await Task.sleep(for: .milliseconds(20))
                    }
                    try check(
                        view.lifted,
                        "Long press failed at \(y), viewport \(String(describing: view.actions?.viewport))")
                }
                try send(.leftMouseDown, first + stride)
                try send(.leftMouseUp, first + stride)
                settle(window)
                try check(host.destination == .tool("campus"), "Single click did not open campus")
                try send(.leftMouseDown, first)
                try send(.leftMouseDragged, first + 15)
                try send(.leftMouseUp, first)
                try check(host.destination == .tool("campus"), "Early movement navigated")
                if fixture == "many" {
                    let edge = viewport.maxY - 5
                    try await hold(first)
                    try send(.leftMouseDragged, edge)
                    // Wait for measured scroll progress. A fixed delay can elapse
                    // while SwiftUI is still laying out the long list on a busy Mac.
                    let end = ContinuousClock.now.advanced(by: .seconds(3))
                    while (view.actions?.viewport.minY ?? 0) < 3 * stride, ContinuousClock.now < end {
                        try await Task.sleep(for: .milliseconds(25))
                    }
                    let offset = view.actions?.viewport.minY ?? 0
                    try check(offset >= 3 * stride, "Edge scroll only reached \(offset) points")
                    let target = Int(((edge + offset - first) / stride).rounded())
                    try send(.leftMouseUp, edge + offset)
                    settle(window)
                    let index = host.registry.layout.order.firstIndex(of: "clipboard") ?? -1
                    try check(
                        index == target && CGFloat(index) * stride > viewport.maxY && commits == 1,
                        "Scroll \(offset), expected row \(target), got \(index), saves \(commits)")
                    host.destination = .tool("example-12")
                    try await Task.sleep(for: .milliseconds(350))
                    let visibleEnd = view.actions?.viewport.maxY ?? 0
                    try check(visibleEnd + 1 >= view.bounds.height, "Last selected tool not visible")
                    print("sidebar edge scroll and offscreen navigation OK", offset, index)
                    host.destination = .dashboard
                    host.setArrangement(.categories)
                    settle(window)
                    for target in ["example-12", "network", "scenes"] {
                        host.destination = .tool(target)
                        try await Task.sleep(for: .milliseconds(240))
                        settle(window)
                        guard let row = host.fixtureSidebarFrames[target], host.fixtureSidebarHeight > 0,
                            row.minY >= -1, row.maxY <= host.fixtureSidebarHeight + 1
                        else {
                            throw RenderError.invalidLayout(
                                "Grouped sidebar \(target) outside \(host.fixtureSidebarHeight) at \(String(describing: host.fixtureSidebarFrames[target]))"
                            )
                        }
                    }
                    print("grouped sidebar navigation to last extension and built-in tools OK")
                    continue
                }
                try await hold(first)
                try send(.leftMouseDragged, first + stride, x: view.bounds.maxX + 12)
                try send(.leftMouseUp, first + stride, x: view.bounds.maxX + 12)
                try await hold(first)
                try send(.leftMouseDragged, first + 2 * stride)
                guard
                    let escape = NSEvent.keyEvent(
                        with: .keyDown, location: .zero, modifierFlags: [],
                        timestamp: ProcessInfo.processInfo.systemUptime,
                        windowNumber: window.windowNumber, context: nil, characters: "\u{1b}",
                        charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)
                else { throw RenderError.unavailable }
                NSApp.sendEvent(escape)
                try check(!view.lifted, "Escape did not cancel")
                try send(.leftMouseUp, first + 2 * stride)
                try await hold(first)
                try send(.leftMouseUp, first)
                try await hold(first)
                try send(.leftMouseDragged, first + 2.6 * stride)
                settle(window)
                try check(commits == 0 && original == host.registry.layout, "Premature mutation")
                try write(frame, to: folder.appendingPathComponent("sidebar-drag-light.png"))
                try send(.leftMouseUp, first + 3 * stride)
                settle(window)
                try check(host.registry.layout.order[3] == "clipboard" && commits == 1, "Wrong destination")
                try check(host.destination == .tool("campus"), "Dragged row navigated")
                let reopened = Host(directory: dir, mock: fixture)
                try check(reopened.registry.layout == host.registry.layout, "Reopen lost order")
                try check(reopened.registry.layout.hidden == original.hidden, "Changed quick menu visibility")
                try await hold(first + 3 * stride)
                try send(.leftMouseDragged, first)
                try send(.leftMouseUp, first)
                try check(commits == 2 && host.registry.layout == original, "Reverse move failed")
                print("sidebar press, drag, cancellation, commit, navigation, persistence OK")
            }
        }
    }
#endif
