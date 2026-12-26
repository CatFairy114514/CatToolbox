import SwiftUI

/// A cursor belongs to one window. Measurements are shared, hover and the local ranking are not.
struct BoardPointer: Equatable {
    let source: DashboardMetric
    let date: Date

    static func target(_ fraction: Double?, in series: DashboardSeries) -> Self? {
        guard let fraction, let point = series.nearest(fraction) else { return nil }
        return .init(source: series.metric, date: point.date)
    }
}

/// Only installed while paused. The large numbers, process table and equipment continue to show
/// the last observation. Small labels mark the exact same historical timestamp on all five plots.
struct BoardGuide: View {
    let series: DashboardSeries
    let color: Color
    @Binding var cursor: BoardPointer?
    let inspect: () -> Void
    @Environment(\.colorScheme) private var scheme
    private var p: Palette { Palette(scheme) }

    var body: some View {
        GeometryReader { bounds in
            let width = max(1, bounds.size.width - 9)
            let height = max(1, bounds.size.height - 12)
            if let cursor, let point = series.data.first(where: { $0.date == cursor.date }) {
                let x = 3 + width * series.x(point)
                let fraction = series.normalized(point)
                let other = series.dual ? series.normalized(point, upload: true) : nil
                let outline = p.chrome
                let guideColor = p.secondary.opacity(0.66)
                let secondary = series.secondaryColor(p)
                Canvas { context, _ in
                    var guide = Path()
                    guide.move(to: CGPoint(x: x, y: 6))
                    guide.addLine(to: CGPoint(x: x, y: 6 + height))
                    context.stroke(
                        guide, with: .color(guideColor),
                        style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
                    func dot(_ value: Double?, tint: Color) {
                        guard let value else { return }
                        let y = 6 + (1 - min(1, max(0, value))) * height
                        let circle = Path(ellipseIn: CGRect(x: x - 3.5, y: y - 3.5, width: 7, height: 7))
                        context.fill(circle, with: .color(tint))
                        context.stroke(circle, with: .color(outline), lineWidth: 1.5)
                    }
                    dot(other, tint: secondary)
                    dot(fraction, tint: color)
                }
                let active = cursor.source == series.metric
                let down = series.metric == .network ? "↓ " : "读 "
                let up = series.metric == .network ? "↑ " : "写 "
                let top = max(fraction ?? 0, other ?? 0) <= 0.56
                HStack(spacing: 6) {
                    if active {
                        Text(DashboardValue.clock(point.date)).foregroundStyle(p.secondary)
                    }
                    if series.dual {
                        Text(down + series.reading(point))
                        Text(up + series.reading(point, secondary: true))
                    } else {
                        Text(series.reading(point))
                    }
                }
                .font(.system(size: bounds.size.width >= 325 ? 12 : 11, weight: .medium))
                .monospacedDigit().singleLine().minimumScaleFactor(0.7)
                .foregroundStyle(p.ink)
                .padding(.vertical, 3).padding(.horizontal, 7)
                .background(p.chrome, in: .capsule)
                .overlay(Capsule().strokeBorder(active ? color : p.border, lineWidth: 1))
                .frame(
                    maxWidth: .infinity, maxHeight: .infinity,
                    alignment: x < width / 2
                        ? (top ? .topTrailing : .bottomTrailing) : (top ? .topLeading : .bottomLeading)
                )
                .allowsHitTesting(false)
                .testLocation("guide." + series.metric.rawValue)
            }

            PlotPointer(
                hover: { fraction in
                    if let fraction {
                        let adjusted = min(1, max(0, (fraction * bounds.size.width - 3) / width))
                        let target = BoardPointer.target(adjusted, in: series)
                        if target != cursor { cursor = target }
                    } else if cursor?.source == series.metric {
                        cursor = nil
                    }
                },
                select: { _ in
                    cursor = nil
                    inspect()
                }
            )
            .testLocation("guide.hit." + series.metric.rawValue)
        }
    }
}
