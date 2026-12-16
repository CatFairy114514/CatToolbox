import AppKit
import SwiftUI

/// AppKit owns the sidebar material, traffic lights, resize boundaries and title bar.
@MainActor
final class ToolboxController: NSSplitViewController {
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
        window.titleVisibility = .hidden
        window.titlebarSeparatorStyle = .none
        window.titlebarAppearsTransparent = true
        window.toolbar = toolbar
        toolbar.itemIdentifiers = [.flexibleSpace, .toggleSidebar, .sidebarTrackingSeparator, .flexibleSpace]
    }
}
