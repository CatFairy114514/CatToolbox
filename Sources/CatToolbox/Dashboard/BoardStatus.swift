import SwiftUI
import ToolboxKit

struct BoardStatus: View {
    enum Section { case summary, detail, additional }
    let host: Host
    let layout: BoardLayout
    let monitor: Bool
    @Binding var details: Bool
    var section: Section = .summary
    @Environment(\.colorScheme) private var scheme
    private var p: Palette { Palette(scheme) }
    private var large: Bool { layout.expanded }
    private var size: CGSize { layout.statusSize }
    private var pad: CGFloat { large ? 24 : layout.rail ? 19 : 14 }
    private var line: CGFloat {
        if layout.rail { return min(50, max(21, size.height * 0.034)) }
        if layout.stacked { return min(32, size.height * 0.084) }
        return min(28, (size.height - 90) / 3)
    }
    private var titleHeight: CGFloat { large ? 27 : 22 }
    private var machine: MachineStatus? { host.dashboard.machine }
    private var point: DashboardPoint? { host.dashboard.displayedPoint }
    private var power: ScenePower? { machine?.power }
    private var display: MachineDisplay? { machine?.display }
    private var tools: [any ToolboxModule] { Array(host.arrangedTools.prefix(6)) }

    var body: some View {
        switch section {
        case .summary: status
        case .detail: compactDetails
        case .additional: additionalTools
        }
    }

    private var status: some View {
        VStack(spacing: 0) {
            if layout.rail {
                device
                spacer
                energy
                spacer
                Hairline()
                spacer
                connection
                spacer
                Hairline()
                spacer
                toolHeader
                Spacer(minLength: 1).frame(maxHeight: 8)
                links(tools, columns: 1, height: min(59, size.height * 0.044))
            } else if layout.stacked {
                HStack(spacing: 16) {
                    energy
                    Divider().frame(height: 4 * line + titleHeight)
                    connection
                }
                spacer
                Hairline()
                spacer
                toolHeader
                links(tools, columns: size.width >= 720 ? 3 : 2, height: size.height * 0.103)
            } else {
                compact
            }
        }
        .padding(.horizontal, pad)
        .padding(.vertical, layout.rail ? pad : 12)
        .frame(width: size.width, height: size.height)
        .modifier(
            BoardSheet(
                radius: layout.radius, embedded: layout.embedded, device: monitor && layout.rail,
                grouped: layout.joined))
    }

    /// Search and the detail button use the same inline expansion. No popovers floating
    /// over the graphs, and no extra window that could cover a remote session.
    private var compactDetails: some View {
        VStack(spacing: 13) {
            HStack(spacing: 8) {
                let hardware = machine?.hardware ?? .current
                Text(hardware.title).font(.system(size: 15, weight: .semibold))
                    .singleLine().minimumScaleFactor(0.85)
                Text(hardware.system).font(.system(size: 12)).foregroundStyle(p.secondary)
                Spacer(minLength: 0)
                SymbolButton(symbol: "xmark", title: "收起本机详情", size: 25, fontSize: 12) { details = false }
                    .testLocation("board.details.close")
            }
            HStack(spacing: 16) {
                energy
                Divider()
                connection
            }.fixedSize(horizontal: false, vertical: true)
            Hairline()
            links(tools, columns: layout.width >= 780 ? 3 : 2, height: 33, prefix: "detail.tool.")
        }
        .padding(18)
        .frame(minHeight: min(426, layout.primaryHeight + layout.transferHeight + layout.gap))
        .modifier(BoardSheet(radius: layout.radius, embedded: layout.embedded))
        .testLocation("board.details.content")
    }

    private var spacer: some View { Spacer(minLength: 3) }

    private var additionalTools: some View {
        links(Array(host.arrangedTools.dropFirst(6)), columns: max(1, Int(layout.width / 276)), height: 36)
            .padding(pad).modifier(BoardSheet(radius: layout.radius, embedded: layout.embedded))
    }

    private var device: some View {
        let hardware = machine?.hardware ?? .current
        let name = hardware.product?.components(separatedBy: " (").first
        let time = point.map { "已运行 " + DashboardValue.uptime($0.uptime) }
        return VStack(spacing: large ? 5 : 3) {
            if monitor {
                DevicePortrait(product: hardware.product, battery: power?.percent != nil)
                    .frame(height: min(177, max(53, size.height * 0.215 - 62)))
                    .padding(.bottom, 3)
            }
            Text(name ?? hardware.chip)
                .font(.system(size: large ? 24 : 20, weight: .semibold)).tracking(-0.45)
                .singleLine().minimumScaleFactor(0.76)
            Text(join(name != nil ? hardware.chip : nil, hardware.system)).foregroundStyle(p.text)
            if let time {
                Text(time).foregroundStyle(p.secondary)
                    .help("运行时间不含睡眠。图表只保留在本机内存中。")
            }
        }
        .font(.system(size: large ? 14 : 12))
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private var compact: some View {
        VStack(spacing: 0) {
            HStack {
                Text("本机状态").font(.system(size: 14, weight: .semibold))
                Spacer()
                Button {
                    details.toggle()
                } label: {
                    HStack(spacing: 3) {
                        Text(details ? "收起" : "详情")
                        Image(systemName: details ? "chevron.up" : "chevron.down").font(
                            .system(size: 9, weight: .semibold))
                    }
                    .font(.system(size: 12)).foregroundStyle(p.accent)
                    .frame(height: 24).contentShape(.rect)
                }.buttonStyle(Touchable(radius: 6)).testLocation("board.details")
                    .accessibilityValue(details ? "已展开" : "已收起")
            }
            spacer
            reading("供电", join(power?.source.rawValue, power?.percent.map { "\($0)%" }))
            reading("主屏", display?.pixels)
            if size.height >= 180 { reading("默认出口", machine?.routeLabel(point)) }
            if size.height >= 216 { reading("系统热状态", point?.detail.heat) }
            spacer
            Hairline()
            spacer
            if monitor {
                HStack(spacing: 0) {
                    ForEach(tools, id: \.descriptor.id) { module in
                        Button {
                            open(.tool(module.descriptor.id))
                        } label: {
                            PaneIcon(page: .tool(module.descriptor.id), size: size.width >= 274 ? 23 : 20)
                                .frame(maxWidth: .infinity).frame(height: 29).contentShape(.rect)
                        }.buttonStyle(Touchable(radius: 7))
                            .help(tooltip(module)).accessibilityLabel(tooltip(module))
                            .testLocation("board.tool." + module.descriptor.id)
                    }
                    Button {
                        open(.activity)
                    } label: {
                        Image(systemName: "clock.arrow.circlepath")
                            .font(.system(size: 15, weight: .medium)).foregroundStyle(p.secondary)
                            .frame(maxWidth: .infinity).frame(height: 29).contentShape(.rect)
                    }.buttonStyle(Touchable(radius: 7)).help("活动记录").accessibilityLabel("活动记录")
                        .testLocation("board.activity")
                }
            } else {
                Button {
                    open(.activity)
                } label: {
                    HStack {
                        Text("活动记录")
                        Spacer()
                        Image(systemName: "chevron.right").font(.system(size: 10, weight: .medium))
                    }.font(.system(size: 12.5)).foregroundStyle(p.secondary)
                        .frame(height: 26).contentShape(.rect)
                }.buttonStyle(Touchable(radius: 6)).testLocation("board.activity")
            }
        }
    }

    private var energy: some View {
        group("电源与系统", symbol: "bolt.fill") {
            let level = power?.percent.map { "\($0)%" }
            let cycles = machine?.cycles.map { "循环 \($0) 次" }
            reading("供电", join(power?.source.rawValue, level))
            if level != nil {
                reading("电池", join(power?.charge.rawValue, cycles))
            } else {
                reading("全局禁止睡眠", power?.globalSleepDisabled.map { $0 ? "开" : "关" })
            }
            reading("低电量模式", power?.lowPower.map { $0 ? "开" : "关" })
            reading("系统热状态", point?.detail.heat).help("系统报告的散热压力等级")
        }
    }

    private var connection: some View {
        group("显示与连接", symbol: "display") {
            let devices = display?.online.map { "\($0) 台在线" }
            let hz = display?.hertz.map { DashboardValue.number($0, digits: 2) + " Hz" }
            reading(display?.builtIn == true ? "内建主屏" : "主屏", display?.pixels)
            reading("缩放为", display?.logical)
            reading("显示器", join(devices, hz))
            reading("默认出口", machine?.routeLabel(point))
        }
    }

    private func join(_ a: String?, _ b: String?) -> String {
        [a, b].compactMap { $0 }.joined(separator: " · ")
    }

    private func group<Rows: View>(_ title: String, symbol: String, @ViewBuilder rows: () -> Rows) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: symbol).foregroundStyle(p.secondary).accessibilityHidden(true)
                Text(title)
            }.font(.system(size: large ? 16 : 13.5, weight: .semibold)).frame(height: titleHeight).padding(
                .bottom, 4)
            rows()
        }.frame(maxWidth: .infinity)
    }

    private func reading(_ name: String, _ value: String?) -> some View {
        let label = value.flatMap { $0.isEmpty ? nil : $0 } ?? "—"
        return HStack(spacing: 4) {
            Text(name).foregroundStyle(p.secondary).fixedSize()
            Spacer(minLength: 1)
            Text(label).monospacedDigit().foregroundStyle(p.ink).singleLine().minimumScaleFactor(0.76)
        }.font(.system(size: large ? 14 : layout.rail ? 12.5 : 12))
            .accessibilityElement(children: .combine)
            .frame(height: line)
    }

    private var toolHeader: some View {
        HStack {
            Text(host.previewingSystem ? "工具界面预览" : "工具状态")
                .font(.system(size: large ? 16 : 13.5, weight: .semibold))
            Spacer()
            Button {
                open(.activity)
            } label: {
                HStack(spacing: 3) {
                    Text("活动记录").font(.system(size: large ? 14 : 12))
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
                }.foregroundStyle(p.accent).frame(height: 24).contentShape(.rect)
            }.buttonStyle(Touchable(radius: 6)).testLocation("board.activity")
        }.frame(height: max(24, titleHeight))
    }

    private func tooltip(_ module: any ToolboxModule) -> String {
        module.descriptor.name + " · " + (host.previewingSystem ? "打开模拟页面" : module.summary.label)
    }

    private func links(
        _ items: [any ToolboxModule], columns: Int, height: CGFloat, prefix: String = "board.tool."
    ) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: pad), count: columns), spacing: 0) {
            ForEach(items, id: \.descriptor.id) { module in
                let item = module.descriptor
                let state = module.summary
                let value = item.id == "scenes" && state.health == .active ? "MC 服务器模式" : state.label
                Button {
                    open(.tool(item.id))
                } label: {
                    HStack(spacing: 8) {
                        if monitor { PaneIcon(page: .tool(item.id), size: large ? 24 : 20) }
                        Text(item.name).foregroundStyle(p.ink).singleLine().layoutPriority(1)
                        Spacer(minLength: 0)
                        if host.previewingSystem {
                            Image(systemName: "chevron.right").font(.caption.weight(.medium)).foregroundStyle(
                                .secondary)
                        } else {
                            Text(value).foregroundStyle(p.tone(state.health)).singleLine().minimumScaleFactor(0.8)
                        }
                    }.font(.system(size: large ? 14 : 12.5))
                        .frame(height: max(24, height)).contentShape(.rect)
                }.buttonStyle(Touchable(radius: 7)).help(tooltip(module)).testLocation(prefix + item.id)
            }
        }
    }

    private func open(_ page: Destination) {
        details = false
        if page == .activity { host.activitySource = "" }
        if monitor { host.show(page) } else { host.destination = page }
    }
}
