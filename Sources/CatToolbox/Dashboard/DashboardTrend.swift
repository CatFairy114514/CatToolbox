import SwiftUI

extension DashboardSeries {
    func secondaryColor(_ p: Palette) -> Color {
        metric == .disk ? DashboardMetric.gpu.color(p) : DashboardMetric.memory.color(p)
    }
}

struct DashboardTrend: View {
    let host: Host
    let compact: Bool
    let plotHeight: CGFloat
    var headerRange = true
    private var model: DashboardModel { host.dashboard }
    var body: some View {
        // Cursor movement should not recalculate the whole window's aggregates.
        let series = DashboardSeries(model.history, metric: model.metric, range: model.range, trace: model.trace)
        DashboardChart(
            host: host, compact: compact, series: series, plotHeight: plotHeight, headerRange: headerRange)
    }
}

private struct DashboardChart: View {
    let host: Host
    let compact: Bool
    let series: DashboardSeries
    let plotHeight: CGFloat
    let headerRange: Bool
    private var model: DashboardModel { host.dashboard }
    private var metric: DashboardMetric { series.metric }
    @Environment(\.colorScheme) private var scheme
    @LocalState private var cursor: Double?
    @LocalState private var pinned: Date?
    private var p: Palette { Palette(scheme) }

    var body: some View {
        @Bindable var dashboard = model
        let lock = pinned.flatMap { date in series.data.first { $0.date == date } }
        let focus = lock ?? cursor.flatMap(series.nearest)
        let reading = focus ?? model.displayedPoint
        VStack(alignment: .leading, spacing: 13) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 9) {
                    if series.trace != .all {
                        Button {
                            model.select(metric)
                        } label: {
                            Image(systemName: "chevron.left").font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(p.accent).frame(width: 24, height: 24).contentShape(.circle)
                        }.buttonStyle(Touchable(radius: 12, resting: p.softBlue))
                            .testLocation("trace.reset")
                            .accessibilityLabel("返回" + metric.title).help("返回" + metric.title)
                    }
                    if series.trace == .all {
                        Image(systemName: metric.symbol).font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(metric.color(p))
                    }
                    Text(series.title)
                        .font(.system(size: compact ? 15 : 19, weight: .semibold)).singleLine()
                        .minimumScaleFactor(0.82)
                        .accessibilityAddTraits(.isHeader).help(series.hint)
                    if !headerRange {
                        ActionMenu(title: model.range.title, small: true, maxLabelWidth: 68) {
                            Picker("趋势时段", selection: $dashboard.range) {
                                ForEach(DashboardRange.allCases, id: \.self) { span in
                                    Text(span.title).tag(span)
                                }
                            }.pickerStyle(.inline)
                        }
                    }
                    Spacer(minLength: 0)
                    selector
                }
                HStack(spacing: 6) {
                    legend(reading, series: series)
                    Spacer(minLength: 0)
                    if let reading {
                        timeButton(reading, focused: focus != nil, fixed: lock != nil)
                    }
                }.frame(height: compact ? 24 : 31)
                DashboardPlot(series: series, focus: focus, height: plotHeight, cursor: $cursor, pinned: $pinned)
                    .padding(.top, 4)
                DashboardSummary(series: series, compact: compact)
            }
            .padding(.horizontal, compact ? 14 : 18).padding(.vertical, 14)
            .modifier(BoardSheet(radius: compact ? 16 : 20))
            DashboardBreakdown(host: host, series: series, point: reading, compact: compact)
        }
        #if DEBUG
            .onChange(of: pinned) { if host.preview { host.fixturePinnedTime = pinned } }
        #endif
        .onChange(of: metric) { clearFocus() }
        .onChange(of: model.trace) { clearFocus() }
        .onChange(of: model.range) { clearFocus() }
        .onChange(of: host.windowVisible) { if !host.windowVisible { clearFocus() } }
        .onChange(of: series.end) {
            if pinned != nil && lock == nil { clearFocus() }
        }
    }

    private func clearFocus() {
        cursor = nil
        pinned = nil
    }

    @ViewBuilder private func timeButton(_ reading: DashboardPoint, focused: Bool, fixed: Bool) -> some View {
        let time = DashboardValue.clock(reading.date)
        if fixed {
            Button(action: clearFocus) {
                HStack(spacing: 5) {
                    Image(systemName: "pin.fill")
                    Text(time)
                    Image(systemName: "xmark.circle.fill").symbolRenderingMode(.hierarchical)
                }
                .font(.system(size: 11.5, weight: .medium)).monospacedDigit()
                .padding(.horizontal, 7).frame(height: 23).foregroundStyle(p.accent)
            }.buttonStyle(Touchable(radius: 12, resting: p.softBlue))
                .testLocation("trace.unpin")
                .help("取消固定，返回最新读数").accessibilityLabel("取消固定 " + time)
        } else {
            Text((focused ? "回看  " : "") + time)
                .font(.system(size: 11.5, weight: .medium)).monospacedDigit().singleLine()
                .foregroundStyle(focused ? p.accent : p.secondary)
                .accessibilityLabel("采样于 " + time)
        }
    }

    private var selector: some View {
        SlidingPicker(
            label: "监测项目", options: DashboardMetric.allCases,
            selection: Binding(get: { metric }, set: { model.select($0) }),
            width: compact ? 201 : 236, allowsReselection: true, marker: { "select." + $0.rawValue },
            name: { $0.rawValue })
    }

    private func entry(_ title: String, _ value: String, _ color: Color, symbol: String? = nil) -> some View {
        HStack(spacing: 5) {
            if let symbol {
                Image(systemName: symbol).font(.system(size: 12, weight: .bold))
                    .foregroundStyle(color).accessibilityHidden(true)
            } else {
                Circle().fill(color).frame(width: 7, height: 7)
            }
            Text(title).foregroundStyle(p.secondary).font(.system(size: 12))
            Text(value).foregroundStyle(p.ink)
                .font(.system(size: compact ? 14 : 20, weight: .semibold, design: .rounded)).monospacedDigit()
        }
        .singleLine().minimumScaleFactor(0.82)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func legend(_ point: DashboardPoint?, series: DashboardSeries) -> some View {
        let color = metric.color(p)
        HStack(spacing: compact ? 11 : 18) {
            if series.dual {
                entry(series.labels.0, series.reading(point), color, symbol: "arrow.down")
                entry(
                    series.labels.1, series.reading(point, secondary: true), series.secondaryColor(p),
                    symbol: "arrow.up")
            } else if series.trace != .all {
                entry(series.unit == .fraction ? "使用率" : "占用", series.reading(point), color)
            } else if metric == .cpu {
                entry("使用", DashboardValue.percent(point?.cpu), color)
                entry("空闲", DashboardValue.percent(point?.cpu.map { 1 - $0 }), p.secondary)
            } else if metric == .gpu {
                entry("使用率", series.reading(point), color)
                if let count = point?.detail.graphics?.cores {
                    entry("图形核心", "\(count) 核", p.secondary)
                }
            } else if metric == .memory {
                entry("已用", point?.memory.map { DashboardValue.memory($0.used) } ?? "—", color)
                entry("交换空间", point?.swap.map { DashboardValue.ramSize(Double($0)) } ?? "—", p.secondary)
            } else {
                entry("已用", point?.disk.map { DashboardValue.storage($0.used) } ?? "—", color)
                entry("可用", point?.disk.map { DashboardValue.storage($0.available) } ?? "—", p.secondary)
            }
        }.help(series.hint)
    }
}

private struct DashboardSummary: View {
    let series: DashboardSeries
    let compact: Bool
    @Environment(\.colorScheme) private var scheme
    private var p: Palette { Palette(scheme) }
    var body: some View {
        let main = series.primary
        let unit = series.unit
        VStack(spacing: 10) {
            Hairline()
            HStack(spacing: 0) {
                if let other = series.secondary {
                    cell("平均" + series.labels.0, unit.format(main.average))
                    cell(series.labels.0 + "峰值", unit.format(main.maximum))
                    cell("平均" + series.labels.1, unit.format(other.average))
                    cell(series.labels.1 + "峰值", unit.format(other.maximum), last: true)
                } else {
                    cell("平均", unit.format(main.average))
                    cell("最高", unit.format(main.maximum))
                    cell("最低", unit.format(main.minimum))
                    cell("有效采样", "\(main.count) 次", last: true)
                }
            }
        }
        .help("按实际采样时间计算平均值，暂停和缺失区间不参与计算。点击曲线可固定某一时刻。")
    }

    private func cell(_ label: String, _ value: String, last: Bool = false) -> some View {
        HStack(spacing: 0) {
            VStack(spacing: 3) {
                Text(label).font(.system(size: 11.5)).foregroundStyle(p.secondary)
                Text(value).monospacedDigit().font(
                    .system(size: compact ? 12.5 : 13.5, weight: .semibold, design: .rounded)
                )
                .foregroundStyle(p.ink).singleLine().minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity).accessibilityElement(children: .combine)
            if !last { Rectangle().fill(p.line).frame(width: 1, height: 24) }
        }.frame(maxWidth: .infinity)
    }
}

private struct DashboardPlot: View {
    let series: DashboardSeries
    let focus: DashboardPoint?
    let height: CGFloat
    @Binding var cursor: Double?
    @Binding var pinned: Date?
    @Environment(\.colorScheme) private var scheme
    private var p: Palette { Palette(scheme) }
    @Environment(\.accessibilityDifferentiateWithoutColor) private var distinguish
    private var metrics: DashboardMetric { series.metric }
    private var scaleWidth: CGFloat { series.unit == .fraction ? 36 : 73 }

    private var empty: String? {
        guard let last = series.data.last else { return "正在读取系统数据" }
        if series.primary.count > 0 { return nil }
        if series.trace == .io { return "等待磁盘读写计数" }
        if series.trace != .all { return "该时段没有这项读数" }
        switch metrics {
        case .network: return last.hasNetwork ? "正在计算上下行速率" : "暂无可用的网络读数"
        case .gpu: return "图形驱动未提供 GPU 使用率"
        case .cpu: return last.hasProcessor ? "正在计算 CPU 使用率" : "暂无 CPU 读数"
        case .memory: return "暂无内存读数"
        case .disk: return "暂无磁盘读数"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 12) {
                ZStack(alignment: .trailing) {
                    ForEach(0..<5) { index in
                        let fraction = Double(4 - index) / 4
                        let label = series.unit.format(fraction * series.ceiling)
                        Text(label)
                            .frame(width: scaleWidth, alignment: .trailing)
                            .offset(y: height * (0.5 - fraction))
                    }
                }
                .frame(height: height).accessibilityHidden(true)
                ZStack {
                    let color = metrics.color(p)
                    let secondary = series.secondaryColor(p)
                    let grid = p.secondary.opacity(p.dark ? 0.26 : 0.22)
                    Canvas { context, canvas in
                        let size = CGSize(width: max(0, canvas.width - 14), height: max(0, canvas.height - 14))
                        context.translateBy(x: 7, y: 7)
                        let ink = DashboardInk(series: series, focus: focus, p: p, distinguish: distinguish)
                        ink.drawGrid(&context, size, color: grid)
                        if let focus {
                            let x = size.width * series.x(focus)
                            var guide = Path()
                            guide.move(to: CGPoint(x: x, y: 0))
                            guide.addLine(to: CGPoint(x: x, y: size.height))
                            context.stroke(
                                guide, with: .color(color.opacity(0.55)),
                                style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                        }
                        ink.drawSeries(&context, size, color: color, upload: false)
                        if series.dual { ink.drawSeries(&context, size, color: secondary, upload: true) }
                    }
                    .modifier(ChartEntrance())
                    .id(series.trace)
                    .id(series.metric)
                    .padding(-7)
                    .overlay {
                        PlotPointer(
                            hover: { fraction in
                                guard pinned == nil else { return }
                                cursor = fraction
                            },
                            select: { fraction in
                                cursor = nil
                                guard let candidate = series.nearest(fraction),
                                    series.normalized(candidate) != nil
                                else {
                                    pinned = nil
                                    return
                                }
                                pinned = pinned == candidate.date ? nil : candidate.date
                            })
                    }
                    .overlay {
                        if let empty {
                            Text(empty).font(.system(size: 12.5, weight: .medium)).foregroundStyle(p.secondary)
                                .padding(.horizontal, 14).padding(.vertical, 7)
                                .background(p.chrome, in: .capsule)
                                .allowsHitTesting(false)
                        }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(series.title + "，" + (empty ?? series.rangeDescription))
                    .accessibilityValue(accessibleReading)
                    .accessibilityHint("悬停回看，单击固定读数，再点一次取消")
                    .accessibilityAdjustableAction { direction in
                        let available = series.data.filter { series.normalized($0) != nil }
                        guard !available.isEmpty else { return }
                        let index = available.firstIndex { $0.date == pinned } ?? (available.count - 1)
                        let delta = direction == .increment ? 1 : -1
                        pinned = available[min(available.count - 1, max(0, index + delta))].date
                    }
                }
                .frame(maxWidth: .infinity).frame(height: height).testLocation("trace.plot").padding(.trailing, 5)
            }
            GeometryReader { geometry in
                ForEach(0..<5) { i in
                    let time = series.start.addingTimeInterval(series.span * Double(i) / 4)
                    let start = scaleWidth + 12
                    let x = start + (geometry.size.width - start - 5) * Double(i) / 4
                    Text(DashboardValue.clock(time)).fixedSize()
                        .position(x: min(x, geometry.size.width - 22), y: 6)
                }
            }.frame(height: 13).accessibilityHidden(true)
        }
        .font(.system(size: 10.5)).monospacedDigit().foregroundStyle(p.secondary)
    }

    private var accessibleReading: String {
        guard let point = focus ?? series.data.last else { return "暂无读数" }
        let time = DashboardValue.clock(point.date)
        if series.dual {
            return time + "，" + series.labels.0 + series.reading(point) + "，" + series.labels.1
                + series.reading(point, secondary: true)
        }
        return time + "，" + series.reading(point)
    }

}

struct DashboardInk {
    let series: DashboardSeries
    let focus: DashboardPoint?
    let p: Palette
    let distinguish: Bool
    var overview = false
    var restrained = false
    var featured = false

    func drawGrid(_ context: inout GraphicsContext, _ size: CGSize, color: Color) {
        var grid = Path()
        for i in 0..<5 {
            let y = size.height * CGFloat(i) / 4
            grid.move(to: CGPoint(x: 0, y: y))
            grid.addLine(to: CGPoint(x: size.width, y: y))
        }
        context.stroke(grid, with: .color(color), style: StrokeStyle(lineWidth: 0.75, dash: [3, 4]))
    }

    func drawSeries(_ context: inout GraphicsContext, _ size: CGSize, color: Color, upload: Bool) {
        func position(_ point: DashboardPoint) -> CGPoint? {
            guard let fraction = series.normalized(point, upload: upload) else { return nil }
            return CGPoint(x: series.x(point) * size.width, y: size.height * (1 - fraction))
        }
        var segments: [[CGPoint]] = []
        var current: [CGPoint] = []
        for point in series.data {
            let coord = position(point)
            if point.startsSegment || coord == nil {
                if !current.isEmpty { segments.append(current) }
                current = []
            }
            if let coord { current.append(coord) }
        }
        if !current.isEmpty { segments.append(current) }
        for segment in segments {
            guard let first = segment.first, let last = segment.last else { continue }
            if segment.count == 1 {
                context.fill(
                    Path(ellipseIn: CGRect(x: first.x - 2, y: first.y - 2, width: 4, height: 4)),
                    with: .color(color))
                continue
            }
            var line = Path()
            line.move(to: first)
            var previous = first
            for next in segment.dropFirst() {
                let step = (next.x - previous.x) * 0.33
                line.addCurve(
                    to: next, control1: CGPoint(x: previous.x + step, y: previous.y),
                    control2: CGPoint(x: next.x - step, y: next.y))
                previous = next
            }
            var fill = line
            fill.addLine(to: CGPoint(x: last.x, y: size.height))
            fill.addLine(to: CGPoint(x: first.x, y: size.height))
            fill.closeSubpath()
            context.fill(
                fill,
                with: .linearGradient(
                    Gradient(colors: [
                        color.opacity(
                            featured ? 0.36 : restrained ? 0.15 : overview ? (p.dark ? 0.39 : 0.25) : 0.24),
                        color.opacity(overview ? 0.015 : 0.012),
                    ]),
                    startPoint: overview ? CGPoint(x: 0, y: line.boundingRect.minY) : .zero,
                    endPoint: CGPoint(x: 0, y: size.height + 0.01)))
            let stroke: GraphicsContext.Shading =
                featured
                ? .linearGradient(
                    Gradient(colors: [
                        Color(rgb: p.dark ? 0xaa9aff : 0x6754ea), color,
                        Color(rgb: p.dark ? 0x7ce0ff : 0x118ede),
                    ]), startPoint: .zero, endPoint: .init(x: size.width, y: 0))
                : .color(color)
            context.stroke(
                line, with: stroke,
                style: StrokeStyle(
                    lineWidth: restrained ? 1.65 : upload ? 1.8 : overview && size.height > 85 ? 2.6 : 2.2,
                    lineCap: .round,
                    lineJoin: .round,
                    dash: distinguish && upload ? [4, 4] : []))
        }
        if let point = focus ?? series.data.last, let end = position(point) {
            let halo = Path(ellipseIn: CGRect(x: end.x - 6, y: end.y - 6, width: 12, height: 12))
            let dot = Path(ellipseIn: CGRect(x: end.x - 3.5, y: end.y - 3.5, width: 7, height: 7))
            if restrained { return }
            context.fill(halo, with: .color(color.opacity(0.19)))
            context.fill(dot, with: .color(color))
            context.stroke(dot, with: .color(p.chrome), lineWidth: 1.3)
        }
    }
}
