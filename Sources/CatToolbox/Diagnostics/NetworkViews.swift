import SwiftUI
import ToolboxKit

extension NetworkTool {
    var campusHint: String {
        if running { return "正在检查默认出口与网页访问…" }
        if let report {
            return
                "\(report.date.formatted(date: .omitted, time: .shortened))  ·  \(summary.label)  ·  \(report.campus.title)"
        }
        return notice ?? "只检查连接和代理，不会提交账号或下线设备。"
    }

    var advice: String {
        if running { return "正在检查系统网页访问和校园网直连。可随时取消。" }
        if let report { return report.conclusion.advice }
        if route?.kind == .iphone { return "当前可能使用手机流量。可在「首选线路」中调整网络服务顺序。" }
        return "检查三个网站，在校园 Wi-Fi 下同时核对认证状态。"
    }
}

struct NetworkDetailView: View {
    let tool: NetworkTool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.contentVisible) private var visible
    private var p: Palette { Palette(scheme) }

    private var conciseAdvice: String {
        if let report = tool.report, !tool.running, tool.notice == nil,
            report.pages.count == NetworkProbe.sites.count, report.pages.allSatisfy({ $0.check == .passed })
        {
            return
                "\(report.pages.count) 个站点均可访问  ·  \(report.date.formatted(date: .omitted, time: .shortened)) 检测"
        }
        return tool.advice
    }

    private var outletNote: String? {
        guard let route = tool.route else { return "等待系统提供网络信息" }
        if route.split { return "IPv4 和 IPv6 出口不同，右侧显示 IPv4" }
        if route.kind == .iphone { return "可能使用手机流量，实际用量取决于应用" }
        if route.kind == .tunnel { return "VPN 或隧道可能接管部分连接" }
        return route.ipv4 == nil && route.ipv6 != nil ? "系统当前的 IPv6 主接口" : nil
    }

    private var proxyNote: String? {
        guard let proxies = tool.route?.proxies else { return "未读到系统代理配置" }
        if proxies.isEmpty { return nil }
        return proxies.map(\.rawValue).joined(separator: " · ") + " 已配置"
    }

    private var directNote: String {
        switch tool.report?.campus {
        case .noAccess: "可到「校园网」允许识别 Wi-Fi 名称"
        case .outside: "仅在指定校园 Wi-Fi 上检查直连"
        case .busy, .manual: "为避免干扰登录，本次跳过直连检查"
        case .unavailable: "等待 Wi-Fi 接口就绪后再试"
        case .direct(.login): "仅识别认证入口，请在校园网工具中登录"
        case .direct(.online): "通过校园 Wi-Fi 独立访问多个站点"
        case .direct(.unknown): "未确认联网，也未识别到有效的认证入口"
        case nil: "不使用校园账号，不更改登录设置"
        }
    }

    var body: some View {
        SettingsBody {
            VStack(alignment: .leading, spacing: 10) {
                PrimarySetting(
                    active: tool.running,
                    title: tool.summary.label,
                    detail: conciseAdvice, warning: tool.summary.health == .needsAttention
                ) {
                    if tool.running { ProgressView().controlSize(.small) }
                    PrimaryAction(
                        title: tool.actionTitle,
                        symbol: tool.running ? "stop.fill" : tool.report == nil ? "play.fill" : "arrow.clockwise",
                        stopping: tool.running, action: tool.toggle
                    )
                    .disabled(tool.lines.applying).testLocation("net.diagnose")
                }
                ToolSections([
                    ToolSection("net.overview", "连接状态", targets: ["net.report"]),
                    ToolSection(
                        "net.lines", "首选线路", targets: ["net.order"],
                        attention: tool.lines.issue != nil || tool.lines.pending != nil),
                ]) { section in
                    if section == "net.lines" {
                        NetworkLineView(tool: tool)
                    } else {
                        SettingsGroup(title: "") {
                            SettingLine(title: "默认出口", note: outletNote) {
                                value(tool.route?.label ?? "待获取", warning: tool.route?.kind == .iphone)
                            }
                            SettingDivider()
                            SettingLine(title: "系统代理", note: proxyNote) {
                                value(tool.route?.proxyLabel ?? "待获取")
                            }
                            SettingDivider()
                            SettingLine(title: "校园网直连", note: directNote) {
                                HStack(spacing: 7) {
                                    value(tool.report?.campus.title ?? (tool.running ? "检测中" : "未检查"))
                                    if let campus = tool.campus {
                                        SymbolButton(
                                            symbol: "chevron.right", title: "前往校园网",
                                            size: 25, fontSize: 11, action: campus.openDetails)
                                    }
                                }
                            }
                            SettingDivider()
                            websites
                        }
                    }
                }
            }
        }
        .onChange(of: visible, initial: true) { _, now in if now { tool.refreshRoute() } }
    }

    private func value(_ text: String, warning: Bool = false) -> some View {
        Text(text).font(.system(size: 13, weight: .medium)).foregroundStyle(warning ? p.warning : p.text)
    }

    private var websiteSummary: String {
        guard let report = tool.report else { return tool.running ? "检查中" : "尚未诊断" }
        let passed = report.pages.filter { $0.check == .passed }
        guard passed.count == NetworkProbe.sites.count,
            let low = passed.map(\.milliseconds).min(), let high = passed.map(\.milliseconds).max()
        else { return "\(passed.count) / \(NetworkProbe.sites.count) 个站点可访问" }
        return low == high ? "\(low) ms" : "\(low) – \(high) ms"
    }

    private var websites: some View {
        return Group {
            MoreSettings(
                id: "net.report", title: "网页访问详情",
                value: websiteSummary,
                attention: tool.report != nil && tool.summary.health == .needsAttention
            ) {
                ForEach(NetworkProbe.sites, id: \.self) { id in
                    if id != NetworkProbe.sites.first { SettingDivider() }
                    let sample = tool.report?.pages.first { $0.id == id }
                    let ok = sample?.check == .passed
                    SettingLine(
                        symbol: sample == nil ? "globe" : ok ? "checkmark.circle.fill" : "exclamationmark.circle",
                        title: id.host, height: 44, symbolAccent: ok
                    ) {
                        HStack(spacing: 10) {
                            if let sample {
                                Text("\(sample.milliseconds) ms").font(.system(size: 12, design: .rounded))
                                    .monospacedDigit().foregroundStyle(p.secondary)
                                value(sample.check.label, warning: !ok)
                            } else {
                                Text(tool.running ? "检查中…" : "待检查").foregroundStyle(p.secondary).font(.callout)
                            }
                        }
                    }
                }
                SettingsNote("耗时包括解析、代理和 HTTPS 请求。各应用可能使用独立的代理或网络路径。结果保留 5 分钟，切换网络后请重新诊断。")
                    .padding(.horizontal, 10).padding(.bottom, 12)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}
