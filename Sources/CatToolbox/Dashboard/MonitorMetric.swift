import SwiftUI

/// A live overview card with the same samples, units and gap handling as its expanded graph.
struct MonitorMetric: View {
    let host: Host
    let metric: DashboardMetric
    let layout: BoardLayout
    let monitor: Bool
    @Binding var cursor: BoardPointer?
    @Environment(\.colorScheme) private var scheme
    @Environment(\.catMotion) private var motion
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiate
    private var p: Palette { Palette(scheme) }
    private var model: DashboardModel { host.dashboard }
    private var color: Color {
        if monitor || lead { return metric.color(p) }
        switch metric {
        case .cpu, .network, .disk: return Color(rgb: p.dark ? 0x83bcff : 0x357cd1)
        case .gpu: return Color(rgb: p.dark ? 0xb4adf3 : 0x766bb8)
        case .memory: return Color(rgb: p.dark ? 0x68cabd : 0x268f87)
        }
    }
    private var point: DashboardPoint? { model.displayedPoint }
    private var machine: MachineStatus? { model.machine }
    private var size: CGSize { layout.size(for: metric) }
    private var lead: Bool { layout.joined && metric == .cpu }
    private var tight: Bool { size.width < 283 }
    private var roomy: Bool { size.height >= 222 && size.width >= 263 }
    private var large: Bool { layout.expanded }
    private var side: CGFloat {
        lead ? (size.width > 320 ? 23 : 16) : large ? 25 : size.width >= 323 ? 20 : tight ? 13 : 16
    }
    private var pad: CGFloat { layout.joined ? (lead ? 20 : 8) : large ? 20 : size.height > 180 ? 15 : 11 }
    private var more: Bool { size.height >= 187 && size.width >= 274 }

    var body: some View {
        let trace: DashboardTrace = metric == .disk ? .io : .all
        let series = DashboardSeries(model.history, metric: metric, range: model.range, trace: trace)
        let primary = series.reading(point)
        let secondary = series.reading(point, secondary: true)
        return Button {
            host.inspect(metric, trace: trace, bringForward: monitor)
        } label: {
            Group {
                if monitor {
                    VStack(alignment: .leading, spacing: series.dual ? (large ? 7 : 4) : (large ? 10 : 5)) {
                        if series.dual {
                            flowHeading
                            HStack(spacing: tight ? 4 : 9) {
                                rate(series.labels.0, primary, up: false, color: color)
                                rate(series.labels.1, secondary, up: true, color: series.secondaryColor(p))
                            }.frame(height: large ? 35 : more ? 31 : 25)
                        } else {
                            headline(series, primary)
                        }
                        if !series.dual && size.height >= 240 {
                            Text(summary(series)).font(.system(size: large ? 14 : 12)).monospacedDigit()
                                .foregroundStyle(p.secondary).singleLine().minimumScaleFactor(0.85)
                        }
                        graph(series)
                        if !series.dual || size.height >= 160 {
                            footer(series).frame(height: series.dual ? (large ? 40 : 33) : (large ? 54 : 41))
                        } else {
                            flowSummary(series).frame(height: 15)
                        }
                    }
                } else if lead {
                    featured(series, reading: primary)
                } else if layout.joined {
                    compactMetric(series, primary: primary, secondary: secondary)
                } else {
                    embedded(series, primary: primary, secondary: secondary)
                }
            }
            .padding(.horizontal, side).padding(.vertical, pad)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .contentShape(.rect(cornerRadius: layout.radius))
        }
        .buttonStyle(Touchable(radius: layout.radius, scale: 0.986))
        .accessibilityLabel(series.title)
        .accessibilityValue(
            series.dual
                ? "\(series.labels.0) \(primary)，\(series.labels.1) \(secondary)"
                : primary + "，" + summary(series)
        )
        .accessibilityHint("查看详细趋势和分项")
        .help(
            series.hint + "\n" + note + "  " + summary(series)
                + "\n纵轴范围 0 – " + series.unit.format(series.ceiling) + " · 点击查看明细。")
    }

    private func featured(_ series: DashboardSeries, reading: String) -> some View {
        let compact = size.width < 330
        let number = reading.hasSuffix("%") ? String(reading.dropLast()) : reading
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("CPU 使用率").font(.system(size: 15, weight: .semibold)).foregroundStyle(p.ink)
                Spacer(minLength: 2)
                Text(note).font(.system(size: 12)).foregroundStyle(p.secondary)
            }
            HStack(alignment: .lastTextBaseline, spacing: 3) {
                Text(number)
                    .font(.system(size: compact ? 40 : 48, weight: .semibold, design: .rounded))
                    .tracking(-1.4).monospacedDigit()
                    .contentTransition(.numericText())
                    .animation(motion ? Motion.focus : nil, value: number)
                if reading.hasSuffix("%") {
                    Text("%").font(.system(size: 24, weight: .medium, design: .rounded))
                        .foregroundStyle(p.secondary)
                }
                Spacer(minLength: 3)
                if !compact {
                    Text(summary(series)).font(.system(size: 12.5)).monospacedDigit()
                        .foregroundStyle(p.secondary)
                        .singleLine().minimumScaleFactor(0.82)
                }
            }
            if compact { Text(summary(series)).font(.system(size: 12)).foregroundStyle(p.secondary) }
            graph(series)
            HStack(spacing: 0) {
                statistic("平均", series.primary.average)
                Spacer(minLength: 3)
                statistic("峰值", series.primary.maximum)
                Spacer(minLength: 3)
                statistic("空闲", point?.cpu.map { 1 - $0 })
            }
        }
    }

    private func statistic(_ title: String, _ fraction: Double?) -> some View {
        let value = DashboardValue.percent(fraction)
        return VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 12)).foregroundStyle(p.secondary)
            Text(value)
                .font(.system(size: size.width < 320 ? 16 : 19, weight: .medium)).monospacedDigit()
                .contentTransition(.numericText()).animation(motion ? Motion.focus : nil, value: value)
        }.padding(.trailing, size.width > 300 ? 16 : 0)
    }

    private func compactMetric(_ series: DashboardSeries, primary: String, secondary: String) -> some View {
        let small = size.width < 268
        let space = size.width - 2 * side
        return HStack(spacing: 4) {
            VStack(alignment: .leading, spacing: 4) {
                if series.dual {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(metric == .disk ? "磁盘" : "网络").font(.system(size: 13, weight: .medium))
                            .foregroundStyle(p.ink)
                        if !small || space >= 190 {
                            Text(
                                metric == .disk
                                    ? (point?.disk.map { "可用 " + DashboardValue.storage($0.available) } ?? "")
                                    : note
                            )
                            .font(.system(size: 11)).foregroundStyle(p.secondary).singleLine().minimumScaleFactor(
                                0.77)
                        }
                    }
                    flowValue(series.labels.0, primary, color)
                    flowValue(series.labels.1, secondary, series.secondaryColor(p))
                } else {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(metric.rawValue).font(.system(size: 13, weight: .medium))
                        Text(primary).font(.system(size: small ? 17 : 20, weight: .medium))
                            .monospacedDigit().contentTransition(.numericText())
                            .animation(motion ? Motion.focus : nil, value: primary)
                    }
                    Text(summary(series))
                        .font(.system(size: 11.5)).foregroundStyle(p.secondary)
                        .singleLine().minimumScaleFactor(0.75)
                }
            }
            .frame(width: max(100, min(139, space * 0.57)), alignment: .leading)
            graph(series)
        }
        .frame(maxHeight: .infinity)
    }

    private func flowValue(_ label: String, _ value: String, _ ink: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Text(label).foregroundStyle(ink)
            Text(value).monospacedDigit().foregroundStyle(p.ink)
                .contentTransition(.numericText()).animation(motion ? Motion.quick : nil, value: value)
        }
        .font(.system(size: 12)).singleLine().minimumScaleFactor(0.78)
    }

    // In the toolbox the plots link to the full per-core, storage and interface
    // breakdowns. Only the independent desktop monitor repeats those details in place.
    private func embedded(_ series: DashboardSeries, primary: String, secondary: String) -> some View {
        VStack(alignment: .leading, spacing: size.height < 145 ? 4 : 6) {
            if series.dual {
                HStack {
                    Text(metric == .disk ? "磁盘读写" : "网络流量")
                        .font(.system(size: 13, weight: .medium)).foregroundStyle(.primary)
                    Spacer()
                    Text(
                        metric == .disk
                            ? (point?.disk.map { "可用 " + DashboardValue.storage($0.available) } ?? "") : note
                    )
                    .font(.system(size: 11.5)).foregroundStyle(.secondary).singleLine()
                }
                HStack(spacing: 12) {
                    compactRate(series.labels.0, primary, ink: color)
                    compactRate(series.labels.1, secondary, ink: series.secondaryColor(p))
                }
                graph(series)
            } else {
                Text(metric.rawValue).font(.system(size: 13, weight: .medium))
                Text(primary).font(.system(size: size.width > 300 ? 35 : 28, weight: .medium))
                    .monospacedDigit().tracking(-0.8).foregroundStyle(.primary)
                graph(series)
                Text(summary(series)).font(.system(size: 12))
                    .foregroundStyle(.secondary).monospacedDigit().singleLine().minimumScaleFactor(0.8)
            }
        }
    }

    private func compactRate(_ label: String, _ value: String, ink: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Text(label).font(.system(size: 11.5, weight: .medium)).foregroundStyle(ink)
            Text(value).font(.system(size: size.width >= 310 ? 15 : 13, weight: .medium))
                .monospacedDigit().foregroundStyle(.primary)
        }.singleLine().minimumScaleFactor(0.76).frame(maxWidth: .infinity, alignment: .leading)
    }

    private func headline(_ series: DashboardSeries, _ primary: String) -> some View {
        let diameter: CGFloat = large ? 68 : roomy ? 57 : tight ? (size.width < 189 ? 34 : 43) : 48
        let font: CGFloat = large ? 46 : roomy ? 38 : size.width < 189 ? 27 : 32
        let value = primary.hasSuffix("%") ? String(primary.dropLast()) : primary
        return HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: large ? 5 : 2) {
                HStack(spacing: 7) {
                    Text(metric.rawValue).font(.system(size: large ? 17 : 14, weight: .semibold))
                        .foregroundStyle(p.text).fixedSize()
                    if size.width >= 252 && (metric != .memory || size.height >= 240) {
                        Text(note).font(.system(size: large ? 13 : 11.5))
                            .foregroundStyle(p.secondary).singleLine().minimumScaleFactor(0.85)
                    }
                }
                HStack(alignment: .firstTextBaseline, spacing: 1) {
                    Text(value).font(.system(size: font, weight: .semibold, design: .rounded))
                        .tracking(-font * 0.035).monospacedDigit().foregroundStyle(p.ink)
                    if primary.hasSuffix("%") {
                        Text("%").font(.system(size: font * 0.57, weight: .medium, design: .rounded))
                            .foregroundStyle(p.secondary)
                    }
                }.singleLine().minimumScaleFactor(0.76)
            }
            Spacer(minLength: 0)
            ZStack {
                let stroke = diameter * 0.11
                Circle().strokeBorder(color.opacity(p.dark ? 0.21 : 0.135), lineWidth: stroke)
                if let point, let fraction = metric.fraction(point), fraction.isFinite && fraction > 0 {
                    Circle().inset(by: stroke / 2)
                        .trim(from: 0, to: min(fraction, 1))
                        .stroke(
                            AngularGradient(
                                colors: [color, metric.highlight(p)], center: .center, startAngle: .zero,
                                endAngle: .degrees(360 * min(fraction, 1))),
                            style: StrokeStyle(lineWidth: stroke, lineCap: .round)
                        )
                        .rotationEffect(.degrees(-90))
                }
                Image(systemName: metric.symbol)
                    .font(.system(size: diameter * 0.34, weight: .medium)).foregroundStyle(color)
            }.frame(width: diameter, height: diameter).accessibilityHidden(true)
        }
    }

    private var flowHeading: some View {
        HStack(spacing: 7) {
            Text(metric == .disk ? "磁盘读写" : "网络流量").font(.system(size: large ? 17 : 14, weight: .semibold))
                .foregroundStyle(p.ink).fixedSize()
            Spacer(minLength: 0)
            Text(note).font(.system(size: large ? 13 : 11.5)).foregroundStyle(p.secondary)
                .singleLine().minimumScaleFactor(0.8)
        }.frame(height: large ? 22 : 18)
    }

    @ViewBuilder private func flowSummary(_ series: DashboardSeries) -> some View {
        if metric == .network {
            HStack(spacing: 6) {
                footKey("已下载 " + DashboardValue.amount(series.primary.amount))
                Spacer(minLength: 0)
                footKey("已上传 " + DashboardValue.amount(series.secondary?.amount))
            }
        } else {
            HStack(spacing: 7) {
                footKey("已用 " + DashboardValue.percent(point?.disk?.fraction))
                progress(point?.disk?.fraction)
                footKey(point?.disk.map { "可用 " + DashboardValue.storage($0.available) } ?? "—")
            }
        }
    }

    private var note: String {
        switch metric {
        case .cpu:
            let hardware = machine?.hardware
            if size.width >= 300, let high = hardware?.performance, let low = hardware?.efficiency {
                return "\(high) 性能核 · \(low) 能效核"
            }
            return hardware.map { "\($0.logical) 核" } ?? ""
        case .gpu:
            return point?.detail.graphics?.cores.map { "\($0) 核" } ?? ""
        case .memory:
            guard let pressure = point?.detail.pressure, pressure != .unknown else { return "压力未知" }
            return "压力" + pressure.rawValue
        case .disk: return "块设备合计"
        case .network: return machine?.routeLabel(point) ?? ""
        }
    }

    private func summary(_ series: DashboardSeries) -> String {
        let abridged = monitor ? tight : size.width < 186
        switch metric {
        case .cpu:
            let cpu = point?.detail.processor
            let system = "系统 " + DashboardValue.percent(cpu?.system)
            return abridged ? system : "用户 " + DashboardValue.percent(cpu?.user) + "    " + system
        case .gpu:
            let peak = "峰值 " + DashboardValue.percent(series.primary.maximum)
            return abridged ? peak : "平均 " + DashboardValue.percent(series.primary.average) + "    " + peak
        case .memory:
            guard let used = point?.memory else { return "—" }
            return DashboardValue.number(Double(used.used) / 1_073_741_824, digits: 1) + " / "
                + DashboardValue.memory(used.total)
        case .disk, .network: return ""
        }
    }

    private func rate(_ label: String, _ text: String, up: Bool, color: Color) -> some View {
        let parts = text.split(separator: " ", maxSplits: 1)
        let arrow = up ? "arrow.up" : "arrow.down"
        return HStack(alignment: .firstTextBaseline, spacing: tight ? 3 : 5) {
            if metric == .network {
                Image(systemName: arrow).font(.system(size: large ? 17 : 13, weight: .bold)).foregroundStyle(
                    color
                )
                .accessibilityLabel(label)
            } else {
                Text(tight ? String(label.prefix(1)) : label)
                    .font(.system(size: large ? 14 : 11.5, weight: .medium)).foregroundStyle(color)
            }
            Text(String(parts.first ?? "—")).font(
                .system(size: large ? 29 : tight ? 18 : 22, weight: .semibold, design: .rounded)
            )
            .tracking(-0.5).monospacedDigit().foregroundStyle(p.ink)
            if parts.count > 1 {
                Text(String(parts[1])).font(.system(size: large ? 13 : 11)).foregroundStyle(p.secondary)
            }
        }.singleLine().minimumScaleFactor(0.72).frame(maxWidth: .infinity, alignment: .leading)
    }

    private func graph(_ series: DashboardSeries) -> some View {
        let ink = DashboardInk(
            series: series, focus: nil, p: p, distinguish: differentiate, overview: true,
            restrained: !monitor && !lead, featured: lead)
        return HStack(spacing: 6) {
            Canvas { context, bounds in
                let space = CGSize(width: max(0, bounds.width - 9), height: max(0, bounds.height - 12))
                context.translateBy(x: 3, y: 6)
                if lead {
                    ink.drawGrid(&context, space, color: p.secondary.opacity(0.17))
                    context.draw(
                        Text("100%").font(.system(size: 10.5)).foregroundStyle(p.secondary.opacity(0.78)),
                        at: CGPoint(x: 1, y: 4), anchor: .topLeading)
                } else if monitor && space.height >= 68 {
                    var line = Path()
                    line.move(to: .init(x: 0, y: space.height / 2))
                    line.addLine(to: .init(x: space.width, y: space.height / 2))
                    context.stroke(
                        line, with: .color(p.secondary.opacity(0.19)),
                        style: StrokeStyle(lineWidth: 0.8, dash: [2, 4]))
                }
                if series.dual { ink.drawSeries(&context, space, color: series.secondaryColor(p), upload: true) }
                ink.drawSeries(&context, space, color: color, upload: false)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .modifier(ChartMotion(series: series, paused: model.paused, range: model.range))
            .overlay {
                if series.primary.count == 0 {
                    let absent = metric == .gpu && point != nil ? "驱动未提供读数" : "暂无读数"
                    Text(model.priming ? "正在采样…" : absent)
                        .font(.system(size: 12)).foregroundStyle(p.secondary).padding(.horizontal, 8)
                }
            }
            .overlay {
                if model.paused {
                    BoardGuide(series: series, color: color, cursor: $cursor) {
                        host.inspect(metric, trace: series.trace, bringForward: monitor)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).accessibilityHidden(true)
    }

    @ViewBuilder private func footer(_ series: DashboardSeries) -> some View {
        switch metric {
        case .cpu: cores
        case .gpu:
            VStack(spacing: large ? 10 : 5) {
                utilization("渲染器", fraction: point?.detail.graphics?.renderer)
                utilization("分块处理", fraction: point?.detail.graphics?.tiler)
            }
        case .memory:
            if size.height < 240 {
                VStack(alignment: .leading, spacing: 7) {
                    HStack {
                        footKey("已用")
                        Spacer(minLength: 2)
                        footValue(summary(series))
                    }
                    HStack {
                        footKey("内存压力")
                        Spacer(minLength: 2)
                        footValue(point?.detail.pressure.rawValue ?? "—")
                    }
                }
            } else {
                memory
            }
        case .disk: storage
        case .network: network(series)
        }
    }

    private var cores: some View {
        let readings = point?.detail.cores ?? []
        return VStack(alignment: .leading, spacing: large ? 9 : 5) {
            if readings.isEmpty {
                Text(model.priming ? "等待核心读数" : "暂无核心读数").font(.caption).foregroundStyle(p.secondary)
            } else {
                HStack(alignment: .bottom, spacing: tight ? 3 : 5) {
                    ForEach(Array(readings.enumerated()), id: \.offset) { index, value in
                        GeometryReader { g in
                            let shape = RoundedRectangle(cornerRadius: min(4, g.size.width / 4))
                            shape.fill(color.opacity(p.dark ? 0.14 : 0.095)).overlay(alignment: .bottom) {
                                if let value {
                                    shape.fill(color.gradient).frame(height: g.size.height * value)
                                }
                            }
                        }
                        .help("逻辑核心 \(index + 1)   " + DashboardValue.percent(value))
                    }
                }
                .frame(height: large ? 27 : 18)
            }
            HStack(spacing: 5) {
                footKey(size.width >= 340 ? "负载 · 1 / 5 / 15 分钟" : "负载")
                Spacer(minLength: 0)
                let values = machine?.load.map { String(format: "%.2f", $0) } ?? []
                footValue(values.isEmpty ? "—" : values.joined(separator: tight ? "  " : "   "))
            }.help("过去 1、5、15 分钟的平均系统负载")
        }
    }

    private func utilization(_ name: String, fraction: Double?) -> some View {
        HStack(spacing: 8) {
            footKey(name).frame(width: large ? 66 : 50, alignment: .leading)
            progress(fraction)
            footValue(DashboardValue.percent(fraction)).frame(width: large ? 46 : 36, alignment: .trailing)
        }
    }

    private func progress(_ fraction: Double?) -> some View {
        GeometryReader { proxy in
            Capsule().fill(color.opacity(p.dark ? 0.14 : 0.095)).overlay(alignment: .leading) {
                if let fraction, fraction > 0 {
                    Capsule().fill(color.gradient).frame(width: proxy.size.width * min(fraction, 1))
                }
            }
        }.frame(height: large ? 7 : 5)
    }

    private var memory: some View {
        let ram = point?.detail.memory
        return HStack(spacing: 5) {
            size("应用", ram?.anonymous)
            size("锁定", ram?.wired)
            size("压缩", ram?.compressed)
            if size.width >= 295 { size("交换", point?.swap) }
        }
    }

    private func size(_ title: String, _ value: Int64?) -> some View {
        VStack(alignment: .leading, spacing: large ? 6 : 3) {
            footKey(title)
            footValue(value.map { DashboardValue.ramSize(Double($0)) } ?? "—")
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private var storage: some View {
        let disk = point?.disk
        return VStack(alignment: .leading, spacing: large ? 10 : 6) {
            HStack {
                let capacity =
                    size.width > 374 ? (disk.map { " · 共 " + DashboardValue.storage($0.total) } ?? "") : ""
                footKey("启动盘 " + DashboardValue.percent(disk?.fraction) + capacity)
                Spacer(minLength: 0)
                footValue(disk.map { "可用 " + DashboardValue.storage($0.available) } ?? "—")
            }
            progress(disk?.fraction)
        }.help("容量统计为启动盘数据卷，读写速度包含外接块存储设备。")
    }

    private func network(_ series: DashboardSeries) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: large ? 6 : 3) {
                footKey("时段下载")
                footValue(DashboardValue.amount(series.primary.amount))
            }.frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .leading, spacing: large ? 6 : 3) {
                footKey("时段上传")
                footValue(DashboardValue.amount(series.secondary?.amount))
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.help("累计所选时段里实际采集的区间，跳过暂停和缺测部分。")
    }

    private func footKey(_ label: String) -> some View {
        Text(label).font(.system(size: large ? 13 : 11.5)).foregroundStyle(p.secondary)
            .singleLine().minimumScaleFactor(0.78)
    }

    private func footValue(_ label: String) -> some View {
        Text(label).font(.system(size: large ? 14 : 12, weight: .medium)).monospacedDigit()
            .foregroundStyle(p.text).singleLine().minimumScaleFactor(0.75)
    }
}
