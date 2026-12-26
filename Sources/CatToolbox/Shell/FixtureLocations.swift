import SwiftUI

extension View {
    /// Test geometry belongs to the window it was measured in. Never used to act on a live app.
    @ViewBuilder func testLocation(_ name: String) -> some View {
        #if DEBUG
            background(TestBounds(name: name).allowsHitTesting(false).accessibilityHidden(true))
        #else
            self
        #endif
    }
}

#if DEBUG
    import AppKit

    private final class LocationView: NSView {
        var key = ""
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    private struct TestBounds: NSViewRepresentable {
        var name: String
        func makeNSView(context: Context) -> LocationView { LocationView() }
        func updateNSView(_ view: LocationView, context: Context) { view.key = name }
    }

    extension Capture {
        static func locate(_ key: String, in window: NSWindow) throws -> CGRect {
            guard window.alphaValue == 0, let root = window.contentView else { throw RenderError.unavailable }
            func nodes(_ view: NSView) -> [LocationView] {
                if let view = view as? LocationView, view.key == key { return [view] }
                return view.subviews.flatMap(nodes)
            }
            let matches = nodes(root).filter {
                !$0.isHiddenOrHasHiddenAncestor && !$0.bounds.intersection($0.visibleRect).isEmpty
            }
            guard matches.count == 1, let view = matches.first else {
                throw RenderError.invalidLayout("Expected visible control '\(key)', got \(matches.count)")
            }
            let bounds = view.convert(view.bounds.intersection(view.visibleRect), to: nil)
            return CGRect(
                x: bounds.minX, y: window.frame.height - bounds.maxY, width: bounds.width, height: bounds.height)
        }

        static func press(_ key: String, in window: NSWindow, at fraction: CGFloat = 0.5) async throws {
            // Changing the dashboard route replaces the scroll view. The model can update
            // a run-loop turn before AppKit installs the new bounds. Wait for that geometry
            // in the isolated window only. Never repeat a click or use an estimated position.
            let deadline = ContinuousClock.now + .milliseconds(1200)
            var previous: CGRect?
            var settled: CGRect?
            while ContinuousClock.now < deadline {
                guard window.alphaValue == 0, let root = window.contentView else { throw RenderError.unavailable }
                root.layoutSubtreeIfNeeded()
                window.displayIfNeeded()
                let next = try? locate(key, in: window)
                if let next, next == previous, next.width > 0 && next.height > 0 {
                    settled = next
                    break
                }
                previous = next
                try await Task.sleep(for: .milliseconds(22))
            }
            guard let target = settled else { throw RenderError.invalidLayout("Unstable control \(key)") }
            try await clickFixture(window, x: target.minX + target.width * fraction, y: target.midY)
        }
    }
#endif
