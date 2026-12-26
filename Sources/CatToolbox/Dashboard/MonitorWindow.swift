import AppKit
import SwiftUI

#if DEBUG
    /// The host screen can be much smaller than a test fixture. Only transparent test windows
    /// should be permitted to exceed the available desktop during snapshot generation.
    private final class DesktopWindow: NSWindow {
        override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
            if alphaValue == 0 && CommandLine.arguments.contains("--render") { return frameRect }
            return super.constrainFrameRect(frameRect, to: screen)
        }
    }
#else
    private typealias DesktopWindow = NSWindow
#endif

/// The desktop monitor is a regular resizable window. It can occupy the visible desktop without
/// changing Spaces, window levels, display resolution, login items or the main window's frame.
@MainActor
enum MonitorWindow {
    static func make(host: Host, stylePreview: Bool = false) -> NSWindow {
        let window = DesktopWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1240, height: 794),
            styleMask: [.titled, .resizable, .closable, .miniaturizable],
            backing: .buffered, defer: false)
        window.title = host.previewingSystem ? "系统监控 · 独立预览" : "系统监控"
        window.identifier = .init("CatToolbox.Monitor")
        window.titlebarSeparatorStyle = .none
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.isMovableByWindowBackground = true
        window.collectionBehavior = [.fullScreenPrimary]
        window.isRestorable = false
        window.contentMinSize = CGSize(width: 510, height: 400)
        window.appearance = host.preferences.theme.appearance
        window.backgroundColor = .windowBackgroundColor
        let view = NSHostingView(
            rootView:
                CatSurface(host: host, visible: true) {
                    GeometryReader { proxy in
                        DashboardView(host: host, size: proxy.size, monitor: true)
                            .environment(\.contentVisible, host.monitorVisible)
                    }
                    .background(WindowWash())
                }.environment(\.catStaticPreview, stylePreview))
        view.sizingOptions = []
        window.contentView = view
        return window
    }

    static func restoredFrame(_ proposed: NSRect?, inside safe: NSRect) -> NSRect {
        let proposed = proposed.flatMap { $0.width >= 510 && $0.height >= 400 ? $0 : nil }
        let width = min(safe.width, proposed?.width ?? max(510, min(1220, 0.81 * safe.width)))
        let height = min(safe.height, proposed?.height ?? max(434, min(810, 0.81 * safe.height)))
        let x = proposed?.minX ?? (safe.midX - width / 2)
        let y = proposed?.minY ?? (safe.midY - height / 2)
        return NSRect(
            x: max(safe.minX, min(x, safe.maxX - width)),
            y: max(safe.minY, min(y, safe.maxY - height)), width: width, height: height
        ).integral
    }

    static func fills(_ rect: NSRect, available: NSRect) -> Bool {
        abs(rect.minX - available.minX) <= 2 && abs(rect.minY - available.minY) <= 2
            && abs(rect.width - available.width) <= 2 && abs(rect.height - available.height) <= 2
    }
}
