import SwiftUI
import ToolboxKit

extension SceneTool: ToolboxModule {
    func quickView() -> AnyView { AnyView(SceneCard(tool: self)) }
    func detailView() -> AnyView { AnyView(ScenePage(tool: self)) }

    func quickAlert() -> AnyView? {
        guard needsRecovery || holdProblem != nil || (isEnabled && !outage.state.shouldHold) else { return nil }
        return AnyView(
            Button(action: context.openDetails) {
                Label(needsRecovery ? "待恢复" : "检查情景", systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.orange)
            }.buttonStyle(.plain).help(summary.label))
    }

    var cableLabel: String {
        switch network.wired {
        case true: network.wiredAddress == nil ? "有线待分配 IP" : "有线已连接"
        case false: "未接网线"
        case nil: "有线状态未知"
        }
    }

    var displayLabel: String {
        guard isEnabled, power.source == .ac, holding else { return "跟随系统" }
        if preview { return "等待空闲" }
        return display.status.rawValue
    }

    var holdLabel: String {
        if holdProblem != nil { return holding ? "释放失败" : "未确认" }
        if holding { return "已防止闲置睡眠" }
        return isEnabled ? "已暂停" : "未申请"
    }
}

private struct SceneTime: View {
    let tool: SceneTool
    var compact = false
    @Environment(\.contentVisible) private var visible
    @Environment(\.catStaticPreview) private var still

    var body: some View {
        if tool.isEnabled {
            if visible && !still {
                TimelineView(.periodic(from: .now, by: 15)) { _ in label }
            } else {
                label
            }
        }
    }

    private var label: some View {
        let remaining = tool.remaining()
        let text = compact && remaining != nil ? "剩余 \(remaining ?? 0) 分钟" : "已运行 " + tool.elapsed()
        return Text(text).font(.system(size: compact ? 11.5 : 12.5, weight: .medium))
            .monospacedDigit().singleLine()
    }
}

private struct SceneCard: View {
    let tool: SceneTool
    @Environment(\.colorScheme) private var scheme

    @Environment(\.systemPair) private var systemPair
    var body: some View {
        let p = Palette(scheme)
        if systemPair {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 5) {
                    Button(action: tool.context.openDetails) {
                        HStack(spacing: 8) {
                            ControlIcon(
                                symbol: "moon.stars.fill", active: tool.isEnabled, tint: Color(rgb: 0x885beb),
                                size: 36)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(tool.isEnabled ? "MC 服务器" : "情景模式")
                                    .font(.system(size: 13.5, weight: .semibold))
                                if tool.isEnabled && tool.summary.health == .active {
                                    SceneTime(tool: tool, compact: true).foregroundStyle(p.secondary)
                                } else {
                                    Text(tool.summary.label).font(.system(size: 11.5, weight: .medium))
                                        .foregroundStyle(p.tone(tool.summary.health))
                                }
                            }.lineLimit(1).minimumScaleFactor(0.83)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }.contentShape(.rect)
                    }.buttonStyle(.plain)
                        .help("情景模式 · MC 服务器 · " + tool.summary.label + " · 打开设置")
                    SwitchView(label: "MC 服务器模式", binding: tool.toolEnabledBinding, mini: true)
                        .disabled(!tool.canSwitch)
                        .help(tool.isEnabled ? "回到日常工作" : "开启 MC 服务器模式")
                }
                Button(action: tool.context.openDetails) {
                    HStack(spacing: 6) {
                        Image(systemName: tool.power.source == .ac ? "powerplug.fill" : "battery.50percent")
                        Text(tool.power.level)
                        Spacer(minLength: 1)
                        Image(systemName: "cable.connector")
                        Text(tool.cableLabel)
                    }.font(.system(size: 12, weight: .medium)).foregroundStyle(p.text)
                        .lineLimit(1).minimumScaleFactor(0.83)
                        .padding(.horizontal, 8).frame(height: 26).contentShape(.rect)
                }.buttonStyle(.plain).help(tool.summary.label + " · " + tool.power.source.rawValue + " · 查看详细设置")
            }.padding(.horizontal, 14)
        } else {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 7) {
                    Button(action: tool.context.openDetails) {
                        HStack(spacing: 10) {
                            ControlIcon(symbol: "switch.2", active: tool.isEnabled)
                            ControlLabel(
                                title: tool.descriptor.name, subtitle: tool.summary.label,
                                subtitleColor: tool.summary.health == .needsAttention ? p.warning : nil)
                        }.contentShape(.rect)
                    }.buttonStyle(.plain).help("查看情景模式的电源、屏幕和断电保护设置")
                    SwitchView(label: "MC 服务器模式", binding: tool.toolEnabledBinding, mini: true, showText: true)
                        .disabled(!tool.canSwitch)
                }
                if tool.isEnabled {
                    HStack(spacing: 4) {
                        Image(systemName: tool.power.source == .ac ? "powerplug" : "battery.50percent")
                        Text(
                            [tool.power.source.rawValue, tool.cableLabel, tool.power.level].joined(
                                separator: " · ")
                        )
                        .monospacedDigit().singleLine().minimumScaleFactor(0.85)
                        Spacer(minLength: 0)
                        SceneTime(tool: tool, compact: true)
                    }
                    .font(.system(size: 11.5, weight: .medium)).foregroundStyle(p.secondary)
                    .padding(.horizontal, 2)
                }
            }
            .padding(.horizontal, 11).padding(.vertical, 9)
        }
    }
}

private struct ScenePage: View {
    let tool: SceneTool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.catMotion) private var animate
    @LocalState private var keep = false
    private var p: Palette { Palette(scheme) }
    private var backup: SceneSettings? { tool.recovery.receipt?.baseline ?? tool.recovery.settings }

    var body: some View {
        SettingsBody {
            VStack(alignment: .leading, spacing: 11) {
                PrimarySetting(
                    active: tool.isEnabled,
                    title: "MC 服务器模式",
                    detail: tool.isEnabled || tool.summary.health == .needsAttention
                        ? tool.summary.label : "接电时防止闲置睡眠，断电时按设定时间缓冲。",
                    warning: tool.summary.health == .needsAttention, switchLabel: tool.isEnabled ? "已开启" : "已关闭"
                ) {
                    SwitchView(label: "MC 服务器模式", binding: tool.toolEnabledBinding)
                        .disabled(!tool.canSwitch).testLocation("scene.toggle")
                }
                if tool.needsRecovery { SettingsGroup(title: "") { recovery } }
                ToolSections([
                    ToolSection(
                        "scene.overview", "运行概况", targets: ["scene.status"],
                        attention: !tool.monitor.warnings.isEmpty || tool.holdProblem != nil),
                    ToolSection(
                        "scene.energy", "屏幕与电池", targets: ["scene.policy", "scene.battery"],
                        attention: tool.alerts.failed),
                    ToolSection("scene.restore", "高级设置", targets: ["scene.recovery"]),
                ]) { section in
                    switch section {
                    case "scene.energy":
                        VStack(alignment: .leading, spacing: 5) {
                            SettingsGroup(title: "") {
                                screen
                                SettingDivider()
                                SettingLine(title: "断电缓冲", note: "到期或电量低于 20% 时解除情景防睡眠。接回电源后重新生效。") {
                                    minutes("断电缓冲", \.graceMinutes, ScenePreferences.graceOptions)
                                }
                                SettingDivider()
                                MoreSettings(
                                    id: "scene.battery", title: "电池与通知", value: tool.alerts.permission.rawValue,
                                    attention: tool.alerts.failed
                                ) { battery }

                            }.id("scene.policy")
                        }
                    case "scene.restore":
                        if !tool.needsRecovery {
                            SettingsGroup(title: "") { recovery }
                        } else {
                            SettingsNote("请先核对上方待恢复的原有设置。")
                        }
                    default:
                        current
                    }
                }
            }
        }
        .alert("保留当前系统设置？", isPresented: $keep) {
            Button("取消", role: .cancel) {}
            Button("保留并清除记录", role: .destructive) { tool.keepCurrentSettings() }
        } message: {
            Text("请先在系统设置里核对接电低电量模式。清除后，工具箱将无法再按这份记录恢复。")
        }
    }

    private var current: some View {
        VStack(alignment: .leading, spacing: 9) {
            SettingsGroup(title: "") {
                SettingLine(title: "情景防睡眠") {
                    HStack(spacing: 10) {
                        SceneTime(tool: tool).foregroundStyle(.secondary)
                        value(tool.holdLabel, warning: tool.holdProblem != nil)
                    }
                }
                SettingDivider()
                SettingLine(title: "供电与连接") {
                    value(
                        tool.power.source.rawValue + " · " + tool.power.level + " · " + tool.cableLabel,
                        warning: tool.isEnabled && tool.network.wired != true)
                }
                SettingDivider()
                SettingLine(
                    title: tool.displayLabel,
                    note: "熄灭所有显示器，移动鼠标或按键唤醒。"
                ) {
                    ToolActionButton(title: "立即熄屏", action: tool.turnOffDisplay).testLocation("scene.off")
                }
                SettingDivider()
                MoreSettings(
                    id: "scene.status", title: "运行状态", value: tool.network.outlet,
                    attention: !tool.monitor.warnings.isEmpty
                ) {
                    power
                    SettingDivider()
                    network
                    SettingDivider()
                    resources
                }
            }
            if tool.power.globalSleepDisabled == true {
                SettingsNote("系统已全局禁睡。断电保护结束或退出后，Mac 仍可能不会自动睡眠。", warning: true)
            }
            if let issue = tool.holdProblem ?? tool.recovery.problem ?? tool.manualProblem ?? tool.notice {
                warning(issue)
            }
            if tool.slowPowerEvents { warning("未能注册电源通知，改为每 10 秒检查供电。") }
            if let left = tool.remaining() {
                warning("外接电源已断开，缓冲剩余约 \(left) 分钟。低于 20% 将提前结束。")
            }
            if tool.isEnabled && tool.network.wired == false {
                warning("未连接有线网络。请检查拓展坞与网线，当前线路保持不变。")
            }
        }
        .animation(animate ? Motion.quick : nil, value: tool.isEnabled)
    }

    private func warning(_ message: String) -> some View {
        SettingsNote(message, warning: true)
    }

    private func value(_ text: String, warning: Bool = false) -> some View {
        Text(text).font(.system(size: 13, weight: .medium)).monospacedDigit()
            .foregroundStyle(warning ? p.warning : p.text)
            .multilineTextAlignment(.trailing).fixedSize(horizontal: false, vertical: true)
    }

    private var power: some View {
        Group {
            SettingLine(title: "电池状态") { value(tool.power.level + " · " + tool.power.charge.rawValue) }
            SettingDivider()
            SettingLine(title: "全局禁睡", note: "只读系统设置。情景防睡眠不改变合盖或主动睡眠的行为。") {
                value(
                    tool.power.globalSleepDisabled.map { $0 ? "已开启" : "已关闭" } ?? "未知",
                    warning: tool.power.globalSleepDisabled == true)
            }
            SettingDivider()
            SettingLine(title: "当前性能策略", note: performanceNote) {
                value(
                    tool.power.lowPower.map { $0 ? "低电量模式" : "正常调度" } ?? "未知",
                    warning: tool.isEnabled && tool.power.source == .ac && tool.power.lowPower != false)
            }
        }
    }

    private var performanceNote: String {
        if tool.recovery.writing { return "正在核对接电低电量模式，请留意系统授权提示。" }
        if tool.needsRecovery { return "上次情景的接电设置仍待核对。请查看下方「高级设置与恢复」。" }
        if tool.recovery.receipt?.acLowPower == .relinquished { return "保留外部更改或未授权的设置，本次不再自动调整。" }
        if tool.recovery.receipt?.acLowPower == .changed { return "已关闭接电低电量模式，退出时核对并恢复。" }
        return "仅在接电低电量模式开启时申请更改。电池设置和温控保持原样。"
    }

    private func minutes(_ title: String, _ key: WritableKeyPath<ScenePreferences, Int>, _ choices: [Int])
        -> some View
    {
        let selected = tool.preferences[keyPath: key]
        return ActionMenu(title: "\(selected) 分钟", glass: true) {
            Picker(
                title,
                selection: Binding(
                    get: { tool.preferences[keyPath: key] },
                    set: { tool.change(key, to: $0) })
            ) {
                ForEach(choices, id: \.self) { Text("\($0) 分钟").tag($0) }
            }.pickerStyle(.inline)
        }.accessibilityLabel(title + "，\(selected) 分钟")
    }

    private var screen: some View {
        Group {
            SettingLine(
                title: "接电空闲后自动熄屏",
                note: "服务器模式下生效。常亮、远控或视频防熄屏期间暂缓。"
            ) {
                minutes("自动熄屏", \.displayMinutes, ScenePreferences.displayOptions)
            }
            if let native = backup?.ac.display, native > 0 && native < tool.preferences.displayMinutes {
                SettingDivider()
                SettingLine(title: "系统可能更早熄屏", note: "保留系统原有的 \(native) 分钟时限，不推迟锁屏。") {
                    EmptyView()
                }
            }
        }
    }

    private var battery: some View {
        Group {
            SettingLine(
                title: "建议充电上限 \(tool.server.suggestedLimit ?? 80)%",
                note: "无法自动读取或设置上限。到「电池 → 充电」点信息按钮查看，手动设置会保留。"
            ) {
                ToolActionButton(title: "电池设置", symbol: "arrow.up.forward") { tool.openSettings() }
            }
            SettingDivider()
            SettingLine(
                title: "系统通知 · " + tool.alerts.permission.rawValue,
                note: tool.alerts.failed ? "系统未接收通知，请检查通知设置。" : "首次开启时申请。断电、缓冲结束、网线断开或资源异常时提醒。未授权时保留活动记录。"
            ) {
                ToolActionButton(title: "通知设置", symbol: "arrow.up.forward") {
                    tool.openSettings(notifications: true)
                }
            }
        }
    }

    private var network: some View {
        Group {
            SettingLine(title: "当前网络", note: "只读本机状态，保留 Wi-Fi 和系统服务顺序。") {
                value(tool.network.outlet)
            }
            SettingDivider()
            SettingLine(title: "有线网络") {
                value(tool.cableLabel, warning: tool.network.wired != true)
            }
            SettingDivider()
            SettingLine(
                title: "局域网 IP",
                note: tool.network.wiredAddress != nil ? "优先显示有线网口地址。" : "可用的本机网络地址。"
            ) {
                value(tool.network.wiredAddress ?? tool.network.address ?? "未获取")
                    .frame(maxWidth: 250, alignment: .trailing).textSelection(.enabled)
            }
        }
    }

    private var resources: some View {
        let stats = tool.monitor.metrics
        return VStack(spacing: 0) {
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 18) {
                GridRow {
                    metric("cpu", "CPU 使用率", DashboardValue.percent(tool.monitor.cpu))
                    metric(
                        "memorychip", "内存使用",
                        stats.memory.map {
                            DashboardValue.memory($0.used) + " / " + DashboardValue.memory($0.total)
                        } ?? "—")
                }
                GridRow {
                    metric("waveform.path.ecg", "内存压力", stats.pressure.rawValue)
                    metric("internaldrive", "硬盘剩余", stats.available.map(DashboardValue.storage) ?? "—")
                }
                GridRow {
                    metric("thermometer.medium", "系统热状态", stats.heat)
                    metric("clock", "最近采样", tool.monitor.updated.map(DashboardValue.clock) ?? "—")
                }
            }.padding(17)
            ForEach(tool.monitor.warnings, id: \.rawValue) { risk in
                warning(risk.title).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 17)
                    .padding(.bottom, 10)
            }
            Hairline()
            SettingLine(
                title: "详情页每 5 秒更新，服务器后台每分钟检查一次。",
                note: "磁盘低于 20 GB、内存压力连续偏高 3 分钟或热状态严重时提醒。"
            ) { EmptyView() }
        }
    }

    private func metric(_ symbol: String, _ name: String, _ reading: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Label(name, systemImage: symbol).font(.system(size: 12)).foregroundStyle(p.secondary)
            Text(reading).font(.system(size: 16, weight: .semibold, design: .rounded))
                .monospacedDigit().foregroundStyle(p.ink).fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func policy(_ source: SceneSettings.Supply?) -> String {
        func time(_ number: Int?) -> String {
            number.map { $0 == 0 ? "永不" : "\($0) 分钟" } ?? "未知"
        }
        let low = source?.lowPower.map { $0 ? "开" : "关" } ?? "未知"
        return "睡眠 \(time(source?.sleep)) · 熄屏 \(time(source?.display)) · 低电量模式 \(low)"
    }

    private var recovery: some View {
        MoreSettings(
            id: "scene.recovery", title: "高级设置与恢复", value: tool.needsRecovery ? "待恢复" : "",
            attention: tool.needsRecovery
        ) {
            SettingLine(
                title: tool.recovery.pending ? "原有电源设置" : "系统电源设置",
                note: "接电　" + policy(backup?.ac) + "\n电池　" + policy(backup?.battery)
            ) {
                SymbolButton(symbol: "arrow.clockwise", title: "刷新状态") { tool.refresh(.manual) }
            }
            SettingDivider()
            SettingLine(
                title: "切回日常工作",
                note: "停止情景，释放临时请求。仅恢复本次更改且仍由工具箱管理的设置。"
            ) {
                ToolActionButton(title: "恢复原有系统设置") { tool.restore() }
                    .disabled(
                        tool.phase != .idle || !(tool.isEnabled || tool.needsRecovery || tool.holdProblem != nil))
            }
            if tool.needsRecovery && tool.phase == .idle {
                SettingDivider()
                SettingLine(
                    title: "已手动核对",
                    note: "如果已经在系统设置中处理完毕，可保留当前值并清除恢复记录。"
                ) {
                    ToolActionButton(title: "保留当前设置…") { keep = true }
                }
            }
        }
    }
}
