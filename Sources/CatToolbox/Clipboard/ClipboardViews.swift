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
    @LocalState private var turns = 0.0
    @Environment(\.colorScheme) private var scheme
    @Environment(\.catMotion) private var motion
    var body: some View {
        Button {
            if motion { withAnimation(.smooth(duration: 0.57)) { turns += 360 } }
            tool.refresh(.manual)
        } label: {
            Image(systemName: "arrow.clockwise")
                .font(.system(size: 13.5, weight: .medium))
                .rotationEffect(.degrees(turns))
                .foregroundStyle(Palette(scheme).secondary)
                .frame(width: 31, height: 31)
                .liquid(Circle())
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
    var body: some View {
        Group {
            if tool.manual {
                ToolActionButton(
                    title: tool.rules.matches(tool.report.remote) ? "结束手动暂停" : "恢复同步",
                    symbol: "play.fill", highlighted: true, compact: compact
                ) { tool.endPause() }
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
                ToolActionButton(
                    title: "打开 Unic", symbol: "arrow.up.right.square", highlighted: true, compact: compact
                ) {
                    tool.openApplication(.unic)
                }
            } else {
                ActionMenu(
                    title: tool.report.owned ? "延长暂停" : "暂停同步", symbol: "pause.fill", highlighted: false,
                    small: compact, glass: true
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

struct ClipboardQuick: View {
    let tool: ClipboardTool
    @LocalState private var surfaceID = UUID()
    @Environment(\.contentVisible) private var visible
    var body: some View {
        ToolQuickCard(title: tool.descriptor.name, openDetails: tool.openDetails) {
            SwitchView(label: "自动切换", binding: tool.automaticBinding, mini: true, showText: true)
        } content: {
            LinkArtwork(state: tool.summary, compact: true)
                .padding(.vertical, 17)
            HStack(spacing: 8) {
                QuickRule(title: "主控时暂停", symbol: "arrow.up.right", binding: tool.directionBinding(control: true))
                    .help("Mac 控制其他电脑时暂停同步")
                QuickRule(
                    title: "被控时暂停", symbol: "arrow.down.left", binding: tool.directionBinding(control: false)
                )
                .help("其他设备控制 Mac 时暂停同步")
            }.disabled(!tool.rules.enabled)
            Hairline().padding(.top, 14).padding(.bottom, 10)
            HStack(spacing: 6) {
                ConnectionLabel(tool: tool, compact: true)
                Spacer(minLength: 1)
                ToolActionGroup(spacing: 7) {
                    HoldActions(tool: tool, compact: true).fixedSize()
                    RefreshButton(tool: tool)
                }
            }.frame(minHeight: 33)
        }.onChange(of: visible, initial: true) { _, now in tool.visible(now, from: surfaceID) }
            .onDisappear { tool.visible(false, from: surfaceID) }
    }
}

struct ClipboardDetail: View {
    let tool: ClipboardTool
    @LocalState private var surfaceID = UUID()
    @Environment(\.catMotion) private var motion
    @Environment(\.contentVisible) private var visible
    var body: some View {
        ToolPage(title: tool.descriptor.name, subtitle: tool.detailMessage) {
            SwitchView(label: "自动切换", binding: tool.automaticBinding, showText: true)
        } content: {
            linkCard
            ruleSection
            connectionSection
        }
        .onChange(of: visible, initial: true) { _, now in tool.visible(now, from: surfaceID) }
        .onDisappear { tool.visible(false, from: surfaceID) }
        .animation(motion ? Motion.quick : nil, value: tool.isEnabled)
    }

    private var linkCard: some View {
        let shape = RoundedRectangle(cornerRadius: 21, style: .continuous)
        return VStack(spacing: 0) {
            LinkArtwork(state: tool.summary, compact: false)
                .padding(.horizontal, 39).padding(.top, 20).padding(.bottom, 17)
            Hairline().padding(.horizontal, 17)
            HStack(spacing: 10) {
                ConnectionLabel(tool: tool)
                Spacer(minLength: 3)
                ToolActionGroup {
                    HoldActions(tool: tool)
                    RefreshButton(tool: tool)
                }
            }.frame(height: 55).padding(.horizontal, 17)
        }
        .background { LinkPanelBackground().clipShape(shape) }
        .tile(21)
    }
    private var ruleSection: some View {
        SettingsGroup(title: "自动切换规则") {
            SettingLine(symbol: "arrow.up.right", title: "从此 Mac 控制其他电脑时暂停", height: 48) {
                SwitchView(label: "本机主控时暂停", binding: tool.directionBinding(control: true), mini: true)
            }
            SettingDivider()
            SettingLine(symbol: "arrow.down.left", title: "其他设备控制此 Mac 时暂停", height: 48) {
                SwitchView(label: "本机被控时暂停", binding: tool.directionBinding(control: false), mini: true)
            }
            SettingDivider()
            SettingLine(symbol: "clock.arrow.circlepath", title: "远控结束后恢复同步", height: 48) {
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
        }.disabled(!tool.isEnabled).opacity(tool.isEnabled ? 1 : 0.57)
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
        SettingsGroup(title: "连接") {
            SettingLine(symbol: "display", title: "Unic 同步设备", height: 48) {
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
                        ClipboardTool.RelatedApp.unic.url == nil)
                    Button("打开 UU 远程…") { tool.openApplication(.uu) }.disabled(
                        ClipboardTool.RelatedApp.uu.url == nil)
                    Button("重新检测") { tool.refresh(.manual) }
                }.help(tool.report.selected?.device ?? "选择要暂停的 Windows 设备")
            }
            SettingDivider()
            SettingLine(symbol: "timer", title: "检查远控状态", height: 48) {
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
