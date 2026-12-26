import AppKit

/// A non-activating, shadowless host. Each SwiftUI card draws its own glass edge.
/// Key-window resignation handles ordinary outside clicks without a global event tap.
@MainActor
final class ControlPanelWindow: NSPanel, NSWindowDelegate {
    private let anchor: CGRect
    private let visibleArea: CGRect
    private let available: CGFloat
    private var measuring = false
    private var presented = false
    var didDismiss: () -> Void = {}
    #if DEBUG
        var frameHistory: [CGRect] = []
        func windowDidResize(_ notification: Notification) {
            if alphaValue == 0 { frameHistory.append(frame) }
        }
    #endif

    // Only an explicitly presented panel may take keyboard focus. This also
    // keeps invisible layout fixtures from competing with the user's windows.
    override var canBecomeKey: Bool { presented }
    override var canBecomeMain: Bool { false }

    init(host: Host, anchor: CGRect, visible: CGRect) {
        self.anchor = anchor
        self.visibleArea = visible
        available = ToolMetrics.popoverHeight(screen: visible.height)
        super.init(
            contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        isFloatingPanel = true
        isMovable = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = false
        isExcludedFromWindowsMenu = true
        animationBehavior = .none
        level = .statusBar
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .transient, .ignoresCycle]
        appearance = host.preferences.theme.appearance
        title = Host.name
        delegate = self
        contentViewController = AppDelegate.makePanel(host: host, available: available)
        measure()
    }

    static func position(anchor: CGRect, visible: CGRect, size: CGSize) -> CGRect {
        let top = min(visible.maxY, anchor.minY)
        let x = min(visible.maxX - size.width, max(visible.minX, anchor.midX - size.width / 2))
        return CGRect(x: x.rounded(), y: (top - size.height).rounded(), width: size.width, height: size.height)
    }

    func requestMeasure() {
        guard !measuring else { return }
        measuring = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.measuring = false
            if self.isVisible { self.measure() }
        }
    }

    func measure() {
        guard let view = contentViewController?.view else { return }
        let size = ToolMetrics.quickSize(naturalHeight: view.fittingSize.height, available: available)
        let next = Self.position(anchor: anchor, visible: visibleArea, size: size)
        if next != frame {
            setFrame(next, display: true)
        }
    }

    func present(animated: Bool) {
        presented = true
        alphaValue = animated ? 0 : 1
        makeKeyAndOrderFront(nil)
        if animated {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.14
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                animator().alphaValue = 1
            }
        }
    }

    override func cancelOperation(_ sender: Any?) { close() }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { close() } else { super.keyDown(with: event) }
    }

    func windowDidResignKey(_ notification: Notification) {
        // A consent sheet may take key status while remaining attached to this panel.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isVisible, !self.isKeyWindow, self.attachedSheet == nil,
                NSApp.modalWindow == nil
            else { return }
            self.close()
        }
    }

    func windowWillClose(_ notification: Notification) {
        presented = false
        didDismiss()
    }
}
