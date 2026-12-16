import AppKit
import Foundation

@main
struct AppIcon {
    // Keep the system icon grid. No extra symbols or ornamental elements.
    static func render(_ pixels: Int) -> Data {
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0,
            bitsPerPixel: 0)!
        rep.size = NSSize(width: 1024, height: 1024)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)!
        let g = NSGraphicsContext.current!.cgContext
        g.translateBy(x: 0, y: 1024)
        g.scaleBy(x: 1, y: -1)
        let shape = NSBezierPath(
            roundedRect: .init(x: 100, y: 100, width: 824, height: 824), xRadius: 188, yRadius: 188)
        let dark = NSColor(srgbRed: 0.033, green: 0.038, blue: 0.053, alpha: 1)
        let light = NSColor(srgbRed: 0.140, green: 0.152, blue: 0.187, alpha: 1)
        NSGraphicsContext.saveGraphicsState()
        let s = NSShadow()
        s.shadowColor = NSColor.black.withAlphaComponent(0.28)
        s.shadowOffset = CGSize(width: 0, height: -11)
        s.shadowBlurRadius = 16
        s.set()
        dark.setFill()
        shape.fill()
        NSGraphicsContext.restoreGraphicsState()
        NSGradient(starting: light, ending: dark)!.draw(in: shape, angle: 75)
        let ink = NSColor(srgbRed: 0.966, green: 0.973, blue: 1, alpha: 1)
        let w: CGFloat = pixels < 48 ? 606 : 556
        CatMark.draw(
            in: .init(x: 512 - w / 2, y: 512 - w / 2, width: w, height: w), color: ink, small: pixels < 48)
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])!
    }
    static func main() throws {
        let folder = URL(fileURLWithPath: CommandLine.arguments[1])
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for scale in [1, 2] {
            for size in [16, 32, 128, 256, 512] {
                try render(size * scale).write(
                    to: folder.appendingPathComponent("icon_\(size)x\(size)\(scale==2 ? "@2x":"").png"))
            }
        }
    }
}
