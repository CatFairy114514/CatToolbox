import SwiftUI
import ToolboxKit

struct QuickDashboard: View {
    let host: Host
    var compact = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.catMotion) private var motion
    private var p: Palette { Palette(scheme) }
    private var model: DashboardModel { host.dashboard }
    private var point: DashboardPoint? { model.displayedPoint }
    private func show(_ metric: DashboardMetric) {
        host.inspect(metric, bringForward: true)
    }

    var body: some View {
        let alert = host.registry.quickAlert
        VStack(spacing: compact ? 0 : 7) {
            HStack(spacing: 7) {
                Button {
                    host.showOverview()
                    host.show(.dashboard)
                } label: {
                    HStack(spacing: 5) {
                        if alert == nil && !compact {
                            Image(systemName: "waveform.path.ecg").font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(DashboardMetric.memory.color(p))
                        }
                        Text("仪表盘").font(.system(size: 14, weight: .semibold))
                        Image(systemName: "chevron.right").font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(p.secondary)
                    }.frame(height: 28).contentShape(.rect)
                }.buttonStyle(.plain).fixedSize().accessibilityLabel("打开仪表盘")
                alert
                Spacer(minLength: 0)
                if model.paused {
                    ControlAction(
                        title: "已暂停 · 继续", symbol: "play.fill", emphasized: true, action: model.togglePause)
                } else {
                    Button {
                        show(.network)
                    } label: {
                        let layout =
                            alert == nil
                            ? AnyLayout(HStackLayout(spacing: 10))
                            : AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
                        layout {
                            transfer(down: true)
                            transfer(down: false)
                        }.frame(height: 28).contentShape(.rect)
                    }.buttonStyle(.plain)
                        .help("查看上下行速率和流量趋势")
                        .accessibilityLabel("网络流量")
                        .accessibilityValue("下载 " + speed(true) + "，上传 " + speed(false))
                }
            }.padding(.horizontal, 5)
            HStack(spacing: 0) {
                ForEach([DashboardMetric.cpu, .memory, .disk], id: \.self) { metric in
                    reading(metric)
                }
            }
        }
        .padding(.horizontal, compact ? 10 : 13)
        .padding(.top, compact ? 5 : 9).padding(.bottom, compact ? 7 : 12)
        .frame(maxWidth: .infinity)
        .controlSurface(compact ? 22 : 26)
    }

    private func speed(_ down: Bool) -> String {
        guard let rate = point?.rate else {
            return model.priming && point?.hasNetwork != false ? "···" : "—"
        }
        return DashboardValue.rate(down ? rate.download : rate.upload)
    }

    private func transfer(down: Bool) -> some View {
        HStack(spacing: 3) {
            Image(systemName: down ? "arrow.down" : "arrow.up")
                .font(.system(size: 11.5, weight: .bold))
                .foregroundStyle((down ? DashboardMetric.cpu : .memory).color(p))
            Text(speed(down)).monospacedDigit().singleLine().minimumScaleFactor(0.8)
                .contentTransition(.opacity)
                .animation(motion && point?.rate != nil ? Motion.quick : nil, value: point?.rate != nil)
        }.font(.system(size: 11.5, weight: .medium))
    }

    private func reading(_ metric: DashboardMetric) -> some View {
        let value = point.flatMap(metric.fraction)
        let pending = model.priming && (point == nil || (metric == .cpu && point?.hasProcessor == true))
        let number = pending && value == nil ? "···" : DashboardValue.percent(value)
        let detail = description(metric)
        return Button {
            show(metric)
        } label: {
            if compact {
                HStack(spacing: 4) {
                    Text(metric.rawValue).foregroundStyle(p.secondary)
                    Text(number).fontWeight(.semibold).monospacedDigit().foregroundStyle(metric.color(p))
                }.font(.system(size: 12)).frame(maxWidth: .infinity, minHeight: 23).contentShape(.rect)
            } else {
                VStack(spacing: 6) {
                    ZStack {
                        let stroke = StrokeStyle(lineWidth: 5.25, lineCap: .round)
                        let tint = metric.color(p)
                        ZStack {
                            Circle().stroke(
                                tint.opacity(p.dark ? 0.22 : 0.15), style: stroke)
                            // Only animate the first valid reading. Later ticks
                            // repaint once and don't restart an animation.
                            Circle().trim(from: 0, to: value ?? 0)
                                .stroke(
                                    AngularGradient(
                                        colors: [tint, metric.highlight(p)],
                                        center: .center, startAngle: .zero,
                                        endAngle: .degrees(max(1, (value ?? 0) * 360))),
                                    style: stroke
                                )
                                .opacity((value ?? 0) > 0 ? 1 : 0)
                                .animation(
                                    motion && value != nil ? .easeOut(duration: 0.2) : nil, value: value != nil)
                        }.rotationEffect(.degrees(-90))
                        Text(number).font(.system(size: 16.5, weight: .semibold, design: .rounded))
                            .tracking(-0.5).monospacedDigit()
                            .contentTransition(.opacity)
                            .animation(motion && value != nil ? Motion.quick : nil, value: value != nil)
                    }.frame(width: 52, height: 52).padding(.top, 3)
                    Text(metric.rawValue).font(.system(size: 12, weight: .medium))
                        .foregroundStyle(p.text)
                }
                .frame(maxWidth: .infinity)
                .contentShape(.rect(cornerRadius: 17))
            }
        }
        .buttonStyle(Touchable(radius: 17, scale: 0.98))
        .accessibilityLabel(metric.title)
        .accessibilityValue(pending ? "正在采样" : number + "，" + detail)
        .accessibilityHint("打开仪表盘查看趋势")
        .help(detail + " · 查看" + metric.title + "趋势")
    }

    private func description(_ metric: DashboardMetric) -> String {
        guard let point else { return "等待读数" }
        switch metric {
        case .cpu:
            if !point.hasProcessor { return "CPU 读数不可用" }
            return point.cpu == nil ? "正在采样" : "CPU " + DashboardValue.percent(point.cpu)
        case .memory:
            guard let memory = point.memory else { return "内存读数不可用" }
            return DashboardValue.memory(memory.used) + " / " + DashboardValue.memory(memory.total)
        case .disk:
            guard let disk = point.disk else { return "磁盘读数不可用" }
            return "可用 " + DashboardValue.storage(disk.available)
        case .gpu, .network: return metric.title
        }
    }
}
