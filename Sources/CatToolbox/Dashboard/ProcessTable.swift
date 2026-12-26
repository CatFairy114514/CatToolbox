import SwiftUI

/// One ranking per window. The census and privacy choice are shared.
struct ProcessTable: View {
    let host: Host
    let layout: BoardLayout
    @Environment(\.colorScheme) private var scheme
    @LocalState private var order = ProcessOrder.cpu
    private var p: Palette { Palette(scheme) }
    private var model: DashboardModel { host.dashboard }
    private var hidden: Bool { model.hideProcessNames }
    private var summary: ProcessSummary? { model.machine?.processes }
    private var large: Bool { layout.expanded }
    private var compact: Bool { layout.processSize.width < 378 }
    private var padding: CGFloat { large ? 23 : layout.processSize.height >= 231 ? 18 : 12 }
    private var headerHeight: CGFloat { large ? 23 : 19 }
    private var sortHeight: CGFloat { large ? 38 : 31 }
    private var dataHeight: CGFloat { layout.processSize.height - 2 * padding - headerHeight - sortHeight }
    private var capacity: Int {
        min(ProcessSampler.limit, max(1, Int(dataHeight / (large ? 34 : layout.rail ? 28 : 22))))
    }

    var body: some View {
        let rows = summary?.ranked(by: order, count: capacity) ?? []
        VStack(alignment: .leading, spacing: 0) {
            heading.frame(height: headerHeight)
            sort.frame(height: sortHeight)
                .overlay(alignment: .bottom) { Hairline() }
                .testLocation("sorting." + order.rawValue)
            if rows.isEmpty {
                Text(model.paused ? "继续采样以更新进程榜" : model.displayedPoint == nil ? "等待读数" : "暂无可读的进程数据")
                    .font(.system(size: 12.5)).foregroundStyle(p.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, item in
                    row(item, index: index, first: rows.first)
                        .frame(height: dataHeight / CGFloat(capacity))
                        .overlay(alignment: .bottom) {
                            if index + 1 < rows.count {
                                Hairline().opacity(0.6).padding(.leading, layout.rail ? 32 : 0)
                            }
                        }
                }
            }
        }
        .padding(.horizontal, large ? 25 : layout.rail ? 20 : 15)
        .padding(.vertical, padding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var heading: some View {
        HStack(spacing: 7) {
            Text("活跃进程").font(.system(size: large ? 17 : 14, weight: .semibold)).fixedSize()
            Spacer(minLength: 0)
            if let summary {
                Text("可读 \(summary.readable)/\(summary.total)").monospacedDigit()
                    .font(.system(size: large ? 13 : 11.5)).foregroundStyle(p.secondary)
                    .singleLine().minimumScaleFactor(0.8)
                    .help("仅排列当前可读的进程。数据约每 2 秒或按较慢的刷新间隔更新。")
            }
            Button {
                host.setProcessPrivacy(!hidden)
            } label: {
                Image(systemName: hidden ? "eye.slash" : "eye").font(.system(size: large ? 15 : 13))
                    .foregroundStyle(hidden ? p.accent : p.secondary)
                    .frame(width: 25, height: 23).contentShape(.rect)
            }.buttonStyle(Touchable(radius: 6))
                .accessibilityLabel(hidden ? "显示进程名" : "隐藏进程名").testLocation("process.privacy")
                .help(hidden ? "允许读取并显示进程名，在下次刷新生效" : "隐藏进程名并停止读取名称")
        }
    }

    private var sort: some View {
        HStack(spacing: compact ? 7 : 5) {
            Text(compact ? "按占用排序" : "名称").foregroundStyle(p.secondary)
                .singleLine().minimumScaleFactor(0.8)
            Spacer(minLength: 0)
            ForEach(ProcessOrder.allCases, id: \.self) { column in
                Button {
                    order = column
                } label: {
                    HStack(spacing: 3) {
                        if order == column {
                            Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold))
                        }
                        Text(column.rawValue).fixedSize()
                    }
                    .foregroundStyle(order == column ? p.accent : p.secondary)
                    .frame(
                        width: compact ? 40 : columnWidth(column), height: sortHeight - 5, alignment: .trailing
                    )
                    .contentShape(.rect)
                }.buttonStyle(Touchable(radius: 5))
                    .accessibilityLabel("按\(column.rawValue)从高到低排序")
                    .accessibilityAddTraits(order == column ? .isSelected : [])
                    .help(hint(column)).testLocation("process." + column.rawValue)
            }
        }.font(.system(size: large ? 13 : 11.5, weight: .medium))
    }

    private func row(_ task: MonitorProcess, index: Int, first: MonitorProcess?) -> some View {
        let name = hidden ? "进程 \(index + 1)" : task.name ?? "PID \(task.id.pid)"
        return HStack(spacing: 5) {
            if layout.rail {
                Text(String(index + 1)).font(.system(size: large ? 13 : 11.5, weight: .medium, design: .rounded))
                    .foregroundStyle(p.subtle).monospacedDigit()
                    .frame(width: 23, alignment: .center).padding(.trailing, 3)
                    .accessibilityLabel("第 " + String(index + 1) + " 名")
            }
            Text(name).singleLine().foregroundStyle(p.ink)
                .help(hidden ? "进程名称已隐藏" : name + "  ·  PID \(task.id.pid)")
            Spacer(minLength: 0)
            if let first, layout.processSize.width >= 515 {
                let peak = weight(first)
                let ratio = peak > 0 ? max(0, min(1, weight(task) / peak)) : 0
                let tint = (order == .cpu ? DashboardMetric.cpu : order == .memory ? .memory : .disk).color(p)
                GeometryReader { area in
                    Capsule().fill(tint.opacity(p.dark ? 0.15 : 0.09)).overlay(alignment: .leading) {
                        Capsule().fill(tint.opacity(0.83)).frame(width: area.size.width * ratio)
                    }
                }.frame(width: min(130, layout.processSize.width * 0.14), height: large ? 6 : 5)
                    .padding(.horizontal, 5).help("相对于本列第一名的占用").accessibilityHidden(true)
            }
            if compact {
                value(task, column: order).fixedSize()
            } else {
                ForEach(ProcessOrder.allCases, id: \.self) { column in
                    value(task, column: column).frame(width: columnWidth(column), alignment: .trailing)
                }
            }
        }
        .font(.system(size: large ? 14.5 : layout.rail ? 13 : 12))
        .accessibilityElement(children: .combine)
    }

    private func weight(_ item: MonitorProcess) -> Double {
        switch order {
        case .cpu: item.fraction ?? 0
        case .memory: Double(item.memory)
        case .io: item.io ?? 0
        }
    }

    private func value(_ task: MonitorProcess, column: ProcessOrder) -> some View {
        let result: String
        switch column {
        case .cpu: result = task.cpuLabel
        case .memory: result = DashboardValue.ramSize(Double(task.memory))
        case .io: result = task.io.map(DashboardValue.rate) ?? "—"
        }
        return Text(result).monospacedDigit().singleLine().minimumScaleFactor(0.75)
            .fontWeight(order == column ? .medium : .regular)
            .foregroundStyle(order == column ? p.ink : p.secondary)
            .help(hint(column)).accessibilityLabel(column.rawValue + " " + result)
    }

    private func columnWidth(_ column: ProcessOrder) -> CGFloat {
        switch column {
        case .cpu: large ? 71 : 58
        case .memory: large ? 94 : 77
        case .io: large ? 108 : 86
        }
    }

    private func hint(_ column: ProcessOrder) -> String {
        switch column {
        case .cpu: "CPU 使用率，100% 代表占满一个逻辑核心"
        case .memory: "系统计入该进程的物理内存占用"
        case .io: "系统计入该进程的磁盘读取与写入速率合计"
        }
    }
}
