import AppKit
import Observation
import SwiftUI

@MainActor @Observable final class LineServiceControl {
    struct Driver {
        var read: @MainActor () -> LineServiceState
        var configure: @MainActor (Bool) async throws -> Void
        var settings: @MainActor () -> Void

        @MainActor static var live: Driver {
            Driver(
                read: { LineServiceClient.status },
                configure: { try await LineServiceClient.configure($0) },
                settings: LineServiceClient.settings)
        }
    }

    @ObservationIgnored private var driver: Driver
    private(set) var state: LineServiceState = .off
    private(set) var busy = false
    private(set) var error: String?

    init(driver: Driver = .live) { self.driver = driver }

    func refresh() {
        guard !busy else { return }
        let current = driver.read()
        if current != state { error = nil }
        state = current
    }

    func settings() {
        if !busy && state == .approval { driver.settings() }
    }

    func configure(_ enable: Bool, lines: LineSelection) async {
        guard !busy, !lines.applying else { return }
        refresh()
        guard enable ? state == .off : (state == .enabled || state == .approval) else { return }
        busy = true
        error = nil
        await lines.clearAuthorization()
        do {
            try await driver.configure(enable)
        } catch {
            self.error = enable ? "无法注册快捷授权服务，仍可使用普通授权。" : "未能停用服务，请在系统设置中核对。"
        }
        busy = false
        refresh()
        // An attempt is never proof of consent. Only macOS decides the status.
        if enable && state == .approval { settings() }
        if enable && state == .off && error == nil { error = "注册尚未生效，请稍后重试。" }
        if !enable && state != .off && error == nil { error = "未能确认服务已停用，请在系统设置中核对。" }
    }

    #if DEBUG
        @ObservationIgnored private(set) var simulated = false
        func loadFixture(_ fixture: String) {
            simulated = true
            var sample: LineServiceState =
                switch fixture {
                case "access-enabled": .enabled
                case "access-approval": .approval
                case "access-unavailable": .unavailable
                default: .off
                }
            driver = Driver(
                read: { sample }, configure: { sample = $0 ? .approval : .off },
                settings: {})
            refresh()
        }
    #endif
}

struct NetworkPermissionRow: View {
    let tool: NetworkTool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.contentVisible) private var visible
    private var control: LineServiceControl { tool.access }
    private var title: String {
        switch control.state {
        case .off: "快捷授权"
        case .enabled: "快捷授权已开启"
        case .approval: "快捷授权待批准"
        case .unavailable: "普通授权"
        }
    }
    private var note: String {
        if let error = control.error { return error }
        switch control.state {
        case .off: return "经管理员批准后，重启也可直接切换这三类线路。"
        case .enabled: return "仅允许本机工具箱调整 Wi-Fi、iPhone USB 和有线网口的顺序。停用后恢复普通授权。"
        case .approval: return "请在「登录项与扩展」允许后台服务。批准前切换线路仍可能需要验证。"
        case .unavailable: return "当前安装不支持按需服务，本次运行仍会复用有效授权。"
        }
    }

    var body: some View {
        let p = Palette(scheme)
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.body)
                Text(note).font(.system(size: 12)).foregroundStyle(control.error == nil ? p.secondary : p.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if control.busy {
                ProgressView().controlSize(.small)
            } else {
                HStack(spacing: 6) {
                    switch control.state {
                    case .unavailable: EmptyView()
                    case .off:
                        ToolActionButton(title: "启用…", compact: true) { update(true) }.testLocation(
                            "net.authorize"
                        )
                        .help("注册需要管理员批准的按需选路服务，仅可调整这三类线路的顺序")
                    case .enabled:
                        ToolActionButton(title: "停用", compact: true) { update(false) }.testLocation("net.disable")
                    case .approval:
                        ToolActionButton(title: "撤回", compact: true) { update(false) }.testLocation(
                            "net.withdraw")
                        ToolActionButton(title: "去批准", highlighted: true, compact: true, action: control.settings)
                            .testLocation("net.approve")
                    }
                }.disabled(tool.lines.applying)
            }
        }
        .onChange(of: visible, initial: true) { _, now in if now { control.refresh() } }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if visible { control.refresh() }
        }
    }

    private func update(_ enabled: Bool) {
        Task { await control.configure(enabled, lines: tool.lines) }
    }
}
