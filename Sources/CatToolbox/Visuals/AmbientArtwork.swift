import SwiftUI

/// Shared vector artwork for the appearance samples and the screens in device illustrations.
/// The normalized paths stay sharp at every backing scale. No bitmaps or external assets.
struct DesktopArtwork: View {
    let dark: Bool
    var reversed = false
    var body: some View {
        Canvas { context, size in
            Self.draw(in: &context, size: size, dark: dark, reversed: reversed)
        }.accessibilityHidden(true)
    }
    static func draw(in g: inout GraphicsContext, size: CGSize, dark: Bool, reversed: Bool = false) {
        guard size.width > 0, size.height > 0 else { return }
        g.drawLayer { ctx in
            ctx.scaleBy(x: size.width, y: size.height)
            if reversed {
                ctx.translateBy(x: 1, y: 0)
                ctx.scaleBy(x: -1, y: 1)
            }
            let bounds = CGRect(x: 0, y: 0, width: 1, height: 1)
            ctx.clip(to: Path(bounds))
            func colors(_ night: [Int], _ day: [Int]) -> Gradient {
                Gradient(colors: (dark ? night : day).map { Color(rgb: $0) })
            }
            ctx.fill(
                Path(bounds),
                with: .linearGradient(
                    colors([0x070e39, 0x173687, 0x7472d8], [0x7aa6fc, 0xacc7ff, 0xf5edff]),
                    startPoint: CGPoint(x: 0.95, y: 0.08), endPoint: CGPoint(x: 0.06, y: 0.94)))
            let far = Path { p in
                p.move(to: .init(x: -0.1, y: 0.33))
                p.addCurve(
                    to: .init(x: 1.1, y: -0.11), control1: .init(x: 0.42, y: 0.82),
                    control2: .init(x: 0.69, y: -0.08))
                p.addLine(to: .init(x: 1.1, y: 1.1))
                p.addLine(to: .init(x: -0.1, y: 1.1))
                p.closeSubpath()
            }
            ctx.fill(
                far,
                with: .linearGradient(
                    colors([0xd2c2ff, 0x7571f1, 0x172884], [0xfff6fe, 0xafacfc, 0x665eda]),
                    startPoint: .init(x: 0.3, y: 0.38), endPoint: .init(x: 0.52, y: 0.78)))
            let mid = Path { p in
                p.move(to: .init(x: -0.05, y: 0.9))
                p.addCurve(
                    to: .init(x: 1.12, y: 0.18), control1: .init(x: 0.19, y: 0.46),
                    control2: .init(x: 0.82, y: 0.68))
                p.addLine(to: .init(x: 1.15, y: 1.1))
                p.addLine(to: .init(x: -0.05, y: 1.1))
                p.closeSubpath()
            }
            ctx.fill(
                mid,
                with: .linearGradient(
                    colors([0x98c8ff, 0x436fef, 0x1c2891], [0xf1f4ff, 0x92bfff, 0x376be1]),
                    startPoint: .init(x: 0.4, y: 0.53), endPoint: .init(x: 0.54, y: 0.87)))
            let near = Path { p in
                p.move(to: .init(x: 0.10, y: 1.04))
                p.addCurve(
                    to: .init(x: 1.08, y: -0.06), control1: .init(x: 0.71, y: 0.95),
                    control2: .init(x: 0.44, y: 0.11))
                p.addLine(to: .init(x: 1.08, y: 1.04))
                p.closeSubpath()
            }
            ctx.fill(
                near,
                with: .linearGradient(
                    colors([0x99d4ff, 0x3379f9, 0x172689, 0x090f3b], [0xedfbff, 0x75acff, 0x4f6cf2, 0x273b9c]),
                    startPoint: .init(x: 0.58, y: 0.30), endPoint: .init(x: 1.01, y: 0.86)))
            ctx.stroke(near, with: .color(.white.opacity(0.62)), lineWidth: 0.008)
            let front = Path { p in
                p.move(to: .init(x: 0.4, y: 1.04))
                p.addCurve(
                    to: .init(x: 1.08, y: 0.36), control1: .init(x: 0.81, y: 0.97),
                    control2: .init(x: 0.84, y: 0.52))
                p.addLine(to: .init(x: 1.08, y: 1.05))
                p.closeSubpath()
            }
            ctx.fill(
                front,
                with: .linearGradient(
                    colors([0x5788e7, 0x121e66, 0x070d31], [0xcad8ff, 0x8093fa, 0x514acf]),
                    startPoint: .init(x: 0.82, y: 0.6), endPoint: .init(x: 0.98, y: 0.94)))
        }
    }
}

struct AppearanceSample: View {
    let style: InterfaceStyle
    private struct MiniWindow: View {
        let dark: Bool
        var body: some View {
            ZStack {
                DesktopArtwork(dark: dark)
                GeometryReader { proxy in
                    let box = proxy.size
                    let w = box.width * 0.67
                    let h = box.height * 0.74
                    let ink: Color = dark ? .white : .black
                    HStack(spacing: 0) {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 1.6) {
                                ForEach(0..<3, id: \.self) { _ in
                                    Circle().fill(ink.opacity(0.47)).frame(width: 3, height: 3)
                                }
                            }
                            Spacer().frame(height: 0)
                            Capsule().fill(Color(rgb: 0x699bff).opacity(0.86)).frame(height: 5)
                            Capsule().fill(ink.opacity(0.17)).frame(height: 3).padding(.trailing, 3)
                            Spacer(minLength: 0)
                        }
                        .padding(6).frame(width: max(28, w * 0.30))
                        .background(ink.opacity(0.05))
                        VStack(alignment: .leading, spacing: 5) {
                            Capsule().fill(ink.opacity(0.47)).frame(width: w * 0.29, height: 4)
                            Capsule().fill(ink.opacity(0.18)).frame(height: 3)
                            Capsule().fill(ink.opacity(0.18)).frame(height: 3).padding(.trailing, 9)
                            Spacer(minLength: 0)
                            HStack {
                                Spacer()
                                Capsule().fill(Color(rgb: 0x4788ff)).frame(width: w * 0.18, height: 6)
                            }
                        }.padding(8)
                    }
                    .frame(width: w, height: h)
                    .background(dark ? Color(rgb: 0x202538).opacity(0.94) : .white.opacity(0.93))
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.white.opacity(0.27), lineWidth: 0.7))
                    .shadow(color: .black.opacity(0.21), radius: 4, y: 2)
                    .position(x: box.width / 2, y: box.height * 0.52)
                }
            }
        }
    }
    var body: some View {
        ZStack {
            MiniWindow(dark: style == .dark)
            if style == .system {
                MiniWindow(dark: true)
                    .mask {
                        HStack(spacing: 0) {
                            Color.clear
                            Color.black
                        }
                    }
            }
        }
        .frame(height: 76)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(
                .white.opacity(0.16), lineWidth: 0.7)
        )
        .accessibilityHidden(true)
    }
}
