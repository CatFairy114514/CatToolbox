#if DEBUG
    import AppKit
    import SwiftUI

    // An occluded NSHostingView is not guaranteed a display pass for a
    // compositor-only animation. A tiny, decorative invalidation at each sample
    // keeps both hosting views in sync without polling outside the exporter.
    @MainActor @Observable final class ExportClock {
        static let shared = ExportClock()
        var frame = 0
    }
    struct ExportMarker: View {
        var body: some View {
            if CommandLine.arguments.contains("--motion-film") {
                Color.primary.opacity(0.00001 * Double(ExportClock.shared.frame % 2))
                    .frame(width: 1, height: 1)
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
        }
    }

    extension Capture {
        /// Only the pre-configured, synthetic host may be recorded. No display
        /// capture APIs, global input, production timers, network commands or audio.
        static func recordInteractions(host: Host, folder: URL) async throws {
            guard Bundle.main.bundleIdentifier == "local.fairycat.CatToolbox.preview",
                host.preview, host.dashboard.preview,
                let timer = host.registry.module("awake") as? AwakeTool, !timer.isEnabled,
                let network = host.registry.module("network") as? NetworkTool, network.lines.isFixture,
                !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            else { throw RenderError.unavailable }
            // A completely transparent test window may otherwise enter App Nap
            // mid-export, pausing SwiftUI while the file writer continues.
            let activity = ProcessInfo.processInfo.beginActivity(
                options: [.userInitiatedAllowingIdleSystemSleep],
                reason: "Exporting local tool window frames")
            defer { ProcessInfo.processInfo.endActivity(activity) }
            let dark = CommandLine.arguments.contains("--night")
            let style: InterfaceStyle = dark ? .dark : .light
            host.setAppearance(style)
            NSApp.appearance = style.appearance
            host.setAnimate(true)
            host.windowVisible = true
            host.destination = .tool("awake")
            let window = AppDelegate.makeWindow(host: host)
            defer {
                host.windowVisible = false
                window.close()
            }
            try presentForLayout(window)
            guard let frame = window.contentView?.superview, window.alphaValue == 0,
                !window.isKeyWindow, window.ignoresMouseEvents
            else { throw RenderError.unavailable }
            var steps: [(Int, String)] = [
                (36, "awake.minutes.120"), (88, "awake.minutes.15"), (104, "awake.minutes.60"),
                (159, "tab.awake.automation"), (210, "disclose.awake.displayProfile"),
                (276, "sidebar.network"), (338, "tab.net.lines"), (399, "sidebar.scenes"),
                (453, "tab.scene.energy"), (512, "sidebar.dashboard"),
                (593, "card.CPU"), (661, "select.内存"), (728, "board.overview"),
            ]
            let short = CommandLine.arguments.contains("--short")
            if short {
                steps = [
                    (28, "sidebar.dashboard"), (90, "card.CPU"), (149, "select.内存"), (209, "board.overview"),
                ]
            }
            let fps = 60.0
            let until = short ? 251 : 807
            let frameDuration = 1 / (fps * Motion.rate)
            let images = folder.appendingPathComponent("frames", isDirectory: true)
            try FileManager.default.createDirectory(at: images, withIntermediateDirectories: true)
            let output = folder.appendingPathComponent("timing.tsv")
            var timing = ""
            var destination: CGRect?
            try await Task.sleep(for: .seconds(0.8 / Motion.rate))
            let origin = CACurrentMediaTime()
            var previous = origin
            var worst = 0.0
            for index in 0..<until {
                let target = origin + Double(index) * frameDuration
                let delta = target - CACurrentMediaTime()
                if delta > 0 { try await Task.sleep(for: .seconds(delta)) }
                guard !window.isKeyWindow, window.alphaValue == 0, window.ignoresMouseEvents,
                    host.preview, host.dashboard.preview
                else { throw RenderError.unavailable }
                if let step = steps.first(where: { $0.0 == index + 7 }) {
                    let rect = try locate(step.1, in: window)
                    destination = rect
                    timing += "move\t\(step.0)\t\(rect.midX)\t\(rect.midY)\t\(step.1)\n"
                    print("target", step.1, rect)
                }
                if let rect = destination {
                    for (down, event) in [
                        (7, NSEvent.EventType.mouseMoved), (5, .leftMouseDown), (0, .leftMouseUp),
                    ] {
                        if steps.contains(where: { $0.0 == index + down }) {
                            try localPointer(event, rect.midX, rect.midY, in: window)
                        }
                    }
                }
                let now = CACurrentMediaTime()
                worst = max(worst, now - previous)
                previous = now
                ExportClock.shared.frame = index
                await Task.yield()
                window.displayIfNeeded()
                CATransaction.flush()
                try autoreleasepool {
                    guard let image = frame.bitmapImageRepForCachingDisplay(in: frame.bounds) else {
                        throw RenderError.unavailable
                    }
                    frame.cacheDisplay(in: frame.bounds, to: image)
                    guard let bytes = image.representation(using: .jpeg, properties: [.compressionFactor: 0.99])
                    else { throw RenderError.unavailable }
                    let name = String(format: "%04d.jpg", index)
                    try bytes.write(to: images.appendingPathComponent(name))
                    timing +=
                        "frame\t\(index)\t\((now - origin) * Motion.rate)\t\(image.pixelsWide)\t\(image.pixelsHigh)\n"
                }
                if index % 60 == 0 {
                    print("sample", index, "largest sampling interval", Int(worst * Motion.rate * 1000), "ms")
                    try timing.write(to: output, atomically: true, encoding: .utf8)
                }
            }
            try timing.write(to: output, atomically: true, encoding: .utf8)
            guard !timer.isEnabled, !network.running,
                host.destination == .dashboard, !host.inspecting
            else { throw RenderError.invalidLayout("Unexpected final state in film") }
            print("Isolated fixture movie frames OK", until, worst * Motion.rate)
        }

        static func localPointer(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat, in window: NSWindow)
            throws
        {
            guard window.alphaValue == 0, window.ignoresMouseEvents, !window.isKeyWindow,
                let e = NSEvent.mouseEvent(
                    with: type, location: .init(x: x, y: window.frame.height - y),
                    modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 1,
                    clickCount: type == .mouseMoved ? 0 : 1,
                    pressure: type == .leftMouseDown || type == .leftMouseDragged ? 1 : 0)
            else { throw RenderError.unavailable }
            window.sendEvent(e)
        }
    }
#endif
