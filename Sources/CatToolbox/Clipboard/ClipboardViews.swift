import ClipboardCore
import SwiftUI
import ToolboxKit

extension ClipboardTool {
    func quickView() -> AnyView { AnyView(ClipboardQuick(tool: self)) }
    func detailView() -> AnyView { AnyView(ClipboardDetail(tool: self)) }
    var automaticBinding: Binding<Bool> {
        toolEnabledBinding
    }
    func directionBinding(control: Bool) -> Binding<Bool> {
        Binding(
            get: { control ? self.rules.whenControlling : self.rules.whenControlled },
            set: { self.changeDirection(control: control, enabled: $0) })
    }
}

private struct RefreshButton: View {
    let tool: ClipboardTool
    var compact = false
    @LocalState private var turns = 0.0
    @Environment(\.colorScheme) private var scheme
    @Environment(\.catMotion) private var motion
    var body: some View {
        Button {
            if motion { withAnimation(.smooth(duration: 0.57)) { turns += 360 } }
            tool.refresh(.manual)
        } label: {
            let icon = Image(systemName: "arrow.clockwise")
                .font(.system(size: 13.5, weight: .medium))
                .rotationEffect(.degrees(turns))
                .foregroundStyle(Palette(scheme).secondary)
                .frame(width: 31, height: 31)
            if compact {
                icon.background(Palette(scheme).chip, in: .circle)
            } else {
                icon.liquid(Circle())
            }
        }.buttonStyle(Touchable(radius: 15.5))
            .disabled(tool.isChecking)
            .help("重新检测 UU 和 Unic 状态")
            .accessibilityLabel("重新检测")
    }
}

private struct HoldActions: View {
    let tool: ClipboardTool
    var compact = false
    @Environment(\.catMotion) var motion

    @ViewBuilder private func command(_ title: String, symbol: String, action: @escaping () -> Void) -> some View
    {
        if compact {
            ControlAction(title: title, symbol: symbol, emphasized: true, action: action)
        } else {
            ToolActionButton(title: title, symbol: symbol, highlighted: true, action: action)
        }
    }

    var body: some View {
        Group {
            if tool.manual {
                command(
                    tool.rules.matches(tool.report.remote) ? "结束手动暂停" : "恢复同步",
                    symbol: "play.fill", action: tool.endPause
                )
                .disabled(tool.isActing)
                .help("结束手动暂停，继续遵循远控切换条件")
                .contextMenu {
                    Button("从现在起暂停 15 分钟") { tool.manualPause(seconds: 900) }
                    Button("从现在起暂停 1 小时") { tool.manualPause(seconds: 3600) }
                    Button("暂停至手动恢复") { tool.manualPause(seconds: nil) }
                }
            } else if tool.report.issue == .unicNotRunning || tool.report.issue == .missingLink
                || tool.report.issue == .externalPause
                || tool.report.selected?.enabled == false && !tool.report.owned
            {
                command("打开 Unic", symbol: "arrow.up.right.square") {
                    tool.openApplication(.unic)
                }.disabled(!tool.mayOpenApplications)
            } else {
                ActionMenu(
                    title: tool.report.owned ? "延长暂停" : "暂停同步", symbol: "pause.fill", highlighted: false,
                    small: compact, glass: !compact
                ) {
                    Button("暂停 15 分钟") { tool.manualPause(seconds: 900) }
                    Button("暂停 1 小时") { tool.manualPause(seconds: 3600) }
                    Divider()
                    Button("暂停至手动恢复") { tool.manualPause(seconds: nil) }
                }
                .disabled(!tool.availableForPause)
                .help("只暂停已选 Windows 通道")
            }
        }.animation(motion ? Motion.quick : nil, value: tool.manual)
    }
}

private struct HoldTimer: View {
    let date: Date
    @Environment(\.contentVisible) private var visible
    var body: some View {
        if visible {
            TimelineView(.periodic(from: .now, by: 1)) { tick in
                let seconds = max(0, Int(ceil(date.timeIntervalSince(tick.date))))
                let time = String(format: "%02d:%02d", seconds / 60, seconds % 60)
                Text("剩余 \(time)").monospacedDigit().contentTransition(.numericText(countsDown: true))
            }
        } else {
            Text("已暂停")
        }
    }
}

private struct ConnectionLabel: View {
    let tool: ClipboardTool
    var compact = false
    @Environment(\.colorScheme) var scheme
    var body: some View {
        let p = Palette(scheme)
        HStack(spacing: 7) {
            if let message = tool.lastNotice {
                Text(message).foregroundStyle(p.accent).singleLine().minimumScaleFactor(0.83)
            } else if tool.manual {
                Image(systemName: "clock").font(.system(size: 12))
                if let date = tool.report.hold.deadline {
                    HoldTimer(date: date)
                } else {
                    Text("等待手动恢复").singleLine()
                }
            } else {
                Circle().fill(tool.report.remote.inSession ? p.blue : p.inactive.opacity(0.76)).frame(
                    width: 6, height: 6)
                Text("UU 远程").foregroundStyle(p.text).singleLine()
                Text(tool.remoteLabel).singleLine()
            }
        }
        .font(.system(size: compact ? 12 : 12.5, weight: .regular))
        .foregroundStyle(p.secondary)
    }
}

private struct QuickRule: View {
    let title: String
    let symbol: String
    let binding: Binding<Bool>
    @Environment(\.colorScheme) private var scheme
    @Environment(\.catMotion) private var motion
    var body: some View {
        let p = Palette(scheme)
        let selected = binding.wrappedValue
        Button {
            binding.wrappedValue.toggle()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 12, weight: .medium))
                Text(title).font(.system(size: 12, weight: .medium))
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 11, weight: .semibold))
                    .contentTransition(motion ? .symbolEffect(.replace) : .identity)
            }.frame(maxWidth: .infinity, minHeight: 32)
        }
        .buttonStyle(Touchable(radius: 16, resting: selected ? p.softBlue : p.chip))
        .foregroundStyle(selected ? p.accent : p.secondary)
        .accessibilityValue(selected ? "已启用" : "已关闭")
        .animation(motion ? Motion.quick : nil, value: selected)
    }
}

struct ClipboardOptions: View {
    let tool: ClipboardTool
    var body: some View {
        VStack(spacing: 9) {
            HStack(spacing: 7) {
                QuickRule(
                    title: "主控时暂停", symbol: "arrow.up.right",
                    binding: tool.directionBinding(control: true)
                )
                .help("Mac 控制其他电脑时暂停同步")
                QuickRule(
                    title: "被控时暂停", symbol: "arrow.down.left",
                    binding: tool.directionBinding(control: false)
                )
                .help("其他设备控制 Mac 时暂停同步")
            }
            .disabled(!tool.rules.enabled)
            HStack(spacing: 7) {
                ControlAction(title: "详细设置", symbol: "slider.horizontal.3", action: tool.openDetails)
                Spacer(minLength: 0)
                HoldActions(tool: tool, compact: true).fixedSize()
                RefreshButton(tool: tool, compact: true)
            }.frame(minHeight: 31)
        }
    }
}

struct ClipboardQuick: View {
    let tool: ClipboardTool
    @Environment(\.quickPair) private var paired
    @LocalState private var surfaceID = UUID()
    @LocalState private var hovering = false
    @Environment(\.contentVisible) private var visible
    @Environment(\.quickExpansion) private var expansion
    @Environment(\.catStaticPreview) private var still
    @Environment(\.colorScheme) private var scheme
    @Environment(\.catMotion) private var animate
    private var p: Palette { Palette(scheme) }
    private var expanded: Bool { expansion.wrappedValue == tool.descriptor.id }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: paired ? 7 : 10) {
                ControlToggle(
                    title: "剪贴板自动切换", symbol: "doc.on.clipboard.fill",
                    isOn: tool.automaticBinding, tint: Color(rgb: 0x14a86c), size: paired ? 36 : 38)
                Button {
                    withAnimation(animate ? .smooth(duration: 0.20) : nil) {
                        expansion.wrappedValue = expanded ? nil : tool.descriptor.id
                    }
                } label: {
                    HStack(spacing: 6) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 7) {
                                Text(paired ? "剪贴板" : tool.descriptor.name).font(
                                    .system(size: 13.5, weight: .semibold))
                                if expanded && !paired {
                                    Text(tool.isEnabled ? "自动已开" : "自动已关")
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(tool.isEnabled ? p.accent : p.secondary)
                                }
                            }
                            Group {
                                if paired { Text(shortStatus) } else { summary }
                            }
                            .font(.system(size: 11.5, weight: .medium)).singleLine().minimumScaleFactor(0.86)
                            .foregroundStyle(tool.summary.health == .needsAttention ? p.warning : p.secondary)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10.5, weight: .semibold))
                            .rotationEffect(.degrees(expanded ? 90 : 0))
                            .foregroundStyle(p.text)
                            .frame(width: paired ? 21 : 28, height: paired ? 21 : 28)
                            .background(p.ink.opacity(hovering || expanded ? 0.12 : 0), in: .circle)
                            .animation(animate ? Motion.quick : nil, value: hovering)
                    }
                    .frame(minHeight: 43).contentShape(.rect)
                }.buttonStyle(.plain)
                    .onHover { if !still { hovering = $0 } }
                    .help(expanded ? "收起剪贴板控制" : "展开暂停、同步规则和详情")
                    .accessibilityLabel((expanded ? "收起" : "展开") + "剪贴板控制")
                    .accessibilityValue(tool.summary.label + "，UU " + tool.remoteLabel)
            }
            .padding(.leading, 11).padding(.trailing, paired ? 10 : 15).frame(height: 60)
            if expanded && !paired {
                VStack(spacing: 9) {
                    Hairline()
                    ClipboardOptions(tool: tool)
                }
                .padding(.horizontal, 14).padding(.bottom, 12)
                .transition(animate ? .opacity : .identity)
            }
        }
        .onChange(of: visible, initial: true) { _, now in tool.visible(now, from: surfaceID) }
        .onDisappear { tool.visible(false, from: surfaceID) }
    }

    private var shortStatus: String {
        if tool.summary.health == .needsAttention { return "请检查" }
        if tool.manual && tool.isPaused { return "手动暂停" }
        if case .coolingDown = tool.report.decision { return "即将恢复" }
        if tool.report.owned && tool.report.decision == .automatic { return "远控暂停" }
        if tool.isPaused { return "已暂停" }
        if !tool.isEnabled { return "自动已关" }
        if tool.summary.health == .active { return "同步开启" }
        return tool.summary.label.count <= 5 ? tool.summary.label : "查看状态"
    }

    @ViewBuilder private var summary: some View {
        if tool.manual, tool.isPaused, tool.summary.health != .needsAttention {
            if let date = tool.report.hold.deadline {
                HStack(spacing: 4) {
                    Text("手动暂停 ·")
                    HoldTimer(date: date)
                }
            } else {
                Text("已暂停 · 等待手动恢复")
            }
        } else if let notice = tool.lastNotice {
            Text(notice)
        } else if !tool.isEnabled && !expanded {
            Text("自动切换已关 · " + tool.summary.label)
        } else {
            let text =
                tool.isPaused && tool.summary.health == .paused && tool.report.decision == .automatic
                ? "同步已暂停" : tool.summary.label
            Text(text + " · UU " + tool.remoteLabel)
        }
    }
}

struct ClipboardDetail: View {
    let tool: ClipboardTool
    @LocalState private var surfaceID = UUID()
    @Environment(\.catMotion) private var motion
    @Environment(\.contentVisible) private var visible
    var body: some View {
        SettingsBody {
            VStack(alignment: .leading, spacing: 15) {
                PrimarySetting(
                    active: tool.isEnabled,
                    title: "自动切换剪贴板",
                    detail: tool.detailMessage, warning: tool.summary.health == .needsAttention,
                    switchLabel: tool.isEnabled ? "已开启" : "已关闭"
                ) {
                    SwitchView(label: "自动切换", binding: tool.automaticBinding).testLocation("clip.auto")
                }
                ToolSections([
                    ToolSection("clip.sync", "同步状态"),
                    ToolSection("clip.rules", "暂停与恢复"),
                    ToolSection("clip.channel", "设备与通道"),
                ]) { section in
                    switch section {
                    case "clip.rules": ruleSection
                    case "clip.channel": connectionSection.id("clip.channel")
                    default:
                        SettingsGroup(title: "") {
                            SettingLine(title: tool.summary.label) {
                                HoldActions(tool: tool)
                            }
                            SettingDivider()
                            HStack(spacing: 8) {
                                ConnectionLabel(tool: tool)
                                Spacer(minLength: 3)
                                RefreshButton(tool: tool)
                            }.frame(height: 43).padding(.horizontal, ToolMetrics.rowInset)
                            SettingDivider()
                            SettingLine(title: "当前设备") { StatusValue(selection) }
                        }
                    }
                }
            }
        }
        .onChange(of: visible, initial: true) { _, now in tool.visible(now, from: surfaceID) }
        .onDisappear { tool.visible(false, from: surfaceID) }
        .animation(motion ? Motion.quick : nil, value: tool.isEnabled)
    }

    private var ruleSection: some View {
        SettingsGroup(title: "") {
            SettingLine(title: "这台 Mac 控制其他电脑时", height: 42) {
                SwitchView(label: "本机主控时暂停", binding: tool.directionBinding(control: true), mini: true)
            }
            SettingDivider()
            SettingLine(title: "其他设备控制这台 Mac 时", height: 42) {
                SwitchView(label: "本机被控时暂停", binding: tool.directionBinding(control: false), mini: true)
            }
            SettingDivider()
            SettingLine(title: "远控结束后恢复同步", height: 42) {
                ActionMenu(title: delayLabel(tool.rules.recoveryDelay), small: true) {
                    ForEach([0, 3, 6, 15, 30], id: \.self) { seconds in
                        Button {
                            tool.change { $0.recoveryDelay = seconds }
                        } label: {
                            choiceLabel(delayLabel(seconds), selected: tool.rules.recoveryDelay == seconds)
                        }
                    }
                }
            }
        }.disabled(!tool.isEnabled)
            .id("clip.rules")
    }
    private func delayLabel(_ delay: Int) -> String { delay == 0 ? "立即" : "\(delay) 秒后" }
    @ViewBuilder private func choiceLabel(_ title: String, selected: Bool) -> some View {
        if selected { Label(title, systemImage: "checkmark") } else { Text(title) }
    }
    private var selection: String {
        guard let link = tool.report.selected else { return tool.report.choices.isEmpty ? "暂无设备" : "选择设备" }
        if tool.report.choices.filter({ $0.device == link.device }).count > 1 {
            return String(link.device.prefix(15)) + " · " + String(link.id.suffix(4))
        }
        let text = link.device
        return text.count > 20 ? String(text.prefix(19)) + "…" : text
    }
    private var connectionSection: some View {
        SettingsGroup(title: "") {
            SettingLine(title: "Unic 同步设备", height: 42) {
                ActionMenu(title: selection, small: true) {
                    ForEach(tool.report.choices) { link in
                        let duplicate = tool.report.choices.filter({ $0.device == link.device }).count > 1
                        let title = link.device + (duplicate ? (" · " + link.id.suffix(4)) : "")
                        Button {
                            tool.select(link.id)
                        } label: {
                            choiceLabel(title, selected: link.id == tool.report.selectedID)
                        }.disabled(tool.report.selected != nil && (tool.report.owned || tool.manual))
                    }
                    if !tool.report.choices.isEmpty { Divider() }
                    Button("打开 Unic…") { tool.openApplication(.unic) }.disabled(
                        !tool.mayOpenApplications || ClipboardTool.RelatedApp.unic.url == nil)
                    Button("打开 UU 远程…") { tool.openApplication(.uu) }.disabled(
                        !tool.mayOpenApplications || ClipboardTool.RelatedApp.uu.url == nil)
                    Button("重新检测") { tool.refresh(.manual) }
                }.help(tool.report.selected?.device ?? "选择要暂停的 Windows 设备")
            }
            SettingDivider()
            SettingLine(title: "检查远控状态", height: 42) {
                ActionMenu(title: "每 \(tool.rules.checkEvery) 秒", small: true) {
                    ForEach([2, 3, 5, 10], id: \.self) { seconds in
                        Button {
                            tool.change { $0.checkEvery = seconds }
                        } label: {
                            choiceLabel("每 \(seconds) 秒", selected: tool.rules.checkEvery == seconds)
                        }
                    }
                }
            }
        }
    }
}
