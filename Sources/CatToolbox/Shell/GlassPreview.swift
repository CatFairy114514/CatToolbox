#if DEBUG
    import AppKit
    import SwiftUI

    /// The backdrop, the controls and their parent window all belong to the preview
    /// process. No desktop capture or screen permission is needed by the application.
    private struct GlassWallpaper: View {
        let dark: Bool
        let green: Bool
        var body: some View {
            ZStack {
                if green {
                    LinearGradient(
                        colors: [Color(rgb: 0x5e7831), Color(rgb: 0xc1dc75), Color(rgb: 0x638541)],
                        startPoint: .topLeading, endPoint: .bottomTrailing)
                    ForEach(0..<9) { index in
                        RoundedRectangle(cornerRadius: 20)
                            .strokeBorder(Color.black.opacity(0.19), lineWidth: 11)
                            .frame(width: 400, height: 102)
                            .rotationEffect(.degrees(17))
                            .offset(x: -32, y: CGFloat(index - 4) * 115)
                    }
                } else {
                    ControlBackdrop(dark: dark)
                    Ellipse().fill(Color.indigo.opacity(0.3))
                        .frame(width: 480, height: 320).rotationEffect(.degrees(-26)).offset(x: -120, y: 160)
                    Ellipse().fill(Color.cyan.opacity(0.35))
                        .frame(width: 380, height: 200).rotationEffect(.degrees(-26)).offset(x: 106, y: 211)
                }
            }.clipped()
        }
    }

    extension Capture {
        static func glassPreview(host: Host, folder: URL) async throws {
            guard host.preview else { throw RenderError.unavailable }
            let args = CommandLine.arguments
            let style: InterfaceStyle = args.contains("--light") ? .light : .dark
            host.setAppearance(style)
            NSApp.appearance = style.appearance
            host.popoverVisible = true
            if args.contains("--expanded") { host.expandedQuickTool = "clipboard" }
            let available: CGFloat = args.contains("--short") ? 340 : 724
            let panel = QuickPanel(host: host, availableHeight: available)
            let size = NSHostingView(rootView: panel).fittingSize
            let rect = NSRect(x: 50, y: 50, width: size.width + 64, height: ceil(size.height) + 64)
            let preview = NSHostingView(
                rootView:
                    panel.frame(width: rect.width, height: rect.height)
                    .background { GlassWallpaper(dark: style == .dark, green: args.contains("--green")) }
                    .environment(\.colorScheme, style == .dark ? .dark : .light)
            )
            let window = NSPanel(
                contentRect: rect, styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.ignoresMouseEvents = true
            window.hasShadow = false
            window.hidesOnDeactivate = false
            window.appearance = style.appearance
            window.isExcludedFromWindowsMenu = true
            window.level = NSWindow.Level(rawValue: NSWindow.Level.normal.rawValue - 1)
            preview.sizingOptions = []
            window.contentView = preview
            window.orderBack(nil)
            defer {
                window.orderOut(nil)
                window.close()
                host.popoverVisible = false
            }
            settle(window)
            try await Task.sleep(for: .milliseconds(400))
            guard window.isVisible, !window.isKeyWindow, window.windowNumber > 0 else {
                throw RenderError.invalidLayout("Unexpected preview window")
            }
            try String(window.windowNumber).write(
                to: folder.appendingPathComponent("preview-window"),
                atomically: true, encoding: .utf8)
            for _ in 0..<75 {
                if FileManager.default.fileExists(atPath: folder.appendingPathComponent("complete").path) {
                    break
                }
                try await Task.sleep(for: .milliseconds(80))
            }
        }
    }
#endif
