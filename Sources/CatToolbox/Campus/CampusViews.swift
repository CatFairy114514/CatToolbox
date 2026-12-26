import AppKit
import SwiftUI
import ToolboxKit

extension CampusTool {
    var pairsInQuickPanel: Bool { true }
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
    @Environment(\.quickPair) private var paired
    @Environment(\.colorScheme) private var scheme

    private var state: String {
        if !tool.settings.hasAccount { return "设置账号" }
        if !paired { return tool.summary.label }
        switch tool.status {
        case .online: return "已连接"
        case .otherRoute: return "非默认出口"
        case .permission: return "等待授权"
        case .waiting: return "等待接入"
        default: return tool.summary.label
        }
    }

    var body: some View {
        let compact = paired && tool.settings.hasAccount
        HStack(spacing: paired ? 7 : 10) {
            if tool.settings.hasAccount {
                ControlToggle(
                    title: "校园网自动登录", symbol: "graduationcap.fill",
                    isOn: tool.toolEnabledBinding, tint: Color(rgb: 0x6764df), size: paired ? 36 : 38
                )
                .disabled(tool.editingKeychain)
            } else {
                Button {
                    tool.setEnabled(true)
                } label: {
                    ControlIcon(symbol: "graduationcap.fill", size: paired ? 36 : 38)
                }.buttonStyle(Touchable(radius: 19)).disabled(tool.editingKeychain)
                    .accessibilityLabel("设置校园网账号").help("设置校园网账号")
            }
            Button(action: tool.openDetails) {
                ControlLabel(
                    title: tool.descriptor.name, subtitle: state,
                    subtitleColor: tool.summary.health == .needsAttention ? Palette(scheme).warning : nil,
                    compact: paired, chevron: !compact || tool.summary.health == .needsAttention)
            }.buttonStyle(.plain).help(tool.summary.label + " · 查看校园网详情")
            if tool.status.busy {
                ProgressView().controlSize(.small).frame(width: 24)
            } else if tool.settings.hasAccount && tool.summary.health != .needsAttention {
                SymbolButton(
                    symbol: "arrow.clockwise", title: tool.isEnabled ? "重试校园网登录" : "检查校园网",
                    size: paired ? 24 : 30, fontSize: 13
                ) {
                    if tool.isEnabled {
                        tool.retry()
                    } else if tool.authorized {
                        tool.diagnose()
                    } else {
                        tool.openDetails()
                    }
                }
            }
        }
        .padding(.horizontal, 11).frame(maxWidth: .infinity, minHeight: 55)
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
        guard tool.settings.hasAccount else { return "统一认证和上网网关共用同一账号" }
        switch tool.accountReadiness {
        case .unknown: return "两站共用，已存入本机钥匙串"
        case .ready: return "两站共用，已验证可静默读取"
        case .legacy: return "迁移旧记录需授权一次，也可直接更新账号"
        case .unavailable: return "无法静默读取，请解锁钥匙串或更新账号"
        }
    }

    var body: some View {
        SettingsBody {
            VStack(alignment: .leading, spacing: 15) {
                PrimarySetting(
                    active: tool.isEnabled,
                    title: "自动登录校园网", detail: tool.detailText,
                    warning: tool.status.summary.health == .needsAttention,
                    switchLabel: tool.isEnabled ? "已开启" : "已关闭"
                ) {
                    SwitchView(label: "自动登录", binding: tool.toolEnabledBinding)
                        .disabled(tool.editingKeychain).testLocation("campus.auto")
                }
                ToolSections([
                    ToolSection("campus.access", "账号与权限"),
                    ToolSection(
                        "campus.options", "连接选项", targets: ["campus.behavior"],
                        attention: tool.settings.clearsFullList),
                ]) { section in
                    if section == "campus.access" {
                        SettingsGroup(title: "") {
                            if tool.authorized || tool.status.busy {
                                status
                                SettingDivider()
                            }
                            SettingLine(
                                title: "校园账号",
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
                                    action(
                                        tool.settings.hasAccount ? "更新账号" : "添加账号",
                                        accent: !tool.settings.hasAccount
                                    ) {
                                        tool.accountError = nil
                                        tool.showAccount = true
                                    }.testLocation("campus.account")
                                }.disabled(tool.editingKeychain)
                            }
                            SettingDivider()
                            SettingLine(title: "识别 Wi‑Fi 名称", note: "macOS 需要定位权限，工具箱不读取坐标") {
                                if tool.authorized {
                                    Label("已允许", systemImage: "checkmark").labelStyle(.titleAndIcon)
                                        .font(.system(size: 12.5, weight: .medium)).foregroundStyle(p.accent)
                                } else {
                                    action("允许访问", accent: false, click: tool.requestAccess)
                                }
                            }
                            SettingDivider()
                            SettingLine(
                                title: "允许第二站使用 HTTP",
                                note: tool.settings.needsCMCCConsent
                                    ? "目前仅限两个 SDTEC 网络，HTTP 可能泄露密码。"
                                    : "仅限支持的校园网。网页可能被篡改，密码可能泄露。"
                            ) {
                                SwitchView(
                                    label: "允许第二站使用 HTTP",
                                    binding: Binding(
                                        get: { tool.settings.allowHTTP },
                                        set: { value in
                                            if value { showRisk = true } else { tool.setHTTP(false) }
                                        }), mini: true
                                ).disabled(!tool.settings.hasAccount || tool.editingKeychain).testLocation(
                                    "campus.http")
                            }
                            if tool.settings.needsCMCCConsent {
                                SettingDivider()
                                SettingLine(title: "CMCC 的第二站登录", note: "已支持自动检测，HTTP 登录需单独确认") {
                                    action("允许 CMCC", accent: true) { showRisk = true }
                                        .disabled(tool.editingKeychain)
                                }
                            }
                            SettingDivider()
                            SettingLine(title: "支持的网络", note: CampusLink.coverage) {
                                if let diagnostics = tool.diagnostics {
                                    action("网络诊断", accent: false, click: diagnostics.context.openDetails)
                                        .help(diagnostics.campusHint)
                                }
                            }
                        }
                    } else {
                        SettingsGroup(title: "") {
                            SettingLine(
                                title: "设备满时清空在线设备",
                                note: "第二站提示已满时，逐台下线并重登一次。其他设备会断网，保留设备绑定。"
                            ) {
                                SwitchView(
                                    label: "设备满时清空在线设备",
                                    binding: Binding(
                                        get: { tool.settings.clearsFullList }, set: tool.setClearOnLimit),
                                    mini: true
                                ).testLocation("campus.clearOnLimit")
                            }
                            SettingDivider()
                            SettingLine(title: "收起系统认证窗口", note: "仅在自动登录运行时接管校园网认证") {
                                SwitchView(
                                    label: "收起系统认证窗口",
                                    binding: Binding(get: { tool.settings.quiet }, set: tool.setQuiet),
                                    mini: true)
                            }
                            SettingDivider()
                            SettingLine(title: "菜单栏提示", note: "显示连接进度，成功后自动收起") {
                                ToolActionGroup(spacing: 8) {
                                    SymbolButton(symbol: "play.circle", title: "预览连接动画", size: 28, fontSize: 16) {
                                        tool.banner.preview()
                                    }.disabled(tool.status.busy)
                                    SwitchView(
                                        label: "菜单栏提示",
                                        binding: Binding(get: { tool.settings.showBanner }, set: tool.setBanner),
                                        mini: true)
                                }
                            }
                        }.id("campus.behavior")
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

    private var status: some View {
        let warning = tool.status.summary.health == .needsAttention
        let checked =
            tool.currentSSID == nil
            ? nil : tool.lastCheck.map { "上次检测 " + $0.formatted(date: .omitted, time: .shortened) }
        return SettingLine(
            title: tool.status.busy ? (tool.isEnabled ? "正在登录" : "正在检查") : tool.status.summary.label,
            note: tool.status.busy ? nil : checked
        ) {
            if tool.status.busy {
                ProgressView().controlSize(.small)
            } else if tool.authorized {
                ToolActionGroup(spacing: 5) {
                    if warning || tool.status == .detected(.first) || tool.status == .detected(.second) {
                        SymbolButton(symbol: "safari", title: "用默认浏览器手动登录", action: tool.manualLogin)
                    }
                    action(tool.isEnabled ? "重试登录" : "检查校园网", accent: false) {
                        if tool.isEnabled { tool.retry() } else { tool.diagnose() }
                    }
                }
            }
        }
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
            HStack(spacing: 12) {
                PaneIcon(page: .tool("campus"), size: 38)
                VStack(alignment: .leading, spacing: 3) {
                    Text("校园账号").font(.headline)
                    Text("用于统一认证和上网网关，密码只存入本机钥匙串。")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            Grid(alignment: .trailing, horizontalSpacing: 10, verticalSpacing: 10) {
                GridRow {
                    Text("账号")
                    TextField("校园账号", text: $name).textContentType(.username)
                }
                GridRow {
                    Text("密码")
                    SecureField("密码", text: $password).textContentType(.password)
                }
            }.textFieldStyle(.roundedBorder).controlSize(.large).disabled(tool.editingKeychain)
            SettingsNote("第一站选择「苏大网关」，第二站使用同一账号。不会读取浏览器中保存的密码。")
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
