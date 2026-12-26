import AppKit
import SwiftUI

/// Coordinate handling belongs to this plot only. Keep the chart accessible
/// to VoiceOver in SwiftUI. Do not watch application events or take keyboard focus.
struct PlotPointer: NSViewRepresentable {
    let hover: (Double?) -> Void
    let select: (Double) -> Void

    func makeNSView(context: Context) -> PointerView { PointerView(frame: .zero) }
    func updateNSView(_ view: PointerView, context: Context) { view.actions = self }
    static func dismantleNSView(_ view: PointerView, coordinator: ()) { view.actions = nil }

    final class PointerView: NSView {
        var actions: PlotPointer?
        private var tracking: NSTrackingArea?
        private var pressed = false
        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let tracking { removeTrackingArea(tracking) }
            let next = NSTrackingArea(
                rect: .zero, options: [.inVisibleRect, .mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow],
                owner: self)
            addTrackingArea(next)
            tracking = next
        }

        private func position(_ event: NSEvent) -> Double? {
            let point = convert(event.locationInWindow, from: nil)
            guard bounds.width > 0, visibleRect.contains(point) else { return nil }
            return (point.x - bounds.minX) / bounds.width
        }

        override func mouseEntered(with event: NSEvent) { actions?.hover(position(event)) }
        override func mouseMoved(with event: NSEvent) { actions?.hover(position(event)) }
        override func mouseExited(with event: NSEvent) { actions?.hover(nil) }
        override func mouseDragged(with event: NSEvent) { actions?.hover(position(event)) }
        override func mouseDown(with event: NSEvent) { pressed = position(event) != nil }
        override func mouseUp(with event: NSEvent) {
            defer { pressed = false }
            if pressed, let x = position(event) { actions?.select(x) }
        }
    }
}
