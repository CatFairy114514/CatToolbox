#if DEBUG
    import AppKit

    extension Capture {
        /// Drive the panel's own native window only. The mock host has a temporary layout,
        /// an in-memory network service order and no permission to change system preferences.
        static func checkQuickLines(host: Host, folder: URL) async throws {
            guard host.preview, let network = host.registry.module("network") as? NetworkTool,
                network.lines.isFixture
            else { throw RenderError.unavailable }
            var opens = 0
            host.show = { _ in opens += 1 }
            host.setAppearance(.light)
            NSApp.appearance = InterfaceStyle.light.appearance
            host.popoverVisible = true
            let window = makeControlWindow(host: host)
            defer {
                host.popoverVisible = false
                window.orderOut(nil)
                window.close()
            }
            try presentForLayout(window)
            try await Task.sleep(for: .milliseconds(150))

            let selection = network.lines
            func check(_ condition: Bool, _ description: String) throws {
                guard condition else { throw RenderError.invalidLayout("Quick lines: " + description) }
            }
            func snapshot(_ name: String) throws {
                settle(window)
                // Glass controls are composited separately. Draw the same model with the static
                // material for evidence, while clicks always target the live hosting controller.
                try panel(
                    host: host, style: .light, available: 700,
                    out: folder.appendingPathComponent(name + ".png"))
            }
            func click(_ x: CGFloat, _ y: CGFloat) async throws {
                try check(selection.isFixture && !host.windowVisible && host.popoverVisible, "Not in mock panel")
                try await clickFixture(window, x: x, y: y)
                try check(
                    opens == 0 && !host.windowVisible && !network.running, "Opened main window or started scan")
            }

            let original = selection.status
            try check(
                original?.lines.preferred?.kind == .ethernet && network.route?.kind == .wifi,
                "Unexpected initial route")
            try snapshot("before")
            try await click(171, quickPosition(host, "network", 76))
            try check(
                selection.status?.lines.preferred?.kind == .iphone && selection.canRestore,
                "Offline phone tap missed")
            try check(network.route?.kind == .wifi && network.report == nil, "False phone route or stale result")
            try snapshot("offline")
            try await click(230, quickPosition(host, "network", 27))
            try check(selection.status == original && !selection.canRestore, "Restore missed")
            print("quick panel offline preference, unchanged Wi-Fi outlet and one-click restore OK")

            network.loadFixture("network-lines")
            settle(window)
            let order = host.registry.layout
            for (kind, x) in [(NetworkRoute.Kind.wifi, 75), (.iphone, 171), (.ethernet, 268)] {
                try await click(CGFloat(x), quickPosition(host, "network", 76))
                try check(
                    selection.status?.lines.preferred?.kind == kind && network.route?.kind == kind,
                    "Target was not applied " + kind.label)
                try check(network.report == nil && selection.pending == nil, "Phantom report or staged choice")
                try snapshot("after-" + kind.label)
            }
            try check(order == host.registry.layout, "Layout changed")
            print(
                "quick panel Wi-Fi, iPhone USB and Ethernet each switched in one click without a main window OK")

            network.loadFixture("ready")
            settle(window)
            try await click(270, quickPosition(host, "network", 76))
            try check(network.report != nil && selection.status == original, "Already-preferred service changed")
            try await click(74, quickPosition(host, "network", 76))
            try check(network.report == nil && selection.canRestore, "Wi-Fi tap missed")
            try await click(300, quickPosition(host, "network", 27))
            try check(
                network.report != nil && selection.status?.lines.preferred?.kind == .wifi,
                "Diagnosis was lost or reset the order")
            try await click(230, quickPosition(host, "network", 27))
            try check(network.report == nil && selection.status == original, "Order not restored after diagnosis")
            print("quick panel no-op, diagnosis with custom order and restore OK")

            network.loadFixture("network-denied")
            settle(window)
            try await click(171, quickPosition(host, "network", 76))
            try check(
                selection.issue == .authorization && selection.status == original,
                "Denied change not surfaced")
            try snapshot("denied")
            network.loadFixture("network-adapters")
            settle(window)
            try await click(171, quickPosition(host, "network", 76))
            try check(
                selection.issue == nil && !selection.canRestore && network.report != nil,
                "Missing phone accepted")
            try snapshot("adapters")
            try check(opens == 0, "Unexpected navigation")
            print("quick panel denied authorization, unavailable phone and extra network adapter OK")

            try await clickFixture(window, x: 88, y: quickPosition(host, "network", 27))
            try check(opens == 1, "The title no longer opens details")
            for module in host.registry.quickModules where module.descriptor.id != "network" {
                host.togglePin(module.descriptor.id, value: false)
            }
            for (scenario, style) in [
                ("ready", InterfaceStyle.light), ("phone", .dark), ("network-split", .light),
                ("network-adapters", .dark),
            ] {
                network.loadFixture(scenario)
                host.setAppearance(style)
                NSApp.appearance = style.appearance
                try panel(
                    host: host, style: style, available: 280,
                    out: folder.appendingPathComponent("compact-" + scenario + ".png"))
            }
            print("quick panel 280 pt, IPv4/IPv6 split, both appearances and pinned-only layout OK")
        }
    }
#endif
