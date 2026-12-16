import AppKit
import SwiftUI
import ToolboxKit

extension CampusTool {
    var detailText: String {
        switch status {
        case .off: settings.hasAccount ? "开启后，连接校园 Wi‑Fi 时会自动检查网络" : "添加校园账号后即可开启自动登录"
        case .waiting: "仅在指定的 \(CampusLink.names.count) 个 Wi‑Fi 上运行"
        case .manual: "等待浏览器登录，联网后自动恢复检测"
        case .permission: "允许定位后才能识别 Wi‑Fi 名称，不会获取坐标"
        case .working(let step): step.label
        case .online: (currentSSID ?? "校园 Wi‑Fi") + "  ·  直连与系统网页访问均通过"
        case .otherRoute: (currentSSID ?? "校园 Wi‑Fi") + "  ·  直连正常，Mac 当前使用其他网络"
        case .detected(let gate): gate == .first ? "需要先完成统一身份认证" : "需要直接登录上网网关"
        case .problem(let issue): issue.message
        }
    }

    var statusIcon: String {
        switch status {
        case .online: "checkmark.circle.fill"
        case .problem, .permission: "exclamationmark.circle"
        case .off: "wifi"
        default: "wifi"
        }
    }
}

struct CampusQuickView: View {
    let tool: CampusTool
    var body: some View {
        ToolQuickCard(title: tool.descriptor.name, openDetails: tool.openDetails) {
            SwitchView(label: "自动登录", binding: tool.toolEnabledBinding, mini: true, showText: true)
                .disabled(tool.editingKeychain)
        } content: {
            HStack(spacing: 8) {
                if tool.status.busy {
                    ProgressView().controlSize(.small)
                    Text(tool.summary.label).font(.system(size: 12.5, weight: .medium))
                } else {
                    ToolStatusLabel(summary: tool.summary)
                }
                Spacer(minLength: 2)
                if !tool.settings.hasAccount || tool.summary.health == .needsAttention {
                    ToolActionButton(
                        title: tool.settings.hasAccount ? "查看详情" : "设置账号",
                        highlighted: true, compact: true, action: tool.openDetails)
                } else {
                    SymbolButton(symbol: "arrow.clockwise", title: "重新检测", size: 28, fontSize: 13) {
                        if tool.isEnabled {
                            tool.retry()
                        } else if tool.authorized {
                            tool.diagnose()
                        } else {
                            tool.openDetails()
                        }
                    }.disabled(tool.status.busy)
                }
            }.frame(minHeight: 30).padding(.top, 10)
        }
    }
}

struct CampusDetailView: View {
    let tool: CampusTool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.catMotion) private var motion
    @Environment(\.contentVisible) private var visible
    @LocalState private var showRisk = false
    @LocalState private var showDelete = false
    private var p: Palette { Palette(scheme) }

    private var accountNote: String {
        guard tool.settings.hasAccount else { return "统一认证和上网网关共用一套账号" }
        switch tool.accountReadiness {
        case .unknown: return "两站共用，已存入本机钥匙串"
        case .ready: return "两站共用，已验证可静默读取"
        case .legacy: return "迁移旧记录需授权一次，也可直接更新账号"
        case .unavailable: return "无法静默读取，请解锁钥匙串或更新账号"
        }
    }

    var body: some View {
        ToolPage(title: tool.descriptor.name, subtitle: CampusLink.coverage) {
            SwitchView(label: "自动登录", binding: tool.toolEnabledBinding, showText: true)
                .disabled(tool.editingKeychain)
        } content: {
            statusCard
            SettingsGroup(title: "登录与权限") {
                SettingLine(
                    symbol: "person.badge.key", title: "校园账号",
                    note: accountNote
                ) {
                    ToolActionGroup(spacing: 5) {
                        if tool.settings.hasAccount {
                            SymbolButton(symbol: "trash", title: "移除校园账号", size: 29, fontSize: 13) {
                                showDelete = true
                            }
                            if tool.accountReadiness == .legacy {
                                action("迁移账号", accent: true) { Task { await tool.migrateAccount() } }
                                    .disabled(tool.status.busy)
                            }
                        }
                        action(tool.settings.hasAccount ? "更新账号" : "添加账号", accent: !tool.settings.hasAccount) {
                            tool.accountError = nil
                            tool.showAccount = true
                        }
                    }.disabled(tool.editingKeychain)
                }
                SettingDivider()
                SettingLine(symbol: "location", title: "识别 Wi‑Fi 名称", note: "macOS 需要定位权限，工具箱不读取坐标") {
                    if tool.authorized {
                        Label("已允许", systemImage: "checkmark").labelStyle(.titleAndIcon)
                            .font(.system(size: 12.5, weight: .medium)).foregroundStyle(p.accent)
                    } else {
                        action("允许访问", accent: false, click: tool.requestAccess)
                    }
                }
                SettingDivider()
                SettingLine(
                    symbol: "lock.open", title: "允许第二站使用 HTTP",
                    note: tool.settings.needsCMCCConsent
                        ? "目前仅限两个 SDTEC 网络，HTTP 可能泄露密码。"
                        : "仅限上方的校园网。网页可能被篡改，密码可能泄露。"
                ) {
                    SwitchView(
                        label: "允许第二站使用 HTTP",
                        binding: Binding(
                            get: { tool.settings.allowHTTP },
                            set: { value in
                                if value { showRisk = true } else { tool.setHTTP(false) }
                            }), mini: true
                    ).disabled(!tool.settings.hasAccount || tool.editingKeychain)
                }
                if tool.settings.needsCMCCConsent {
                    SettingDivider()
                    SettingLine(symbol: "wifi", title: "CMCC 的第二站登录", note: "已支持自动检测，HTTP 登录需单独确认") {
                        action("允许 CMCC", accent: true) { showRisk = true }
                            .disabled(tool.editingKeychain)
                    }
                }
            }
            SettingsGroup(title: "连接时") {
                SettingLine(
                    symbol: "rectangle.connected.to.line.below", title: "设备满时清空在线设备",
                    note: "第二站提示已满时，逐台下线并重登一次。其他设备会断网，保留设备绑定。"
                ) {
                    SwitchView(
                        label: "设备满时清空在线设备",
                        binding: Binding(get: { tool.settings.clearsFullList }, set: tool.setClearOnLimit),
                        mini: true)
                }
                SettingDivider()
                SettingLine(symbol: "macwindow", title: "收起系统认证窗口", note: "仅在自动登录运行时接管校园网认证") {
                    SwitchView(
                        label: "收起系统认证窗口", binding: Binding(get: { tool.settings.quiet }, set: tool.setQuiet),
                        mini: true)
                }
                SettingDivider()
                SettingLine(symbol: "menubar.rectangle", title: "菜单栏提示", note: "显示连接进度，成功后自动收起") {
                    ToolActionGroup(spacing: 8) {
                        SymbolButton(symbol: "play.circle", title: "预览连接动画", size: 28, fontSize: 16) {
                            tool.banner.preview()
                        }.disabled(tool.status.busy)
                        SwitchView(
                            label: "菜单栏提示",
                            binding: Binding(get: { tool.settings.showBanner }, set: tool.setBanner), mini: true)
                    }
                }
            }
            if tool.settingProblem || tool.registrationProblem || (tool.accountError != nil && !tool.showAccount)
            {
                Text(
                    tool.settingProblem
                        ? "未能保存设置，请检查可用磁盘空间。"
                        : tool.registrationProblem ? "系统未接受认证窗口设置，重启工具箱后可再试。" : tool.accountError ?? ""
                )
                .font(.system(size: 12)).foregroundStyle(p.warning)
            }
        }
        .task(id: visible) {
            if visible { await tool.verifyAccount() }
        }
        .sheet(isPresented: Binding(get: { tool.showAccount }, set: { tool.showAccount = $0 })) {
            CampusAccountSheet(tool: tool)
        }
        .alert("允许向第二站的 HTTP 页面填写密码？", isPresented: $showRisk) {
            Button("取消", role: .cancel) {}
            Button("我了解风险，允许使用", role: .destructive) { tool.setHTTP(true) }
        } message: {
            Text(
                "10.9.1.3 没有可信的 HTTPS 连接。即使 Wi‑Fi 名称相同，网页也可能被冒充或篡改，两站共用的密码可能泄露。仅在 \(CampusLink.coverage) 上生效，可随时关闭。"
            )
        }
        .alert("从钥匙串移除校园账号？", isPresented: $showDelete) {
            Button("取消", role: .cancel) {}
            Button("移除并关闭自动登录", role: .destructive) { Task { await tool.deleteAccount() } }
        } message: {
            Text("不会注销当前网络，也不会更改浏览器中保存的密码。")
        }
    }

    private func action(_ text: String, accent: Bool, click: @escaping () -> Void) -> some View {
        ToolActionButton(title: text, highlighted: accent, action: click)
    }

    private var statusCard: some View {
        let warning = tool.status.summary.health == .needsAttention
        return HStack(spacing: 15) {
            ToolStatusIcon(symbol: tool.statusIcon, tint: warning ? p.warning : p.accent, size: 54)
                .symbolEffect(
                    .variableColor.iterative, options: .repeating, isActive: tool.status.busy && motion && visible
                )
            VStack(alignment: .leading, spacing: 6) {
                Text(
                    tool.status.busy
                        ? (tool.isEnabled ? "正在连接校园网" : "正在检查校园网")
                        : tool.status == .off ? "自动登录已关闭" : tool.status.summary.label
                )
                .font(.system(size: 16, weight: .semibold)).foregroundStyle(p.ink)
                Text(tool.detailText).font(.system(size: 12.5)).foregroundStyle(p.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let date = tool.lastCheck, !tool.status.busy, tool.currentSSID != nil {
                    HStack(spacing: 4) {
                        Text("上次检测")
                        Text(date, style: .time).monospacedDigit()
                    }.font(.system(size: 11.5)).foregroundStyle(p.subtle)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            if tool.authorized && !tool.status.busy {
                ToolActionGroup(spacing: 5) {
                    if warning || tool.status == .detected(.first) || tool.status == .detected(.second) {
                        SymbolButton(symbol: "safari", title: "用默认浏览器手动登录", action: tool.manualLogin)
                    }
                    action(tool.hasPendingAttempt && tool.isEnabled ? "重试" : "检查网络", accent: false) {
                        if tool.isEnabled { tool.retry() } else { tool.diagnose() }
                    }
                }
            }
        }
        .padding(.horizontal, 19).padding(.vertical, 17).tile(18)
    }
}

struct CampusAccountSheet: View {
    let tool: CampusTool
    @LocalState private var name = ""
    @LocalState private var password = ""
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let p = Palette(scheme)
        VStack(alignment: .leading, spacing: 17) {
            Label("校园账号", systemImage: "person.badge.key")
                .font(.system(size: 18, weight: .semibold)).foregroundStyle(p.ink)
            Text("两站共用此账号。第一站选择「苏大网关」，第二站直接登录。密码只保存在本机钥匙串，工具箱不会读取 Firefox 的密码本。")
                .font(.system(size: 13)).foregroundStyle(p.secondary).fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 11) {
                TextField("校园账号", text: $name).textContentType(.username)
                SecureField("密码", text: $password).textContentType(.password)
            }.textFieldStyle(.roundedBorder).controlSize(.large).disabled(tool.editingKeychain)
            if let message = tool.accountError { Text(message).font(.caption).foregroundStyle(p.danger) }
            HStack {
                Spacer()
                Button("取消", role: .cancel) {
                    clear()
                    tool.showAccount = false
                }.keyboardShortcut(.cancelAction)
                Button("保存并开启") {
                    Task {
                        if await tool.storeAccount(name: name, password: password) {
                            clear()
                        } else {
                            password = ""
                        }
                    }
                }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction).disabled(
                    name.isEmpty || password.isEmpty)
            }.disabled(tool.editingKeychain)
        }.padding(24).frame(width: 412)
            .interactiveDismissDisabled(tool.editingKeychain).onDisappear(perform: clear)
    }
    private func clear() {
        name = ""
        password = ""
    }
}
