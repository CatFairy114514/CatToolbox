import Observation
import SwiftUI

/// Exists once per split view. Scrolling only moves the artwork, not the content tree.
@MainActor @Observable final class WindowAtmosphere {
    var scroll: CGFloat = 0
    var response: Double = 0
    var pointer: Double = 0
}

private struct AtmosphereKey: EnvironmentKey {
    static let defaultValue: WindowAtmosphere? = nil
}

extension EnvironmentValues {
    var atmosphere: WindowAtmosphere? {
        get { self[AtmosphereKey.self] }
        set { self[AtmosphereKey.self] = newValue }
    }
}

struct WindowBackdrop: View {
    let destination: Destination
    let state: WindowAtmosphere
    @Environment(\.catMotion) private var motion
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @LocalState private var arrived = false

    private var tone: (hue: Double, bend: Double) {
        switch destination {
        case .tool("network"): (0.553, 0.06)
        case .tool("awake"): (0.643, 0.91)
        case .tool("scenes"): (0.682, -0.34)
        case .tool("resources"): (0.486, 0.68)
        case .tool("campus"): (0.72, 0.55)
        case .tool("clipboard"): (0.526, -0.13)
        case .settings: (0.615, 0.32)
        default: (0.58, -0.6)
        }
    }

    var body: some View {
        let enabled = destination != .dashboard && destination != .activity
        let dark = scheme == .dark
        let base = Color(rgb: dark ? 0x17181c : 0xffffff)
        let bend = tone.bend + state.response * 0.54 + state.pointer * 0.17
        ZStack(alignment: .top) {
            if destination == .dashboard { WindowWash() } else { base }
            if enabled && !opaque {
                GlassWave(hue: tone.hue, bend: bend, dark: dark)
                    .frame(height: 298)
                    .frame(maxWidth: 1060)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .offset(x: arrived || !motion ? 0 : 96)
                    .opacity(arrived || !motion ? 1 : 0)
                    .animation(motion ? Motion.figure : nil, value: arrived)
                    .animation(motion ? Motion.figure : nil, value: destination)
                    .animation(motion ? Motion.figure : nil, value: state.response)
                    .animation(motion ? Motion.focus : nil, value: state.pointer)
                    .offset(y: -state.scroll)
                    .transition(.opacity)
            }
        }
        .animation(motion ? Motion.page : nil, value: enabled)
        .onAppear { arrived = true }
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// A continuous set of translucent Bézier folds. All stops, highlights and
/// reflections follow the same interpolated curve. No video or idle display link.
private struct GlassWave: View, Animatable {
    nonisolated var hue: Double
    nonisolated var bend: Double
    let dark: Bool
    nonisolated var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(hue, bend) }
        set {
            hue = newValue.first
            bend = newValue.second
        }
    }

    var body: some View {
        Canvas { ctx, size in
            let w = size.width
            let h = size.height
            let v = bend
            func point(_ x: Double, _ y: Double) -> CGPoint { .init(x: x * w, y: y * h) }
            func tint(_ delta: Double, _ saturation: Double, _ brightness: Double, _ alpha: Double = 1) -> Color {
                Color(
                    hue: (1 + hue + delta).truncatingRemainder(dividingBy: 1),
                    saturation: saturation, brightness: brightness
                ).opacity(alpha)
            }
            func gradient(_ colors: [Color], _ start: CGPoint, _ end: CGPoint) -> GraphicsContext.Shading {
                .linearGradient(Gradient(colors: colors), startPoint: start, endPoint: end)
            }
            let base = Color(rgb: dark ? 0x17181c : 0xffffff)
            let rect = Path(CGRect(origin: .zero, size: size))
            ctx.fill(
                rect,
                with: .radialGradient(
                    Gradient(colors: [
                        tint(-0.035, 0.47, 1, dark ? 0.64 : 0.86),
                        tint(0.021, 0.53, 1, dark ? 0.38 : 0.49), .clear,
                    ]),
                    center: point(0.94, 0.21), startRadius: 0, endRadius: w * 0.58))
            func ridge(_ index: Double, _ lift: Double = 0) -> Path {
                var p = Path()
                let k = index
                let x = 0.69 + 0.045 * v - 0.02 * k
                let y = 0.41 + 0.112 * k - 0.07 * v + lift
                let dy = 0.098 - v * 0.16 - 0.05 * k
                p.move(to: point(0.13, 0.78 + k * 0.023 + lift))
                p.addCurve(
                    to: point(x, y), control1: point(0.4, 0.36 - 0.16 * v + 0.12 * k + lift),
                    control2: point(x - 0.17, y - dy))
                p.addCurve(
                    to: point(1.22, -0.52 + 0.32 * k + lift),
                    control1: point(x + 0.17, y + dy),
                    control2: point(0.94 - k * 0.04, -0.10 + k * 0.16 + lift))
                return p
            }
            func sheet(_ p: Path) -> Path {
                var closed = p
                closed.addLine(to: point(1.2, 1.1))
                closed.addLine(to: point(0.05, 1.1))
                closed.closeSubpath()
                return closed
            }
            let edge = gradient(
                [.clear, .white.opacity(0.18), .white.opacity(0.92), .white.opacity(0.16)],
                point(0.37, 0.64), point(1, 0.14))
            let back = ridge(-0.9)
            ctx.fill(
                sheet(back),
                with: gradient(
                    [
                        tint(-0.04, 0.28, 1, 0.17), tint(-0.026, 0.39, 1, 0.8), tint(0.036, 0.74, 1, 0.93),
                        tint(0.09, 0.75, 1, 0.68),
                    ],
                    point(0.66, 0), point(0.94, 0.51)))
            ctx.stroke(back, with: edge, lineWidth: 1.2)
            let mid = ridge(0)
            ctx.fill(
                sheet(mid),
                with: gradient(
                    [
                        tint(0.106, 0.85, 0.93), tint(0.05, 0.76, 1), tint(-0.047, 0.63, 1),
                        tint(-0.062, 0.14, 1), .white.opacity(0.15),
                    ],
                    point(0.64, 0.53), point(0.96, 0.11)))
            ctx.stroke(mid, with: edge, lineWidth: 1.25)
            var fold = Path()
            fold.move(to: point(0.16, 0.86))
            fold.addCurve(
                to: point(1.11, 0.38 + v * 0.25),
                control1: point(0.59, 0.93 - v * 0.22), control2: point(0.69 + v * 0.06, -0.1 + v * 0.3))
            ctx.fill(
                sheet(fold),
                with: gradient(
                    [
                        tint(0.085, 0.96, 0.82, 0.6), tint(0.12, 0.48, 1, 0.85),
                        tint(0.12, 0.22, 1, 0.35), .white.opacity(0.2),
                    ], point(0.62, 0.33), point(0.93, 0.72)))
            ctx.stroke(fold, with: edge, lineWidth: 0.9)
            let front = ridge(1.36)
            ctx.fill(
                sheet(front),
                with: gradient(
                    [
                        tint(0.067, 0.84, 0.84), tint(0.036, 0.76, 1), tint(-0.027, 0.36, 1, 0.91),
                        tint(0.09, 0.15, 1, 0.76),
                    ], point(0.79, 0.37), point(0.91, 0.8)))
            ctx.stroke(front, with: edge, lineWidth: 1.45)
            var sweep = Path()
            sweep.move(to: point(0.18, 0.85))
            sweep.addCurve(
                to: point(1.11, 0.18 + 0.26 * v),
                control1: point(0.75, 0.77 + v * 0.17), control2: point(0.84, 0.60 - 0.11 * v))
            ctx.fill(
                sheet(sweep),
                with: gradient(
                    [
                        tint(-0.04, 0.3, 1, 0.54), .white.opacity(0.76), tint(0.028, 0.55, 1, 0.17),
                    ],
                    point(0.8, 0.33), point(1.04, 0.74)))
            ctx.stroke(sweep, with: edge, lineWidth: 1.1)
            // Leave the text column untouched, including long translations at minimum width.
            ctx.fill(
                rect,
                with: gradient(
                    [
                        base, base.opacity(0.98), base.opacity(0.76),
                        base.opacity(0.31), .clear,
                    ], point(0.30, 0.4), point(0.868, 0.46)))
            ctx.fill(
                rect,
                with: gradient(
                    [
                        .clear, base.opacity(0.04), base.opacity(0.28),
                        base.opacity(0.73), base.opacity(0.96), base,
                    ], point(0.9, 0.47), point(0.9, 0.96)))
            if dark { ctx.fill(rect, with: .color(base.opacity(0.28))) }
        }
    }
}
