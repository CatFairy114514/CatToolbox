import SwiftUI
import ToolboxKit

/// Keep the ornament on the display link, independent from the command polling cadence.
/// Only these paths animate. The metal edges and screen illustrations are static.
private struct SignalPath: View {
    let live: Bool
    let compact: Bool
    let indicatorDiameter: CGFloat
    @Environment(\.contentVisible) private var visible
    @Environment(\.catStaticPreview) private var preview
    @Environment(\.catMotion) private var motion
    @Environment(\.colorScheme) private var scheme
    @LocalState private var onScreen = true
    var body: some View {
        let moving = live && visible && onScreen && motion && !preview
        let colors = Palette(scheme)
        let ink = live ? colors.accent : colors.inactive
        TimelineView(.animation(minimumInterval: 1 / 60, paused: !moving)) { tick in
            let time = moving ? tick.date.timeIntervalSinceReferenceDate : 0.44
            Canvas { context, size in
                let w = size.width
                let h = size.height
                let mid = h / 2
                guard w > 0, h > 0 else { return }
                // The symbol must remain clear, even with full transparency or when the
                // system temporarily omits glass effects during a window transition.
                let radius = indicatorDiameter / 2
                var trackBounds = Path(CGRect(origin: .zero, size: size))
                trackBounds.addEllipse(
                    in: CGRect(
                        x: w / 2 - radius, y: mid - radius, width: indicatorDiameter, height: indicatorDiameter))
                context.clip(to: trackBounds, style: FillStyle(eoFill: true))
                guard live else {
                    var path = Path()
                    path.move(to: .init(x: 0, y: mid))
                    path.addLine(to: .init(x: w, y: mid))
                    context.stroke(
                        path, with: .color(ink.opacity(0.52)),
                        style: .init(lineWidth: 1.2, lineCap: .round, dash: [2, 6]))
                    return
                }
                // Symmetric flow lanes meet at the glass indicator. Two half-sine
                // periods keep the endpoints stationary while the curve breathes.
                let phase = sin(time * 1.24)
                let amplitude = h * (0.168 + 0.032 * phase)
                for sign in [-1.0, 1.0] {
                    let top = sign < 0
                    func pt(_ u: CGFloat) -> CGPoint {
                        let t = Double(u)
                        let dy = sign * amplitude * pow(sin(2 * Double.pi * t), 2)
                        return .init(x: w * u, y: mid + dy)
                    }
                    let line = Path { p in
                        p.move(to: pt(0))
                        for k in 1...60 { p.addLine(to: pt(CGFloat(k) / 60)) }
                    }
                    let weights: [CGFloat] = [0.14, 0.62, 0.28, 0.62, 0.14]
                    let gradient = Gradient(colors: weights.map { ink.opacity($0 * (top ? 1 : 0.68)) })
                    context.stroke(
                        line, with: .linearGradient(gradient, startPoint: .zero, endPoint: .init(x: w, y: 0)),
                        style: .init(lineWidth: compact ? 1 : 1.2, lineCap: .round))
                    let cycle = (time / (compact ? 3.0 : 4.15) + (top ? 0.08 : 0.25)).truncatingRemainder(
                        dividingBy: 1)
                    let u = top ? 1 - cycle : cycle
                    let fade = min(1, max(0, (abs(u - 0.5) * w - radius + 3) / (compact ? 9 : 13)))
                    let alpha = min(1, sin(u * .pi) * 5) * fade
                    let dot = pt(u)
                    let r: CGFloat = compact ? 1.9 : 2.5
                    let tail = Path { trail in
                        for k in 0...12 {
                            let p = pt(min(1, max(0, u + (top ? 1 : -1) * Double(12 - k) * 0.009)))
                            if k == 0 { trail.move(to: p) } else { trail.addLine(to: p) }
                        }
                    }
                    context.stroke(
                        tail,
                        with: .linearGradient(
                            .init(colors: [.clear, ink.opacity(alpha)]),
                            startPoint: .init(x: dot.x + (top ? 0.11 : -0.11) * w, y: dot.y), endPoint: dot),
                        style: .init(lineWidth: compact ? 1.35 : 1.7, lineCap: .round))
                    let spot = Path(ellipseIn: CGRect(x: dot.x - r, y: dot.y - r, width: r * 2, height: r * 2))
                    let glow = Path(
                        ellipseIn: .init(x: dot.x - 4 * r, y: dot.y - 4 * r, width: 8 * r, height: 8 * r))
                    context.fill(
                        glow,
                        with: .radialGradient(
                            .init(colors: [ink.opacity(0.44 * alpha), .clear]),
                            center: dot, startRadius: r * 0.15, endRadius: r * 4))
                    context.fill(spot, with: .color(ink.opacity(alpha)))
                }
            }
        }
        .onScrollVisibilityChange(threshold: 0.12) { onScreen = $0 }
        .accessibilityHidden(true)
    }
}

private struct DeviceDrawing: View {
    let laptop: Bool
    let compact: Bool
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let dark = scheme == .dark
        Canvas { context, size in
            let scale = size.width / 100
            context.scaleBy(x: scale, y: scale)
            let body = CGRect(
                x: laptop ? 10 : 9, y: laptop ? 5 : 1, width: laptop ? 80 : 82, height: laptop ? 52 : 49)
            let bezel = Path(roundedRect: body, cornerRadius: 5.2)
            let panel = body.insetBy(dx: 2.6, dy: 2.6)
            let window = Path(roundedRect: panel, cornerRadius: 3)
            let silver = Gradient(
                colors: [0x656e81, 0xb7bed1, 0xf4f6ff, 0xc9d2e3, 0x777f90].map { Color(rgb: $0) })
            let graphite = Gradient(
                colors: [0x485061, 0x9eaabd, 0xd6dceb, 0x8d98af, 0x525c71].map { Color(rgb: $0) })
            if !laptop {
                let arm = Path { p in
                    p.move(to: .init(x: 44, y: 47))
                    p.addLine(to: .init(x: 56, y: 47))
                    p.addLine(to: .init(x: 57.6, y: 60))
                    p.addLine(to: .init(x: 42.4, y: 60))
                    p.closeSubpath()
                }
                context.fill(
                    arm,
                    with: .linearGradient(
                        .init(colors: [Color(rgb: 0x545e76), Color(rgb: 0xc0ccde)]),
                        startPoint: .init(x: 50, y: 49), endPoint: .init(x: 50, y: 59)))
                let foot = Path(roundedRect: .init(x: 34, y: 59, width: 32, height: 2.7), cornerRadius: 1.25)
                context.fill(
                    foot,
                    with: .linearGradient(silver, startPoint: .init(x: 34, y: 60), endPoint: .init(x: 66, y: 60)))
            }
            context.fill(bezel, with: .color(Color(rgb: 0x10131d)))
            context.stroke(
                bezel,
                with: .linearGradient(
                    Gradient(colors: [Color(rgb: 0xa8b2c7), Color(rgb: 0x666d81)]),
                    startPoint: .init(x: 10, y: 0), endPoint: .init(x: 87, y: 55)), lineWidth: 0.9)
            context.drawLayer { screen in
                screen.clip(to: window)
                screen.translateBy(x: panel.minX, y: panel.minY)
                DesktopArtwork.draw(in: &screen, size: panel.size, dark: true, reversed: !laptop)
                screen.fill(
                    Path(CGRect(origin: .zero, size: panel.size)),
                    with: .linearGradient(
                        .init(colors: [Color.white.opacity(0.11), .clear, .black.opacity(0.065)]),
                        startPoint: .zero,
                        endPoint: .init(x: panel.width, y: panel.height)))
            }
            if laptop {
                let notch = Path(roundedRect: .init(x: 43, y: 6, width: 14, height: 4.5), cornerRadius: 1.6)
                context.fill(notch, with: .color(Color(rgb: 0x10131d)))
                let base = Path { p in
                    p.move(to: .init(x: 1, y: 56))
                    p.addLine(to: .init(x: 99, y: 56))
                    p.addLine(to: .init(x: 99, y: 57.6))
                    p.addQuadCurve(to: .init(x: 93, y: 61.3), control: .init(x: 98, y: 61.3))
                    p.addLine(to: .init(x: 7, y: 61.3))
                    p.addQuadCurve(to: .init(x: 1, y: 57.6), control: .init(x: 2, y: 61.3))
                    p.closeSubpath()
                }
                context.fill(
                    base,
                    with: .linearGradient(
                        dark ? silver : graphite, startPoint: .init(x: 1, y: 56), endPoint: .init(x: 99, y: 56)))
                context.fill(
                    base,
                    with: .linearGradient(
                        .init(colors: [.white.opacity(0.4), .clear, .black.opacity(0.31)]),
                        startPoint: .init(x: 0, y: 56), endPoint: .init(x: 0, y: 61.4)))
                context.fill(
                    Path(roundedRect: .init(x: 41, y: 56, width: 18, height: 2.4), cornerRadius: 1.1),
                    with: .color(.black.opacity(0.3)))
                if !compact {
                    var little = context
                    little.translateBy(x: 41.5, y: 23.2)
                    little.scaleBy(x: 0.17, y: 0.17)
                    little.stroke(
                        Path(CatMark.outline().cgPath), with: .color(.white.opacity(0.94)),
                        style: .init(lineWidth: 9.7, lineCap: .round, lineJoin: .round))
                    for x: CGFloat in [30, 59] {
                        little.fill(
                            Path(roundedRect: .init(x: x, y: 46, width: 11, height: 19), cornerRadius: 5.5),
                            with: .color(.white))
                    }
                }
            } else {
                for x: CGFloat in [42.3, 50.8] {
                    for y: CGFloat in [17.7, 26.2] {
                        context.fill(
                            Path(roundedRect: .init(x: x, y: y, width: 6.9, height: 6.9), cornerRadius: 0.6),
                            with: .color(.white.opacity(0.93)))
                    }
                }
            }
        }
        .frame(width: compact ? 50 : 90, height: compact ? 33 : 59)
        .shadow(color: .black.opacity(dark ? 0.23 : 0.14), radius: compact ? 2 : 5, y: compact ? 2 : 4)
        .accessibilityHidden(true)
    }
}

struct LinkArtwork: View {
    let state: ToolSummary
    let compact: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.catMotion) private var motion
    var symbol: String {
        switch state.health {
        case .active: "arrow.left.arrow.right"
        case .paused, .inactive: "pause.fill"
        case .standby: "ellipsis"
        case .needsAttention: "exclamationmark"
        }
    }
    var body: some View {
        let p = Palette(scheme)
        let tint = p.tone(state.health)
        let size: CGFloat = compact ? 32 : 44
        let side: CGFloat = compact ? 62 : 105
        let height: CGFloat = compact ? 36 : 62
        let gap: CGFloat = compact ? 7 : 11
        HStack(spacing: 0) {
            device(mac: true, width: side, height: height, gap: gap)
            VStack(spacing: gap) {
                ZStack {
                    SignalPath(live: state.health == .active, compact: compact, indicatorDiameter: size)
                    ToolStatusIcon(symbol: symbol, tint: tint, size: size)
                }.frame(height: height)
                Text(state.label)
                    .font(.system(size: compact ? 12 : 14, weight: .semibold))
                    .foregroundStyle(tint).lineLimit(1).minimumScaleFactor(0.79)
                    .frame(height: compact ? 17 : 20)
                    .contentTransition(.opacity)
            }.frame(maxWidth: .infinity)
            device(mac: false, width: side, height: height, gap: gap)
        }.animation(motion ? Motion.spring : nil, value: state)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Mac 与 Windows，\(state.label)")
    }
    private func device(mac: Bool, width: CGFloat, height: CGFloat, gap: CGFloat) -> some View {
        VStack(spacing: gap) {
            DeviceDrawing(laptop: mac, compact: compact)
                .saturation(state.health == .active ? 1 : 0.60).frame(height: height)
            Text(mac ? "Mac" : "Windows")
                .font(.system(size: compact ? 11.5 : 13, weight: .medium, design: .rounded))
                .foregroundStyle(Palette(scheme).text)
                .frame(height: compact ? 17 : 20)
        }.frame(width: width)
    }
}

struct LinkPanelBackground: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var solid
    var body: some View {
        let p = Palette(scheme)
        ZStack {
            if solid {
                p.chrome
            } else {
                LinearGradient(
                    colors: [p.blue.opacity(p.dark ? 0.095 : 0.072), .clear],
                    startPoint: .top, endPoint: .bottom)
                EllipticalGradient(
                    colors: [p.blue.opacity(p.dark ? 0.125 : 0.085), .clear],
                    center: .init(x: 0.5, y: 0.21), startRadiusFraction: 0, endRadiusFraction: 0.64)
            }
        }.allowsHitTesting(false)
    }
}
