#if DEBUG
    import AppKit
    import SwiftUI
    import Testing

    @testable import CatToolbox

    // Exercise the real panel's timing and focus in the test process, below
    // the virtual desktop. No status item, live credentials or real settings.
    @MainActor private final class OffscreenHostWindow: NSWindow {
        override var screen: NSScreen? { NSScreen.main }
    }

    @Suite(.serialized) @MainActor
    struct CampusBannerLifecycleTests {
        @Test func progressThenSuccessRetiresWithoutTakingFocus() async throws {
            NSApplication.shared.setActivationPolicy(.prohibited)
            guard NSScreen.main != nil else { return }
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let host = CatToolbox.Host(directory: directory, mock: "ready")
            let window = OffscreenHostWindow(
                contentRect: .init(x: -8000, y: -8000, width: 25, height: 24),
                styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            defer { window.close() }
            let button = NSStatusBarButton(frame: .init(x: 0, y: 0, width: 25, height: 24))
            window.contentView = button
            let banner = CampusBanner()
            banner.attach(to: button, host: host)
            defer { banner.dismiss() }
            let initialKeyWindow = NSApp.keyWindow
            let ownPanel = { @MainActor () -> NSPanel? in
                NSApp.windows.compactMap { $0 as? NSPanel }.first {
                    $0.isVisible && $0.contentView is NSHostingView<CampusBannerView>
                }
            }
            banner.present(.working(.first), ssid: "wrong")
            #expect(ownPanel() == nil)
            host.popoverVisible = true
            banner.present(.working(.first), ssid: CampusLink.names[0])
            #expect(ownPanel() == nil)
            host.popoverVisible = false
            banner.preview()
            try await Task.sleep(for: .milliseconds(380))
            let pane = try #require(ownPanel())
            #expect(pane.ignoresMouseEvents)
            #expect(pane.styleMask.contains(.nonactivatingPanel))
            #expect(pane.alphaValue > 0.9)
            #expect(!pane.isKeyWindow && NSApp.keyWindow === initialKeyWindow)
            let content = try #require(pane.contentView as? NSHostingView<CampusBannerView>)
            #expect(content.rootView.status == .working(.gateway))
            try await Task.sleep(for: .milliseconds(1250))
            #expect(ownPanel() === pane)
            #expect(content.rootView.status == .online && content.rootView.example)
            #expect(!pane.isKeyWindow)
            try await Task.sleep(for: .seconds(2.2))
            #expect(ownPanel() == nil)
            #expect(NSApp.keyWindow === initialKeyWindow)
            banner.preview()
            banner.dismiss()
            try await Task.sleep(for: .milliseconds(1430))
            #expect(ownPanel() == nil)
        }
    }
#endif
