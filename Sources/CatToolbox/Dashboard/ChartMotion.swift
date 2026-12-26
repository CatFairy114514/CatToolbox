import SwiftUI

struct TraceIdentity: Hashable {
    let metric: DashboardMetric
    let trace: DashboardTrace
    let range: DashboardRange
}

/// Trace once on entrance or when the user chooses another series. A sampler tick
/// does not restart the entrance, re-run data aggregation or create another timer.
struct ChartEntrance: ViewModifier {
    @LocalState private var entered = false
    @Environment(\.catMotion) private var motion

    func body(content: Content) -> some View {
        content
            .mask(alignment: .leading) {
                Rectangle()
                    .scaleEffect(x: entered || !motion ? 1 : 0, anchor: .leading)
                    .animation(motion ? Motion.trace : nil, value: entered)
            }
            .onAppear { entered = true }
    }
}

/// Slide the already drawn canvas along the time axis. The plotted values are
/// the original measurements. Missing intervals and the paused cursor never move.
private struct TimeShift: GeometryEffect {
    var time: TimeInterval
    let end: TimeInterval
    let span: TimeInterval
    let scrolling: Bool

    var animatableData: TimeInterval {
        get { time }
        set { time = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        let interval = end - time
        guard scrolling, span > 0, interval > 0, interval <= span * 0.15 else {
            return .init(CGAffineTransform.identity)
        }
        let dx = max(0, size.width - 9) * interval / span
        return ProjectionTransform(CGAffineTransform(translationX: dx, y: 0))
    }
}

struct ChartMotion: ViewModifier {
    let series: DashboardSeries
    let paused: Bool
    let range: DashboardRange
    @Environment(\.catMotion) private var motion
    @Environment(\.contentVisible) private var visible

    func body(content: Content) -> some View {
        let date = series.end.timeIntervalSinceReferenceDate
        let live =
            motion && visible && !paused && series.span == Double(range.rawValue)
            && series.data.count > 1 && series.data.last?.startsSegment == false
        content
            .modifier(TimeShift(time: date, end: date, span: series.span, scrolling: live))
            .animation(live ? Motion.sample : nil, value: date)
            .clipped()
            .modifier(ChartEntrance())
            .id(TraceIdentity(metric: series.metric, trace: series.trace, range: range))
    }
}
