#if DEBUG
    import AppKit
    import SwiftUI

    extension Capture {
        static func checkSheets(host: Host, folder: URL) async throws {
            guard host.preview, let tool = host.registry.module("resources") as? ResourceWatchTool,
                tool.preview, let event = tool.book.active,
                let campus = host.registry.module("campus") as? CampusTool, !campus.editingKeychain
            else { throw RenderError.unavailable }
            let items = tool.book.items
            let settings = campus.settings
            for (mode, style) in [("light", InterfaceStyle.light), ("dark", .dark)] {
                host.setAppearance(style)
                NSApp.appearance = style.appearance
                func path(_ base: String) -> URL { folder.appendingPathComponent(base + "-" + mode + ".png") }
                let account = NSHostingView(
                    rootView:
                        CampusAccountSheet(tool: campus).background(WindowWash())
                        .environment(\.colorScheme, style == .dark ? .dark : .light)
                        .environment(\.catStaticPreview, true))
                try standalone(account, style: style, size: account.fittingSize, out: path("account"))
                tool.page = .history
                let history = NSHostingView(
                    rootView:
                        WatchHistoryView(tool: tool).environment(\.colorScheme, style == .dark ? .dark : .light)
                        .environment(\.catStaticPreview, true))
                let window = NSWindow(
                    contentRect: NSRect(origin: .zero, size: history.fittingSize),
                    styleMask: .borderless, backing: .buffered, defer: false)
                window.appearance = style.appearance
                window.isReleasedWhenClosed = false
                defer { window.close() }
                window.contentView = history
                try presentForLayout(window)
                try write(history, to: path("history"))
                try await press("history." + event.id.uuidString, in: window)
                guard case .detail(event.id) = tool.page else {
                    throw RenderError.invalidLayout("Incident details")
                }
                try write(history, to: path("incident"))
                try await press("history.back", in: window)
                guard case .history = tool.page else { throw RenderError.invalidLayout("Incident list") }
                try await press("history.done", in: window)
                guard tool.page == nil, tool.book.items == items, campus.settings == settings,
                    !campus.editingKeychain
                else { throw RenderError.invalidLayout("Sheet close") }
            }
            print("account layout, warning list, incident detail, back and close in light and dark OK")
        }
    }
#endif
