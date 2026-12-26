import SwiftUI

/// A resolution-independent device sketch. Drawn locally, never a screen capture.
struct DevicePortrait: View {
    let notebook: Bool

    // The battery sampler may still be warming up or unavailable. A UPS should not
    // turn a known desktop into a laptop either.
    init(product: String?, battery: Bool) {
        if let product, product.localizedCaseInsensitiveContains("MacBook") {
            notebook = true
        } else if let product,
            ["Mac mini", "Mac Studio", "Mac Pro", "iMac"].contains(where: {
                product.localizedCaseInsensitiveContains($0)
            })
        {
            notebook = false
        } else {
            notebook = battery
        }
    }
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let dark = scheme == .dark
        Canvas { ctx, bounds in
            let scale = min(bounds.width / 240, bounds.height / 148)
            ctx.translateBy(x: (bounds.width - 240 * scale) / 2, y: (bounds.height - 148 * scale) / 2)
            ctx.scaleBy(x: scale, y: scale)
            func gradient(_ colors: [Int], _ x: Double, _ y: Double, _ a: Double, _ b: Double)
                -> GraphicsContext.Shading
            {
                .linearGradient(
                    Gradient(colors: colors.map { Color(rgb: $0) }),
                    startPoint: .init(x: x, y: y), endPoint: .init(x: a, y: b))
            }
            func rect(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ r: Double) -> Path {
                Path(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerRadius: r, style: .continuous)
            }
            let silver = gradient([0x79808d, 0xdadfe6, 0xaaaeba, 0xd5d9e0, 0x868995], 6, 0, 234, 0)
            ctx.drawLayer { c in
                c.addFilter(.blur(radius: 3.7))
                c.fill(
                    rect(notebook ? 18 : 70, 136, notebook ? 204 : 100, 4, 2),
                    with: .color(.black.opacity(dark ? 0.58 : 0.26)))
            }
            if !notebook {
                ctx.fill(
                    rect(98, 118, 44, 20, 2), with: gradient([0x65676a, 0xa9b0bd, 0xdee1e7], 100, 118, 100, 137))
                ctx.fill(rect(84, 136, 72, 3, 1.5), with: silver)
            }
            let body = rect(19, 4, 202, notebook ? 131 : 119, 10)
            ctx.fill(body, with: .color(Color(rgb: 0x101015)))
            ctx.stroke(body, with: silver, lineWidth: 1.35)
            ctx.drawLayer { c in
                c.clip(to: rect(23, 8, 194, notebook ? 122 : 111, 6.5))
                c.fill(
                    rect(22, 6, 196, 128, 0),
                    with: gradient(
                        dark
                            ? [0x182071, 0x3240b4, 0x1679d9, 0x5be4ff]
                            : [0x2671ed, 0x61c4ff, 0x9cefff, 0xf6fdff], 20, 8, 198, 87))
                // Three overlapping folds share the same vanishing point.
                var fold = Path()
                fold.move(to: .init(x: 10, y: 29))
                fold.addCurve(
                    to: .init(x: 238, y: 0), control1: .init(x: 101, y: 153), control2: .init(x: 126, y: -24))
                fold.addLine(to: .init(x: 232, y: 141))
                fold.addLine(to: .init(x: 10, y: 141))
                fold.closeSubpath()
                c.fill(fold, with: gradient([0xe8feff, 0x68deff, 0x0e7fff, 0x0a40d2], 127, 39, 159, 113))
                c.stroke(fold, with: .color(.white.opacity(0.48)), lineWidth: 0.8)
                var ribbon = Path()
                ribbon.move(to: .init(x: 15, y: 105))
                ribbon.addCurve(
                    to: .init(x: 238, y: 20), control1: .init(x: 73, y: 11), control2: .init(x: 159, y: 146))
                ribbon.addLine(to: .init(x: 232, y: 140))
                ribbon.addLine(to: .init(x: 15, y: 140))
                ribbon.closeSubpath()
                c.fill(ribbon, with: gradient([0x16adfe, 0x1044f2, 0x2114ac, 0x130f74], 88, 53, 59, 122))
                c.stroke(ribbon, with: .color(.white.opacity(0.34)), lineWidth: 0.95)
                var wave = Path()
                wave.move(to: .init(x: 59, y: 140))
                wave.addCurve(
                    to: .init(x: 225, y: 35), control1: .init(x: 115, y: 53), control2: .init(x: 171, y: 147))
                wave.addLine(to: .init(x: 231, y: 144))
                wave.closeSubpath()
                c.fill(wave, with: gradient([0xbde9ff, 0x8872ff, 0x5442ef, 0x18178d], 139, 89, 173, 154))
                c.stroke(wave, with: .color(.white.opacity(0.64)), lineWidth: 0.85)
            }
            if notebook {
                ctx.fill(rect(104, 6, 32, 9, 3.3), with: .color(Color(rgb: 0x101015)))
                var base = Path()
                base.move(to: .init(x: 2, y: 132))
                base.addLine(to: .init(x: 238, y: 132))
                base.addQuadCurve(to: .init(x: 227, y: 139), control: .init(x: 238, y: 139))
                base.addLine(to: .init(x: 13, y: 139))
                base.addQuadCurve(to: .init(x: 2, y: 132), control: .init(x: 2, y: 139))
                ctx.fill(base, with: silver)
                ctx.fill(
                    base,
                    with: .linearGradient(
                        Gradient(colors: [.white.opacity(0.42), .clear, .black.opacity(0.54)]),
                        startPoint: .init(x: 1, y: 132), endPoint: .init(x: 1, y: 139)))
                ctx.fill(
                    rect(102, 132, 36, 2.8, 1.4),
                    with: gradient([0xa3a8b1, 0x737785, 0xa7aab3], 103, 132, 137, 132))
            }
        }.aspectRatio(240 / 148, contentMode: .fit).accessibilityHidden(true)
    }
}
