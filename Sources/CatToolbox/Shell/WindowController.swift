import AppKit
import Observation
import SwiftUI

/// AppKit owns the sidebar material, traffic lights, resize boundaries and title bar.
@MainActor
final class ToolboxController: NSSplitViewController, NSToolbarDelegate {
    private static let back = NSToolbarItem.Identifier("CatToolbox.Back")
    private static let forward = NSToolbarItem.Identifier("CatToolbox.Forward")
    private static let monitor = NSToolbarItem.Identifier("CatToolbox.Monitor")
    private var controls: [NSToolbarItem.Identifier: NSToolbarItem] = [:]
    let host: Host
    let sidebarController: NSViewController
    let detailController: NSViewController

    init(host: Host, staticPreview: Bool = false) {
        self.host = host
        sidebarController = NSViewController()
        detailController = NSViewController()
        let side = NSHostingView(rootView: Sidebar(host: host).environment(\.catStaticPreview, staticPreview))
        let detail = NSHostingView(
            rootView: ToolboxWindow(host: host).environment(\.catStaticPreview, staticPreview))
        side.sizingOptions = []
        detail.sizingOptions = []
        sidebarController.view = side
        detailController.view = detail
        super.init(nibName: nil, bundle: nil)
    }
    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        splitView.isVertical = true
        splitView.dividerStyle = .thin
        let sidebar = NSSplitViewItem(sidebarWithViewController: sidebarController)
        sidebar.minimumThickness = ToolMetrics.sidebarWidth
        sidebar.maximumThickness = 246
        sidebar.preferredThicknessFraction = 0.235
        sidebar.holdingPriority = .init(rawValue: 260)
        sidebar.canCollapse = true
        sidebar.canCollapseFromWindowResize = false
        sidebar.allowsFullHeightLayout = true
        sidebar.titlebarSeparatorStyle = .none
        let detail = NSSplitViewItem(viewController: detailController)
        detail.minimumThickness = 508
        detail.automaticallyAdjustsSafeAreaInsets = true
        detail.titlebarSeparatorStyle = .none
        addSplitViewItem(sidebar)
        addSplitViewItem(detail)
    }

    func configure(_ window: NSWindow) {
        let toolbar = NSToolbar(identifier: "CatToolbox.Navigation")
        toolbar.allowsUserCustomization = false
        toolbar.autosavesConfiguration = false
        toolbar.displayMode = .iconOnly
        window.toolbarStyle = .unified
        window.titleVisibility = .visible
        window.titlebarSeparatorStyle = .none
        window.titlebarAppearsTransparent = true
        toolbar.delegate = self
        window.toolbar = toolbar
        toolbar.itemIdentifiers = toolbarDefaultItemIdentifiers(toolbar)
        updateNavigation(window)
    }

    private func updateNavigation(_ window: NSWindow) {
        withObservationTracking {
            window.title =
                host.title(for: host.destination)
                + (host.previewingSystem ? (host.destination == .dashboard ? " · 实时预览" : " · 模拟设置") : "")
            controls[Self.monitor]?.isHidden = host.destination == .dashboard
            controls[Self.back]?.isEnabled = !host.past.isEmpty
            controls[Self.forward]?.isEnabled = !host.future.isEmpty
        } onChange: { [weak self, weak window] in
            Task { @MainActor in
                if let self, let window { self.updateNavigation(window) }
            }
        }
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [
            .flexibleSpace, .toggleSidebar, .sidebarTrackingSeparator, Self.back, Self.forward, .flexibleSpace,
            Self.monitor,
        ]
    }

    func toolbar(
        _ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier,
        willBeInsertedIntoToolbar flag: Bool
    ) -> NSToolbarItem? {
        let name: String
        let symbol: String
        let action: Selector
        switch id {
        case Self.back: (name, symbol, action) = ("后退", "chevron.backward", #selector(back))
        case Self.forward: (name, symbol, action) = ("前进", "chevron.forward", #selector(forward))
        case Self.monitor: (name, symbol, action) = ("独立监控窗口", "macwindow.on.rectangle", #selector(openMonitor))
        default: return nil
        }
        let item = NSToolbarItem(itemIdentifier: id)
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: name)
        item.label = name
        item.toolTip = name + (id == Self.monitor ? "  ⌘3" : id == Self.back ? "  ⌘[" : "  ⌘]")
        item.isNavigational = id != Self.monitor
        item.target = self
        item.action = action
        item.autovalidates = false
        if flag { controls[id] = item }
        return item
    }

    @objc private func back() { host.goBack() }
    @objc private func forward() { host.goForward() }
    @objc private func openMonitor() { host.openMonitor() }

    func search() {
        splitViewItems.first?.isCollapsed = false
        host.searchRequests += 1
    }
}
