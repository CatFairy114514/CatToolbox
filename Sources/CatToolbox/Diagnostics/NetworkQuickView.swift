import SwiftUI
import ToolboxKit

/// Each card owns a visibility token. ViewThatFits may replace the card when scrolling
/// becomes necessary, and the main network page can be open at the same time.
struct NetworkQuickView: View {
    let tool: NetworkTool
    @Environment(\.contentVisible) private var visible
    @Environment(\.colorScheme) private var scheme
    @LocalState private var panel = UUID()
    private var p: Palette { Palette(scheme) }
    private var selection: LineSelection { tool.lines }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Button(action: tool.context.openDetails) {
                    HStack(spacing: 9) {
                        ControlIcon(symbol: outletIcon, active: tool.route?.primary != nil)
                        ControlLabel(
                            title: tool.descriptor.name,
                            subtitle: tool.route?.split == true ? "IPv4 与 IPv6 分流" : tool.activeRoute,
                            subtitleColor: tool.route?.kind == .iphone ? p.warning : nil)
                    }.contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("网络诊断，" + tool.activeRoute)
                .help("查看网络诊断和首选线路")
                if let status = selection.status, status.recovery != nil {
                    ControlAction(title: "恢复") {
                        tool.applyQuickLine(.restore, before: status, from: panel)
                    }
                    .disabled(!selection.canRestore || tool.running || tool.access.busy)
                    .accessibilityLabel("恢复原网络服务顺序")
                    .help("恢复工具箱首次调整前的网络服务顺序，连接可能短暂中断")
                } else if selection.issue != nil {
                    SymbolButton(symbol: "arrow.clockwise", title: "刷新线路与实际出口", size: 28, fontSize: 13) {
                        tool.refreshConfiguration()
                    }.disabled(selection.reading || selection.applying)
                }
                ControlAction(
                    title: tool.running ? "取消" : "诊断",
                    symbol: tool.running ? "xmark" : "waveform.path.ecg",
                    action: tool.toggle
                )
                .disabled(selection.applying).accessibilityLabel(tool.actionTitle)
                .help(tool.actionTitle)
            }.padding(.trailing, 2)
            if tool.route?.split == true {
                Text(tool.activeRoute).font(.system(size: 12, weight: .medium))
                    .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 5)
            }
            if let status = selection.status {
                controls(status)
            } else if selection.issue == nil {
                HStack(spacing: 7) {
                    ProgressView().controlSize(.small)
                    Text("正在读取本机线路…").foregroundStyle(p.secondary)
                }.padding(.leading, 5).frame(height: 44)
            }
            if let issue = selection.issue {
                Text(issue.message).font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(p.warning).fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 5)
            } else {
                result.padding(.horizontal, 5)
            }
        }
        .padding(.horizontal, 11).padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear { present(visible) }
        .onChange(of: visible) { _, now in present(now) }
        .onDisappear { selection.setVisible(false, for: .quick(panel)) }
    }

    private func present(_ value: Bool) {
        selection.setVisible(value, for: .quick(panel))
        if value { tool.refreshRoute() }
    }

    private var outletIcon: String {
        switch tool.route?.kind {
        case .wifi: "wifi"
        case .iphone: "iphone.gen3"
        case .ethernet: "cable.connector"
        default: "network"
        }
    }

    @ViewBuilder private var result: some View {
        if selection.applying || tool.running {
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text(selection.applying ? "正在切换" : "正在诊断")
            }.font(.system(size: 12)).foregroundStyle(p.secondary)
        } else if tool.route?.kind == .iphone && tool.summary.label.contains("iPhone USB") {
            Text("可能使用手机流量").font(.system(size: 11.5)).foregroundStyle(p.warning)
        } else if tool.report != nil || tool.notice != nil {
            ToolStatusLabel(summary: tool.summary)
        } else if selection.note != nil && selection.status?.recovery != nil
            && selection.status?.lines.preferred?.connected == false
        {
            Text("首选线路接入后生效").font(.system(size: 11.5)).foregroundStyle(p.secondary)
        }
    }

    private func controls(_ status: LineStatus) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 0), spacing: 5), count: 3), spacing: 5) {
            ForEach([NetworkRoute.Kind.wifi, .iphone, .ethernet], id: \.self) { kind in
                ForEach(status.lines.options(for: kind)) { line in cell(line, in: status) }
            }
        }
    }

    private func cell(_ line: NetworkLine, in status: LineStatus) -> some View {
        let current = line.enabled && (tool.route?.primary == line.device || tool.route?.ipv6 == line.device)
        let preferred = status.lines.preferred?.id == line.id
        let title = status.lines.compactTitle(line)
        let state =
            line.enabled
            ? (line.connected || current ? "已接入" : "未接入")
            : (line.id.isEmpty ? "未配置" : "已停用")
        let subtitle = (preferred ? "首选 · " : "") + state
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        let hint = help(line, title: title, preferred: preferred)
        return Button {
            tool.applyQuickLine(.prefer(line.id), before: status, from: panel)
        } label: {
            VStack(spacing: 3) {
                HStack(spacing: 4) {
                    Image(systemName: line.symbol).font(.system(size: 11.5, weight: .medium))
                    Text(title).font(.system(size: 11.75, weight: .semibold)).singleLine().minimumScaleFactor(0.8)
                }.foregroundStyle(current ? p.accent : p.text)
                Text(subtitle).font(.system(size: 10.5, weight: .medium)).singleLine()
                    .foregroundStyle(current ? p.accent : p.secondary)
            }
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(
                current ? p.blue.opacity(p.dark ? 0.24 : 0.15) : p.ink.opacity(p.dark ? 0.091 : 0.054), in: shape
            )
            .overlay {
                if current { shape.strokeBorder(p.accent.opacity(0.52), lineWidth: 1).allowsHitTesting(false) }
            }
            .contentShape(shape)
        }
        .buttonStyle(Touchable(radius: 11, scale: 0.98))
        .disabled(!line.enabled || selection.applying || selection.reading || tool.running || tool.access.busy)
        .accessibilityLabel(title + "，" + (current ? "当前出口，" : "") + subtitle)
        .accessibilityAddTraits(preferred ? .isSelected : [])
        .accessibilityHint(hint)
        .help(hint)
    }

    private func help(_ line: NetworkLine, title: String, preferred: Bool) -> String {
        guard line.enabled else { return "请在系统设置的「网络」中检查此服务" }
        if tool.running { return "诊断结束后可以切换首选线路" }
        let name = line.name.isEmpty || title == line.name ? title : title + "（" + line.name + "）"
        let action = preferred ? name + "已是首选。" : "将" + name + "设为系统首选，连接可能短暂中断。"
        let when = line.connected ? "" : "接入后生效。"
        return action + when + (line.kind == .iphone ? "可能使用手机流量。" : "")
    }
}
