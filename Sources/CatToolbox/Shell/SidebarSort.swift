import AppKit
import SwiftUI
import ToolboxKit

/// Positions are expressed in the scroll content's coordinates. Keep the saved layout
/// untouched until mouse-up, including when the gesture passes over several rows.
struct SidebarLift: Equatable {
    static let rowHeight: CGFloat = 38
    static let spacing: CGFloat = 3
    static let stride = rowHeight + spacing
    static let delay: Duration = .milliseconds(330)
    let order: [String]
    let source: Int
    let startY: CGFloat
    private(set) var translation: CGFloat = 0
    private(set) var canDrop = true

    static func index(at y: CGFloat, count: Int) -> Int? {
        guard y.isFinite, y >= 0, y < CGFloat(count) * stride,
            y.truncatingRemainder(dividingBy: stride) < rowHeight
        else { return nil }
        return Int(y / stride)
    }

    init?(order: [String], y: CGFloat) {
        guard let i = Self.index(at: y, count: order.count) else { return nil }
        self.order = order
        source = i
        startY = y
    }

    mutating func follow(_ y: CGFloat, inside: Bool = true) {
        guard y.isFinite else { return }
        canDrop = inside
        let upper = CGFloat(order.count - 1 - source) * Self.stride
        translation = min(upper, max(-CGFloat(source) * Self.stride, y - startY))
    }
    var target: Int { source + Int((translation / Self.stride).rounded()) }
    var insertion: Int { target > source ? target + 1 : target }
    func offset(for row: Int) -> CGFloat {
        if row == source { return translation }
        if source < row && row <= target { return -Self.stride }
        if target <= row && row < source { return Self.stride }
        return 0
    }
}

extension Host {
    func commitSidebarMove(_ lift: SidebarLift) {
        guard lift.canDrop, lift.order == registry.layout.order, lift.source != lift.target else { return }
        registry.move(from: IndexSet(integer: lift.source), to: lift.insertion)
        didChangeLayout()
    }

    func shiftTool(_ id: String, by direction: Int) {
        guard let index = registry.layout.order.firstIndex(of: id),
            direction == -1 || direction == 1,
            registry.layout.order.indices.contains(index + direction)
        else { return }
        registry.move(id, by: direction)
        didChangeLayout()
    }
}

/// Only left-button presses in this local view participate. Buttons remain available for
/// keyboard and VoiceOver, and there is no pasteboard, drag export or global input listener.
struct SidebarPointer: NSViewRepresentable {
    let order: [String]
    let viewport: CGRect
    var changed: (SidebarLift?) -> Void
    var select: (String) -> Void
    var commit: (SidebarLift) -> Void
    var scroll: (CGFloat) -> Void

    func makeNSView(context: Context) -> SidebarPointerView { SidebarPointerView(frame: .zero) }
    func updateNSView(_ view: SidebarPointerView, context: Context) {
        view.actions = self
    }
    static func dismantleNSView(_ view: SidebarPointerView, coordinator: ()) {
        view.cancel(silent: true)
        view.actions = nil
    }
}

@MainActor
final class SidebarPointerView: NSView {
    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    var actions: SidebarPointer?
    private var hold: Task<Void, Never>?
    private var scrolling: Task<Void, Never>?
    private var escape: Any?
    private var press: SidebarLift?
    private var start = CGPoint.zero
    private var last = CGPoint.zero
    private(set) var lifted = false

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        cancel()
        let point = convert(event.locationInWindow, from: nil)
        guard let actions, let item = SidebarLift(order: actions.order, y: point.y) else { return }
        press = item
        start = event.locationInWindow
        last = start
        NotificationCenter.default.addObserver(
            self, selector: #selector(endTracking), name: NSWindow.didResignKeyNotification, object: window)
        NotificationCenter.default.addObserver(
            self, selector: #selector(endTracking), name: NSWindow.willCloseNotification, object: window)
        escape = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.press != nil else { return event }
            if event.keyCode == 53 {
                self.cancel()
                return nil
            }
            return event
        }
        hold = Task { [weak self] in
            do { try await Task.sleep(for: SidebarLift.delay) } catch { return }
            guard let self, let item = self.press, self.window != nil, self.actions?.order == item.order else {
                return
            }
            self.lifted = true
            self.actions?.changed(item)
            NSCursor.closedHand.push()
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard press != nil else { return }
        last = event.locationInWindow
        guard lifted else {
            if hypot(last.x - start.x, last.y - start.y) > 6 { cancel() }
            return
        }
        follow()
        if scrolling == nil {
            scrolling = Task { [weak self] in
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .milliseconds(42)) } catch { return }
                    guard let self, self.lifted else { return }
                    self.follow(autoscroll: true)
                }
            }
        }
    }

    private func acceptsDrop(_ point: CGPoint, in viewport: CGRect) -> Bool {
        let visible = viewport.isEmpty ? bounds : viewport
        return point.x >= 0 && point.x <= bounds.width
            && point.y >= max(0, visible.minY) - 8 && point.y <= min(bounds.height, visible.maxY) + 8
    }

    private func follow(autoscroll: Bool = false) {
        guard let actions, var item = press, item.order == actions.order else {
            cancel()
            return
        }
        let point = convert(last, from: nil)
        item.follow(point.y, inside: acceptsDrop(point, in: actions.viewport))
        if item != press {
            press = item
            actions.changed(item)
        }
        let rect = actions.viewport
        guard autoscroll, rect.height > 0, item.canDrop else { return }
        let edge = min(22, rect.height / 4)
        let delta: CGFloat = point.y <= rect.minY + edge ? -10 : point.y >= rect.maxY - edge ? 10 : 0
        let next = min(max(0, bounds.height - rect.height), max(0, rect.minY + delta))
        if delta != 0, abs(next - rect.minY) > 0.5 { actions.scroll(next) }
    }

    override func mouseUp(with event: NSEvent) {
        defer { cancel() }
        guard let actions, var item = press, actions.order == item.order else { return }
        let point = convert(event.locationInWindow, from: nil)
        guard point.x >= 0, point.x <= bounds.width else { return }
        if lifted {
            item.follow(point.y, inside: acceptsDrop(point, in: actions.viewport))
            guard item.canDrop else { return }
            actions.commit(item)
        } else if SidebarLift.index(at: point.y, count: item.order.count) == item.source,
            hypot(event.locationInWindow.x - start.x, event.locationInWindow.y - start.y) <= 6
        {
            actions.select(item.order[item.source])
        }
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil { cancel() }
        super.viewWillMove(toWindow: newWindow)
    }
    override func cancelOperation(_ sender: Any?) { cancel() }
    @objc private func endTracking() { cancel() }

    func cancel(silent: Bool = false) {
        guard press != nil else { return }
        hold?.cancel()
        hold = nil
        scrolling?.cancel()
        scrolling = nil
        press = nil
        if let escape { NSEvent.removeMonitor(escape) }
        escape = nil
        NotificationCenter.default.removeObserver(self, name: NSWindow.didResignKeyNotification, object: window)
        NotificationCenter.default.removeObserver(self, name: NSWindow.willCloseNotification, object: window)
        if lifted {
            NSCursor.pop()
            if !silent { actions?.changed(nil) }
        }
        lifted = false
    }
}
