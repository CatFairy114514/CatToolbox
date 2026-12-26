import SwiftUI
import ToolboxKit

extension ResourceWatchTool: ToolboxModule {
    var pairsInQuickPanel: Bool { true }
    func quickView() -> AnyView { AnyView(WatchQuickView(tool: self)) }
    func quickAlert() -> AnyView? {
        guard isEnabled, let event = book.active else { return nil }
        return AnyView(WatchShortcut(tool: self, eventID: event.id))
    }
    func detailView() -> AnyView { AnyView(WatchDetailView(tool: self)) }
}

private struct WatchShortcut: View {
    let tool: ResourceWatchTool
    let eventID: UUID
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let pending = tool.level == .clear
        let color = pending ? Palette(scheme).secondary : tool.level.color(Palette(scheme))
        let text = pending ? "待复核" : tool.level.title
        Button {
            tool.show(.event(eventID))
        } label: {
            Label(text, systemImage: pending ? "questionmark.circle" : tool.level.symbol)
                .font(.system(size: 12, weight: .semibold)).lineLimit(1)
                .foregroundStyle(color)
                .padding(.horizontal, 10).frame(height: 28)
                .background(color.opacity(0.13), in: .capsule)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("内存与磁盘预警，" + text + "，查看事件")
        .help("查看内存与磁盘预警详情")
    }
}

extension WatchLevel {
    func color(_ p: Palette) -> Color {
        switch self {
        case .clear: p.accent
        case .yellow: Color(rgb: p.dark ? 0xf3d783 : 0x805b09)
        case .orange: Color(rgb: p.dark ? 0xffb374 : 0xb2510b)
        case .red: p.danger
        }
    }
}

extension SampleIssue {
    var label: String {
        switch self {
        case .exited: "进程已退出"
        case .denied: "读取受限"
        case .unsupported: "接口不支持"
        case .temporary: "暂时不可用"
        case .timeout: "读取超时"
        }
    }
}

extension WatchPoint {
    var focusLabel: String {
        if let censusIssue { return censusIssue.label }
        if focusComplete && focusCount == 0 { return "未运行" }
        guard let focus else { return "覆盖不全" }
        return (focusComplete ? "" : "至少 ") + WatchValue.reading(focus, for: .services)
    }

    var coverageLabel: String {
        if let censusIssue { return "进程列表" + censusIssue.label }
        var parts = ["足迹可读 \(readable)/\(count)"]
        if denied > 0 { parts.append("\(denied) 个权限受限") }
        if unknownNames > 0 { parts.append("\(unknownNames) 个名称未知") }
        if count > denied + readable { parts.append("\(count - denied - readable) 个暂不可用") }
        return parts.joined(separator: " · ")
    }
}

extension ResourceWatchTool {
    var stamp: String {
        guard let lastSuccess else { return isEnabled ? "尚无读数" : "未采样" }
        return lastSuccess.formatted(date: .omitted, time: .standard)
    }
    var symbol: String {
        if !isEnabled { return "power" }
        if level != .clear { return level.symbol }
        if stale || point?.hasData != true || book.active != nil { return "clock" }
        return point?.missingSources.isEmpty == false ? "info.circle" : WatchLevel.clear.symbol
    }
    var hint: String {
        if !isEnabled { return "每分钟检查一次，异常时提醒。仅监测，不自动清理。" }
        if stale { return "上次采样已过期，复测后再判断当前风险。" }
        guard let point else { return "正在读取启动盘、已用交换和可读进程的内存足迹。" }
        if level == .red { return "请先保存工作，再打开活动监视器查看内存和交换使用情况。" }
        if level == .orange { return "启动盘空间偏低，请检查已用交换和正在增长的进程。" }
        if level == .yellow { return "有内存指标异常。可在记录中查看原因和首次发现时间。" }
        if book.active?.unknown == true { return "已保留上次异常，等待有效读数确认恢复。" }
        if !point.hasData { return "本轮读数不可用。系统会在下一分钟重试。" }
        if !point.missingSources.isEmpty {
            return point.missingSources.map(\.rawValue).joined(separator: "、") + "读数不全，下轮自动复测。其他指标仍可预警。"
        }
        if point.denied > 0 { return "正监测磁盘、交换和可读进程。macOS 保护的进程不计入增长趋势。" }
        return "仅记录异常与恢复。关闭窗口后继续监测。"
    }
}

private struct WatchSwitch: View {
    let tool: ResourceWatchTool
    var compact = false
    @LocalState private var confirm = false
    var body: some View {
        let binding = Binding(
            get: { tool.isEnabled },
            set: { value in
                if value && !tool.settings.explained { confirm = true } else { tool.setEnabled(value) }
            })
        Group {
            if compact {
                ControlToggle(
                    title: "内存与磁盘预警", symbol: "bell.fill",
                    isOn: binding, tint: Color(rgb: 0xef831d), size: 36)
            } else {
                SwitchView(label: "监测", binding: binding).testLocation("watch.toggle")
            }
        }
        .alert("开启内存与磁盘预警？", isPresented: $confirm) {
            Button("取消", role: .cancel) {}
            Button("开启监测") { tool.setEnabled(true) }
        } message: {
            Text(
                "每分钟检查启动盘、已用交换和可读进程的内存足迹。异常摘要只保存在本机。关窗后继续，退出工具箱后停止。\n\n系统通知需单独开启，用于提醒首次异常和风险升级。不会自动清理或结束进程。"
            )
        }
    }
}

struct WatchQuickView: View {
    let tool: ResourceWatchTool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.quickPair) private var paired
    @Environment(\.systemPair) private var systemPair
    private var p: Palette { Palette(scheme) }
    private var detail: String {
        guard tool.isEnabled, let point = tool.point else { return tool.stateText }
        return "可用 " + WatchValue.disk(point.disk) + " · 交换 " + WatchValue.reading(point.swap, for: .swap)
    }
    private var state: String {
        if tool.settingFailed { return "设置未保存" }
        if tool.book.failed { return "记录未保存" }
        if !tool.isEnabled { return "已关闭" }
        if tool.level != .clear { return tool.level.title }
        if tool.book.active != nil { return "待复核" }
        if !paired, tool.point?.missingSources.isEmpty == true, !tool.stale { return detail }
        return tool.stateText
    }
    private var watchHelp: String {
        if !tool.isEnabled { return tool.hint }
        return "\(tool.riskText) · \(tool.stateText)\n\(detail) · \(tool.stamp)"
    }
    var body: some View {
        let risk = tool.level != .clear || tool.settingFailed || tool.book.failed
        if systemPair {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 0) {
                    WatchSwitch(tool: tool, compact: true)
                    Spacer(minLength: 0)
                    SymbolButton(
                        symbol: "chevron.right", title: "查看资源预警", size: 25, fontSize: 11,
                        action: tool.context.openDetails)
                }
                Button(action: tool.context.openDetails) {
                    ControlLabel(
                        title: tool.descriptor.name, subtitle: state,
                        subtitleColor: risk ? p.warning : nil, chevron: false)
                }.buttonStyle(.plain).help(watchHelp)
            }.padding(.horizontal, 14)
        } else {
            HStack(spacing: paired ? 8 : 10) {
                WatchSwitch(tool: tool, compact: true)
                Button(action: tool.context.openDetails) {
                    ControlLabel(
                        title: paired ? "资源预警" : tool.descriptor.name,
                        subtitle: state,
                        subtitleColor: risk ? (tool.level == .clear ? p.warning : tool.level.color(p)) : nil,
                        compact: paired)
                }.buttonStyle(.plain)
                    .accessibilityLabel(tool.descriptor.name)
                    .accessibilityValue(state + "，" + detail)
                    .help(watchHelp)
            }
            .padding(.horizontal, 11).frame(maxWidth: .infinity, minHeight: 55)
        }
    }
}

struct WatchDetailView: View {
    let tool: ResourceWatchTool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.contentVisible) private var visible
    private var p: Palette { Palette(scheme) }

    var body: some View {
        SettingsBody {
            VStack(alignment: .leading, spacing: 12) {
                PrimarySetting(
                    active: tool.isEnabled,
                    title: "监测内存和磁盘",
                    detail: tool.hint, warning: tool.level != .clear || tool.stale,
                    switchLabel: tool.isEnabled ? "已开启" : "已关闭"
                ) {
                    WatchSwitch(tool: tool)
                }
                ToolSections([
                    ToolSection("watch.overview", "监测概况"),
                    ToolSection("watch.options", "通知与预警", targets: ["watch.rules", "watch.services"]),
                ]) { section in
                    if section == "watch.overview" {
                        VStack(alignment: .leading, spacing: 18) {
                            headline
                            records
                            if let point = tool.point, tool.isEnabled {
                                measurements(point)
                            }

                        }
                    } else {
                        SettingsGroup(title: "") {
                            preferences
                            SettingDivider()
                            MoreSettings(id: "watch.rules", title: "预警条件", value: "磁盘、交换空间及进程") { explanation }
                            SettingDivider()
                            MoreSettings(
                                id: "watch.services", title: "重点服务与进程趋势",
                                value: tool.isEnabled ? tool.point?.focusLabel ?? "正在读取" : ""
                            ) {
                                if let point = tool.point, tool.isEnabled {
                                    targets(point)
                                } else {
                                    SettingLine(title: tool.isEnabled ? "正在采样…" : "开启监测后显示可读进程的内存足迹。") {
                                        EmptyView()
                                    }
                                }
                            }
                        }

                    }
                }
            }
        }
        .onChange(of: visible, initial: true) { _, on in if on { tool.checkPermission() } }
        .sheet(isPresented: Binding(get: { tool.page != nil }, set: { if !$0 { tool.page = nil } })) {
            WatchHistoryView(tool: tool)
        }
    }

    private var headline: some View {
        SettingsGroup(title: "") {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(tool.riskText).font(.body).foregroundStyle(
                        tool.isEnabled ? tool.level.color(p) : p.secondary)
                    if tool.isEnabled {
                        Text(tool.stateText + " · " + tool.stamp).font(.system(size: 11.5))
                            .foregroundStyle(.secondary).monospacedDigit()
                    }
                }
                Spacer(minLength: 0)
                if tool.isEnabled {
                    ToolActionButton(title: tool.checking ? "采样中" : "复测", compact: true) { tool.refresh(.manual) }
                        .disabled(tool.checking || tool.preview)
                }
                ToolActionButton(
                    title: "活动监视器", symbol: "arrow.up.right", compact: true,
                    action: tool.openActivityMonitor
                ).disabled(tool.preview)
                ToolActionButton(title: "查看记录", compact: true) { tool.page = .history }.testLocation(
                    "watch.history")
            }.padding(.horizontal, ToolMetrics.rowInset).padding(.vertical, 12)
        }
    }

    private func measurements(_ point: WatchPoint) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                ToolSectionTitle(title: tool.stale ? "上次读数" : "当前读数")
                Spacer()
                Text(
                    point.windowCount < WatchLimits.window
                        ? "趋势样本 \(point.windowCount)/\(WatchLimits.window)" : "近 10 分钟变化"
                ).font(.system(size: 12)).foregroundStyle(p.secondary)
            }.padding(.horizontal, 4)
            HStack(alignment: .top, spacing: 0) {
                metric(
                    "启动盘可用", value: point.diskIssue?.label ?? WatchValue.disk(point.disk),
                    delta: point.diskChange, flag: .disk)
                Divider()
                metric(
                    "已用交换", value: point.swapIssue?.label ?? WatchValue.reading(point.swap, for: .swap),
                    delta: point.swapChange, flag: .swap)
                Divider()
                metric("重点服务合计", value: point.focusLabel, delta: point.focusChange, flag: .services)
            }.fixedSize(horizontal: false, vertical: true).padding(.vertical, 13).tile()
        }
    }

    private func metric(_ title: String, value: String, delta: Int64?, flag: WatchKey) -> some View {
        let cause = tool.book.active?.causes.first { $0.active && $0.key == flag && !$0.uncertain }
        return VStack(alignment: .leading, spacing: 7) {
            Text(title).font(.system(size: 12.5, weight: .medium)).foregroundStyle(p.secondary)
            Text(value).font(.system(size: 18, weight: .semibold)).monospacedDigit()
                .foregroundStyle(tool.stale ? p.secondary : (cause?.level.color(p) ?? p.ink))
                .lineLimit(1).minimumScaleFactor(0.66)
            Text(WatchValue.delta(delta)).foregroundStyle(p.secondary)
                .font(.system(size: 11.5)).lineLimit(1).minimumScaleFactor(0.8)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 15)
    }

    private func targets(_ point: WatchPoint) -> some View {
        Group {
            ForEach(point.targets, id: \.name) { target in
                let text =
                    target.count == 0
                    ? (point.unknownNames == 0 ? "未运行" : "未确认")
                    : target.readable == 0
                        ? "读取受限"
                        : (target.readable < target.count ? "至少 " : "") + WatchValue.size(target.bytes)
                SettingLine(title: target.name, height: 38) {
                    Text(point.censusIssue?.label ?? text).font(.system(size: 12.5)).foregroundStyle(p.text)
                }
                SettingDivider()
            }
            SettingLine(symbol: "chart.line.uptrend.xyaxis", title: "单进程持续增长", note: point.coverageLabel) {
                let active = tool.book.active?.causes.filter { $0.key.isGrowth && $0.active }.count ?? 0
                let state =
                    point.readable == 0
                    ? "无法判断"
                    : point.recheck == true
                        ? "复测不计入趋势"
                        : (point.evaluatedProcesses ?? 0) > 0
                            ? "已检查 \(point.evaluatedProcesses ?? 0) 个" : "积累样本中"
                Text(active > 0 ? "\(active) 项待查" : state)
                    .font(.system(size: 12.5)).foregroundStyle(active > 0 ? p.warning : p.secondary)
            }
        }
    }

    @ViewBuilder private var records: some View {
        if let event = tool.book.items.first {
            SettingsGroup(title: "最近异常") {
                SettingLine(
                    symbol: event.ongoing ? event.peak.symbol : "checkmark.circle",
                    title: event.ongoing
                        ? (tool.stale || !tool.isEnabled || event.unknown ? "待复核" : event.level.title) : "已恢复",
                    note: "首次发现 " + event.opened.formatted(date: .abbreviated, time: .shortened)
                        + " · " + event.reasons
                ) {
                    ToolActionButton(title: "查看详情", compact: true) { tool.page = .detail(event.id) }.testLocation(
                        "watch.detail")
                }
            }
        }
        if tool.book.failed || tool.settingFailed {
            Text(tool.settingFailed ? "设置未保存，下次启动将使用旧设置。" : "记录未能读取或保存。监测开启时仍会在内存中判断风险。")
                .font(.system(size: 12.5)).foregroundStyle(p.warning)
        }
    }

    private var preferences: some View {
        Group {
            SettingLine(
                title: "首次异常或风险升级时提醒",
                note: tool.permission.rawValue + " · 通知中隐藏进程名"
            ) {
                ToolActionGroup {
                    ToolActionButton(title: "测试通知", compact: true, action: tool.sendTest)
                        .disabled(!tool.isEnabled || !tool.settings.notifications || !tool.permission.permitted)
                    SwitchView(
                        label: "系统通知",
                        binding: Binding(get: { tool.settings.notifications }, set: tool.setNotifications),
                        mini: true)
                }
            }
            if tool.permission == .denied || tool.notificationNote != nil {
                SettingDivider()
                SettingLine(
                    symbol: "info.circle",
                    title: tool.permission == .denied ? "可在「系统设置 → 通知」中允许工具箱通知。" : tool.notificationNote ?? ""
                ) { EmptyView() }
            }
        }
    }

    private var explanation: some View {
        Group {
            SettingLine(
                title: "启动盘低于 15 GB 时橙色预警，低于 5 GB 时红色紧急",
                note: "可用空间按数据卷实际可用块计算。恢复需要连续两轮达标。"
            ) { EmptyView() }.testLocation("watch.rule.disk")
            SettingDivider()
            SettingLine(
                title: "已用交换超过 8 GB，或重点服务足迹合计超过 2 GB",
                note: "内存足迹包含压缩相关记账，不等同于物理内存或磁盘占用。"
            ) { EmptyView() }
            SettingDivider()
            SettingLine(
                title: "同一进程约 10 分钟净增至少 1 GB",
                note: "11 个有效分钟样本中至少上升 8 次。睡眠、缺测、进程重启会中断趋势。"
            ) { EmptyView() }
        }
    }
}
