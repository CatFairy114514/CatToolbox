#if DEBUG
    import AppKit
    import SwiftUI

    extension Capture {
        /// Read the rendered thumb, not the bound value. Updating the selection
        /// alone cannot pass this check. The strip is inside our own fixture window.
        private static func thumb(_ frame: NSView, strip: CGRect) throws -> Double {
            guard let window = frame.window, window.alphaValue == 0 else { throw RenderError.unavailable }
            let local = NSRect(
                x: strip.minX, y: window.frame.height - strip.maxY, width: strip.width,
                height: strip.height)
            let area = frame.convert(local, from: nil).integral
            guard let image = frame.bitmapImageRepForCachingDisplay(in: area) else {
                throw RenderError.unavailable
            }
            frame.cacheDisplay(in: area, to: image)
            let scale = CGFloat(image.pixelsWide) / area.width
            var best: (Double, Int) = (-1, 0)
            for x in 0..<image.pixelsWide {
                let y = image.pixelsHigh / 2 + Int(4.7 * scale)
                guard let color = image.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                let blue = color.blueComponent - max(color.redComponent, color.greenComponent)
                if blue > 0.25 {
                    best.0 += Double(x)
                    best.1 += 1
                }
            }
            guard best.1 > 0 else { throw RenderError.invalidLayout("Missing duration thumb") }
            return (best.0 + 1) / Double(best.1) / scale
        }

        static func checkMotion(host: Host, folder: URL) async throws {
            guard host.preview, host.dashboard.preview, let awake = host.registry.module("awake") as? AwakeTool,
                !awake.isEnabled, let net = host.registry.module("network") as? NetworkTool, net.lines.isFixture
            else { throw RenderError.unavailable }
            host.setAppearance(.light)
            NSApp.appearance = InterfaceStyle.light.appearance
            host.windowVisible = true
            host.setAnimate(true)
            host.destination = .tool("awake")
            let window = AppDelegate.makeWindow(host: host)
            defer {
                host.windowVisible = false
                window.close()
            }
            try presentForLayout(window)
            guard let frame = window.contentView?.superview, window.alphaValue == 0,
                !window.isKeyWindow
            else { throw RenderError.unavailable }
            func require(_ condition: Bool, _ reason: String) throws {
                guard condition else { throw RenderError.invalidLayout("Motion: " + reason) }
            }
            func tap(_ key: String, hold: Int = 31) async throws {
                let rect = try locate(key, in: window)
                try localPointer(.mouseMoved, rect.midX, rect.midY, in: window)
                try localPointer(.leftMouseDown, rect.midX, rect.midY, in: window)
                try await Task.sleep(for: .milliseconds(hold))
                try localPointer(.leftMouseUp, rect.midX, rect.midY, in: window)
            }
            try await Task.sleep(for: .milliseconds(650))
            let strip = try locate("awake.scale", in: window)
            func move(_ minutes: Int, animated: Bool, note: String) async throws {
                let before = try thumb(frame, strip: strip)
                let key = "awake.minutes.\(minutes)"
                let expected = try locate(key, in: window).midX - strip.minX
                try await tap(key)
                var positions: [Double] = []
                let start = CACurrentMediaTime()
                repeat {
                    try await Task.sleep(for: .milliseconds(14))
                    window.displayIfNeeded()
                    CATransaction.flush()
                    positions.append(try thumb(frame, strip: strip))
                } while CACurrentMediaTime() - start < 0.68
                let middle = Set(
                    positions.filter {
                        $0 > min(before, expected) + 3 && $0 < max(before, expected) - 3
                    }.map { Int($0.rounded()) })
                print(note, "x", Int(before), "→", Int(expected), "samples", positions.map { Int($0.rounded()) })
                try require(abs((positions.last ?? -1) - expected) < 3, "Thumb did not settle at \(minutes)")
                try require(
                    animated ? middle.count >= 2 : middle.isEmpty, "Unexpected intermediate positions \(note)")
                print("thumb", note, middle.count, "intermediate positions OK")
            }
            let enabled = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            try await move(120, animated: enabled, note: "system")
            host.setAnimate(false)
            try await Task.sleep(for: .milliseconds(80))
            try await move(15, animated: false, note: "preference-off")
            host.setAnimate(true)
            host.fixtureReduceMotion = true
            try await Task.sleep(for: .milliseconds(80))
            try await move(60, animated: false, note: "reduce-motion")
            host.fixtureReduceMotion = false
            try await Task.sleep(for: .milliseconds(90))
            let first = try locate("awake.minutes.15", in: window)
            let end = try locate("awake.minutes.120", in: window)
            try localPointer(.mouseMoved, first.midX, strip.midY, in: window)
            try localPointer(.leftMouseDown, first.midX, strip.midY, in: window)
            try await Task.sleep(for: .milliseconds(60))
            for step in 0...14 {
                let x = first.midX + (end.midX - first.midX) * Double(step) / 14
                try localPointer(.leftMouseDragged, x, strip.midY, in: window)
                try await Task.sleep(for: .milliseconds(18))
            }
            try localPointer(.leftMouseUp, end.midX - 5, strip.midY, in: window)
            try await Task.sleep(for: .milliseconds(470))
            let position = try thumb(frame, strip: strip) + strip.minX
            print("drag result", first, strip, end, position)
            try write(frame, to: folder.appendingPathComponent("drag.png"))
            try require(abs(position - end.midX) < 3, "Drag did not settle")
            try require(!awake.isEnabled, "Drag began an active timer")
            try await tap("awake.minutes.15")
            try await Task.sleep(for: .milliseconds(75))
            try await tap("awake.minutes.60")
            try await Task.sleep(for: .milliseconds(560))
            try await tap("awake.begin")
            try await Task.sleep(for: .milliseconds(440))
            try require(awake.isEnabled && awake.lastMinutes == 60, "Wrong duration after reversal")
            try await tap("awake.finish")
            try await Task.sleep(for: .milliseconds(460))
            try require(
                !awake.isEnabled && awake.remote.enabled && !awake.lid.enabled, "Timer changed display policy")
            print("duration drag, reverse mid-spring, timer start/stop and UU isolation OK")
            try await tap("tab.awake.automation")
            try await Task.sleep(for: .milliseconds(480))
            let key = "disclose.awake.displayProfile"
            for _ in 0..<3 {
                try await tap(key)
                try await Task.sleep(for: .milliseconds(88))
            }
            try await Task.sleep(for: .milliseconds(600))
            _ = try locate("awake.builtin", in: window)
            try write(frame, to: folder.appendingPathComponent("motion-display.png"))
            try await tap(key)
            try await Task.sleep(for: .milliseconds(500))
            try require(
                (try? locate("awake.builtin", in: window)) == nil, "Hidden disclosure remained interactive")
            for item in ["network", "scenes", "dashboard", "awake", "network"] {
                try await tap("sidebar." + item)
                try await Task.sleep(for: .milliseconds(70))
            }
            try await Task.sleep(for: .milliseconds(720))
            try require(host.destination == .tool("network") && !net.running, "Fast sidebar route")
            _ = try locate("net.diagnose", in: window)
            try require((try? locate("awake.begin", in: window)) == nil, "Old page still present")
            try await tap("tab.net.lines")
            try await Task.sleep(for: .milliseconds(480))
            _ = try locate("net.line.wifi", in: window)
            try require(net.lines.pending == nil, "Opening preferences changed network")
            print("interrupted disclosure, rapid cross-group navigation, hit testing and final page OK")
            try await tap("sidebar.dashboard")
            try await Task.sleep(for: .milliseconds(810))
            try await tap("card.CPU")
            try await Task.sleep(for: .milliseconds(650))
            _ = try locate("select.内存", in: window)
            try await tap("select.内存")
            try await Task.sleep(for: .milliseconds(620))
            try require(host.inspecting && host.dashboard.metric == .memory, "Metric selection")
            try await tap("board.overview")
            try await Task.sleep(for: .milliseconds(730))
            _ = try locate("card.网络", in: window)
            try require(!host.inspecting && !window.isKeyWindow, "Overview or key window")
            print("animated dashboard overview, trend and return OK")
        }
    }
#endif
