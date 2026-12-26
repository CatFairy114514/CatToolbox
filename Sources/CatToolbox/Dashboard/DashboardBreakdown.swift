import SwiftUI

/// Tapping any item changes the graph above it, never the system's network,
/// power or resource monitoring configuration.
struct DashboardBreakdown: View {
    let host: Host
    let series: DashboardSeries
    let point: DashboardPoint?
    let compact: Bool
    @Environment(\.colorScheme) private var scheme
    private var p: Palette { Palette(scheme) }
    private var model: DashboardModel { host.dashboard }
    @LocalState private var showQuietInterfaces = false
    private var tint: Color { series.metric.color(p) }

    private var heading: String {
        switch series.metric {
        case .network: "网络接口"
        case .cpu: "处理器负载"
        case .gpu: "图形处理器"
        case .memory: "内存组成"
        case .disk: "磁盘详情"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 9) {
                ToolSectionTitle(title: heading)
                Spacer(minLength: 0)
                switch series.metric {
                case .network:
                    let input = DashboardValue.amount(series.primary.amount)
                    let output = DashboardValue.amount(series.secondary?.amount)
                    Text("时段流量  ↓ \(input)   ↑ \(output)").font(.system(size: 11.5))
                        .monospacedDigit().foregroundStyle(p.secondary).singleLine().minimumScaleFactor(0.82)
                        .help("在图示时间内，按实际观测区间估算的收发总量。暂停和读数缺失时不累计。")
                    jump("网络诊断", id: "network")
                case .cpu:
                    Text("系统热状态  " + (point?.detail.heat ?? "—"))
                        .font(.system(size: 12)).foregroundStyle(p.secondary)
                        .help("macOS 报告的整机热状态，无法换算成处理器温度。")
                case .gpu:
                    Text("渲染与分块处理可能同时进行").font(.system(size: 12)).foregroundStyle(p.secondary)
                case .memory:
                    Text("内存压力  " + (point?.detail.pressure.rawValue ?? "—"))
                        .font(.system(size: 12)).foregroundStyle(p.secondary)
                    jump("资源预警", id: "resources")
                case .disk:
                    Text("启动盘  " + (point?.disk.map { DashboardValue.storage($0.total) } ?? "—"))
                        .font(.system(size: 12)).monospacedDigit().foregroundStyle(p.secondary)
                    jump("资源预警", id: "resources")
                }
            }.padding(.horizontal, 4).frame(height: 23)
            switch series.metric {
            case .network: interfaces
            case .cpu: processor
            case .gpu:
                HStack(spacing: 4) {
                    block("整体", value: DashboardValue.percent(point?.detail.graphics?.usage), trace: .all)
                    block(
                        "渲染器", value: DashboardValue.percent(point?.detail.graphics?.renderer), trace: .renderer)
                    block("分块处理", value: DashboardValue.percent(point?.detail.graphics?.tiler), trace: .tiler)
                }.padding(7).tile()
            case .memory: memory
            case .disk: disk
            }
        }
    }

    private func jump(_ label: String, id: String) -> some View {
        Button {
            host.destination = .tool(id)
        } label: {
            HStack(spacing: 4) {
                Text(label)
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold))
            }
            .font(.system(size: 12, weight: .medium)).foregroundStyle(p.accent)
            .padding(.horizontal, 6).frame(height: 23)
        }.buttonStyle(Touchable(radius: 8)).testLocation("jump." + id)
    }

    /// Keep the list stable while inspecting a past point or when a device disconnects.
    private var interfaces: some View {
        let devices = series.activeInterfaces + (showQuietInterfaces ? series.quietInterfaces : [])
        return Group {
            if devices.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "network")
                    Text(model.priming ? "正在读取网络接口" : "该时段没有可用的接口读数")
                }.font(.system(size: 12.5)).foregroundStyle(p.secondary)
                    .frame(maxWidth: .infinity, minHeight: 66).tile()
            } else {
                let columns = Array(
                    repeating: GridItem(.flexible(minimum: 0), spacing: 10),
                    count: min(devices.count, 2))
                LazyVGrid(columns: columns, spacing: 10) {
                    ForEach(devices, id: \.self) { device in
                        let rate = point?.detail.interfaces[device]
                        let symbol =
                            device.kind == "Wi-Fi"
                            ? "wifi" : device.kind == "iPhone USB" ? "iphone" : "cable.connector"
                        let trace = DashboardTrace.interface(device)
                        Button {
                            model.toggleTrace(trace)
                        } label: {
                            VStack(alignment: .leading, spacing: 7) {
                                HStack(spacing: 7) {
                                    Image(systemName: symbol).foregroundStyle(tint)
                                    Text(device.title).singleLine()
                                    Spacer(minLength: 1)
                                    if series.trace == trace {
                                        Image(systemName: "checkmark.circle.fill").foregroundStyle(tint)
                                    } else {
                                        Image(systemName: "chart.xyaxis.line")
                                            .font(.system(size: 12, weight: .medium)).foregroundStyle(p.secondary)
                                    }
                                }.font(.system(size: 13, weight: .semibold))
                                HStack(spacing: compact ? 8 : 16) {
                                    transfer(rate?.download, color: tint)
                                    transfer(rate?.upload, color: series.secondaryColor(p), up: true)
                                }
                            }.padding(.horizontal, compact ? 11 : 14).frame(height: 66)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .tile(15)
                                .overlay { outline(trace) }
                                .contentShape(.rect(cornerRadius: 15))
                        }.buttonStyle(Touchable(radius: 15))
                            .accessibilityAddTraits(trace == series.trace ? .isSelected : [])
                            .testLocation("trace." + device.device)
                            .help("只看该接口的流量，再点一次返回全部接口。不会切换线路。")
                    }
                }
                if !series.quietInterfaces.isEmpty {
                    Button {
                        showQuietInterfaces.toggle()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: showQuietInterfaces ? "chevron.up" : "chevron.down")
                            Text((showQuietInterfaces ? "收起" : "显示") + "另外 \(series.quietInterfaces.count) 个空闲接口")
                        }.font(.system(size: 11.5, weight: .medium)).foregroundStyle(p.secondary)
                            .padding(.horizontal, 6).frame(height: 22).contentShape(.rect)
                    }.buttonStyle(Touchable(radius: 8))
                        .help("在所选时间内收发均为零的接口")
                }
            }
        }
    }

    private func transfer(_ value: Double?, color: Color, up: Bool = false) -> some View {
        HStack(spacing: 4) {
            Image(systemName: up ? "arrow.up" : "arrow.down").foregroundStyle(color)
            Text(value.map(DashboardValue.rate) ?? "—").monospacedDigit().singleLine().minimumScaleFactor(0.78)
        }.font(.system(size: compact ? 11.5 : 12.5, weight: .medium)).foregroundStyle(p.text)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel((up ? "上传 " : "下载 ") + (value.map(DashboardValue.rate) ?? "不可用"))
    }

    private var processor: some View {
        let split = point?.detail.processor
        let count = series.coreCount
        let columns = max(1, min(count, compact ? 6 : 10))
        return VStack(spacing: 8) {
            HStack(spacing: 5) {
                processorButton("全部", .all, split?.busy)
                processorButton("用户", .user, split?.user)
                processorButton("系统", .system, split?.system)
                Spacer(minLength: 0)
                Text("空闲  " + DashboardValue.percent(split?.idle)).foregroundStyle(p.secondary)
                    .font(.system(size: 12)).padding(.trailing, 6)
            }.monospacedDigit()
            if count > 0 {
                LazyVGrid(
                    columns: Array(repeating: GridItem(.flexible(minimum: 0), spacing: 3), count: columns),
                    spacing: 4
                ) {
                    ForEach(0..<count, id: \.self) { index in
                        core(index)
                    }
                }
            }
        }.padding(10).tile()
    }

    private func core(_ index: Int) -> some View {
        let trace = DashboardTrace.core(index)
        let value = point.flatMap { trace.value($0, metric: .cpu) }
        return Button {
            model.toggleTrace(trace)
        } label: {
            VStack(spacing: 5) {
                Text("核 \(index + 1)").font(.system(size: 10.5)).foregroundStyle(p.secondary)
                GeometryReader { proxy in
                    Capsule().fill(p.chip).overlay(alignment: .leading) {
                        if let value, value > 0 {
                            Capsule().fill(
                                LinearGradient(
                                    colors: [tint, DashboardMetric.cpu.highlight(p)],
                                    startPoint: .leading, endPoint: .trailing)
                            )
                            .frame(width: max(2, proxy.size.width * value))
                        }
                    }
                }.frame(height: 5)
                Text(DashboardValue.percent(value)).monospacedDigit()
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
            }.padding(.horizontal, 5).padding(.vertical, 5)
                .background(series.trace == trace ? p.softBlue : .clear, in: .rect(cornerRadius: 9))
                .contentShape(.rect(cornerRadius: 9))
        }.buttonStyle(Touchable(radius: 9))
            .testLocation("trace.core.\(index)")
            .accessibilityLabel("核心 \(index + 1)，" + DashboardValue.percent(value))
            .accessibilityAddTraits(trace == series.trace ? .isSelected : [])
            .help("查看逻辑核心 \(index + 1) 的趋势，再点一次返回整体")
    }

    private func processorButton(_ title: String, _ trace: DashboardTrace, _ value: Double?) -> some View {
        let selected = series.trace == trace
        return Button {
            model.toggleTrace(trace)
        } label: {
            Text(title + "  " + DashboardValue.percent(value)).font(.system(size: 12, weight: .medium))
                .foregroundStyle(selected ? p.accent : p.text)
                .padding(.horizontal, 9).frame(height: 24)
        }.buttonStyle(Touchable(radius: 12, resting: selected ? p.softBlue : .clear)).testLocation(
            "trace." + title
        )
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var memory: some View {
        let ram = point?.detail.memory
        return HStack(spacing: 4) {
            valueButton("应用估算", value: ram?.anonymous, trace: .anonymous)
                .help("匿名页扣除可清除页的估算值，点击查看变化。")
            valueButton("锁定", value: ram?.wired, trace: .wired)
            valueButton("已压缩", value: ram?.compressed, trace: .compressed)
            valueButton("交换空间", value: point?.swap, trace: .swap)
                .help("交换空间使用磁盘，不计入物理内存。")
        }.padding(7).tile()
    }

    private func valueButton(_ label: String, value: Int64?, trace: DashboardTrace) -> some View {
        block(label, value: value.map { DashboardValue.ramSize(Double($0)) } ?? "—", trace: trace)
    }

    private var disk: some View {
        GeometryReader { proxy in
            HStack(spacing: 5) {
                block(
                    "启动盘可用", value: point?.disk.map { DashboardValue.storage($0.available) } ?? "—", trace: .all
                )
                .frame(width: (proxy.size.width - 10) / 3)
                .help("查看启动盘数据卷的空间占用率")
                Button {
                    model.toggleTrace(.io)
                } label: {
                    HStack(spacing: 5) {
                        valueLabel(
                            "读取速度", value: point?.detail.io.map { DashboardValue.rate($0.read) } ?? "—",
                            trace: .io)
                        valueLabel(
                            "写入速度", value: point?.detail.io.map { DashboardValue.rate($0.write) } ?? "—",
                            trace: .io)
                    }.frame(maxWidth: .infinity).contentShape(.rect)
                }
                .buttonStyle(Touchable(radius: 11, resting: series.trace == .io ? tint.opacity(0.12) : .clear))
                .testLocation("trace.io")
                .accessibilityAddTraits(series.trace == .io ? .isSelected : [])
                .help("查看系统块存储设备合计的读写速度，包含外接存储")
            }
        }.frame(height: 54).padding(7).tile()
    }

    private func block(_ label: String, value: String, trace: DashboardTrace) -> some View {
        let selected = series.trace == trace
        return Button {
            model.toggleTrace(trace)
        } label: {
            valueLabel(label, value: value, trace: trace)
        }.buttonStyle(Touchable(radius: 11, resting: selected ? tint.opacity(0.12) : .clear))
            .testLocation("trace." + label)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityHint("查看对应趋势")
    }

    private func valueLabel(_ label: String, value: String, trace: DashboardTrace) -> some View {
        let selected = series.trace == trace
        return VStack(spacing: 5) {
            HStack(spacing: 4) {
                Text(label)
                Image(systemName: "chart.xyaxis.line").font(.system(size: 10))
            }.font(.system(size: 11.5)).foregroundStyle(selected ? tint : p.secondary)
            Text(value).font(.system(size: compact ? 13 : 14, weight: .semibold, design: .rounded))
                .foregroundStyle(p.ink).monospacedDigit().singleLine().minimumScaleFactor(0.85)
        }.frame(maxWidth: .infinity, minHeight: 54).contentShape(.rect)
    }

    @ViewBuilder private func outline(_ trace: DashboardTrace) -> some View {
        if trace == series.trace {
            RoundedRectangle(cornerRadius: 15).strokeBorder(tint.opacity(0.72), lineWidth: 1.4)
                .allowsHitTesting(false)
        }
    }
}
