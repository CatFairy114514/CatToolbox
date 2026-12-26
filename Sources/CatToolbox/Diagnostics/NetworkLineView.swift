import SwiftUI

struct NetworkLineView: View {
    let tool: NetworkTool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.contentVisible) private var visible
    private var p: Palette { Palette(scheme) }
    private var selection: LineSelection { tool.lines }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Text("网络服务顺序").font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                Spacer(minLength: 6)
                if tool.route?.split == true || tool.route?.kind == .tunnel {
                    Text(tool.activeRoute).font(.system(size: 12)).foregroundStyle(p.secondary)
                }
                SymbolButton(symbol: "arrow.clockwise", title: "刷新线路与实际出口", size: 24, fontSize: 12) {
                    tool.refreshConfiguration()
                }.disabled(selection.applying || selection.reading)
            }.padding(.horizontal, ToolMetrics.rowInset)
            VStack(alignment: .leading, spacing: 0) {
                if let lines = selection.status?.lines {
                    choices(lines)
                } else if selection.reading {
                    HStack(spacing: 9) {
                        ProgressView().controlSize(.small)
                        Text("正在读取本机线路…")
                    }.padding(14)
                }
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 4) {
                        if let issue = selection.issue {
                            Text(issue.message).foregroundStyle(p.warning)
                        }
                        Text(explanation).foregroundStyle(selection.pending == nil ? p.secondary : p.warning)
                    }
                    .font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    actions.disabled(tool.access.busy)
                }.padding(.horizontal, ToolMetrics.rowInset).padding(.vertical, 12)
                SettingDivider()
                NetworkPermissionRow(tool: tool).padding(.horizontal, ToolMetrics.rowInset).padding(.vertical, 10)
            }.tile()
        }
        .id("net.order")
        .onChange(of: visible, initial: true) { _, now in selection.setVisible(now) }
        .onDisappear { selection.setVisible(false) }
    }

    private var explanation: String {
        if selection.applying { return "正在更新系统网络服务顺序…" }
        if tool.running { return "诊断结束后可更改首选线路。" }
        if let selected = selection.selected, selection.pending != nil {
            let when = selected.connected ? "优先使用所选线路。" : "未接入，连接后优先使用。"
            let cost = selected.kind == .iphone ? "可能消耗手机流量。" : ""
            return when + cost + "将更改这台 Mac 的服务顺序，可能短暂断网。"
        }
        if selection.status == nil { return "请检查系统设置中的网络服务。" }
        return (selection.note ?? "") + "首选未接入时可走其他线路。VPN 或应用可能另行选路。"
    }

    @ViewBuilder private var actions: some View {
        if selection.applying {
            ProgressView().controlSize(.small)
        } else if let lines = selection.status?.lines {
            ToolActionGroup(spacing: 6) {
                if selection.pending != nil, let current = lines.preferred {
                    ToolActionButton(title: "取消", compact: true) { selection.select(current.id) }.testLocation(
                        "net.cancel")
                } else if selection.status?.recovery != nil {
                    ToolActionButton(title: "恢复原顺序", compact: true) {
                        guard !tool.running else { return }
                        selection.apply(restoring: true)
                    }
                    .testLocation("net.restore")
                    .disabled(!selection.canRestore || tool.running)
                    .help("恢复本工具首次调整前的系统网络服务顺序，连接可能短暂中断")
                }
                ToolActionButton(title: "设为首选", highlighted: selection.canApply, compact: true) {
                    guard !tool.running else { return }
                    selection.apply(restoring: false)
                }
                .testLocation("net.apply")
                .disabled(!selection.canApply || tool.running)
            }.fixedSize()
        }
    }

    private func choices(_ lines: NetworkLines) -> some View {
        ForEach([NetworkRoute.Kind.wifi, .iphone, .ethernet], id: \.self) { kind in
            ForEach(lines.options(for: kind)) { line in
                button(line, title: lines.title(line), state: line.id.isEmpty ? "未配置" : state(line, lines: lines))
                SettingDivider()
            }
        }
    }

    private func state(_ line: NetworkLine, lines: NetworkLines) -> String {
        guard line.enabled else { return "已停用" }
        let preferred = line.id == lines.preferred?.id
        let route = tool.route
        let link: String
        if route?.primary == line.device {
            link = route?.split == true ? "IPv4 出口" : "当前出口"
        } else if route?.ipv6 == line.device {
            link = "IPv6 出口"
        } else {
            link = line.connected ? "已接入" : "未接入"
        }
        return (preferred ? "首选 · " : "") + link
    }

    private func button(_ line: NetworkLine, title: String, state: String) -> some View {
        let selected = !line.id.isEmpty && selection.selected?.id == line.id
        return Button {
            selection.select(line.id)
        } label: {
            HStack(spacing: 10) {
                Text(title).font(.body).singleLine().minimumScaleFactor(0.86)
                Spacer(minLength: 4)
                Text(state).font(.system(size: 12.5)).foregroundStyle(p.secondary).singleLine()
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(selected ? p.blue : p.inactive.opacity(0.52))
            }.padding(.horizontal, ToolMetrics.rowInset).frame(height: 41).contentShape(.rect)
        }
        .buttonStyle(Touchable(radius: 9, scale: 1))
        .testLocation("net.line.\(line.kind)")
        .disabled(!line.enabled || selection.applying || tool.running)
        .accessibilityLabel(title + "，" + state)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityHint(line.enabled ? "选择后，点设为首选以更改系统顺序" : "请在系统设置中检查此服务")
        .help(line.name.isEmpty ? title : line.name + " · " + line.device)
    }
}
