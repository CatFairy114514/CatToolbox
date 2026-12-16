import AppKit

/// Unit glyph in a 100-by-100 square. The toolbar and the icon renderer share the same curves.
enum CatMark {
    static func outline() -> NSBezierPath {
        let p = NSBezierPath()
        p.move(to: NSPoint(x: 50, y: 89))
        p.curve(
            to: NSPoint(x: 8, y: 53), controlPoint1: NSPoint(x: 23, y: 89), controlPoint2: NSPoint(x: 8, y: 76))
        p.line(to: NSPoint(x: 8, y: 17))
        p.curve(
            to: NSPoint(x: 18, y: 12), controlPoint1: NSPoint(x: 8, y: 10), controlPoint2: NSPoint(x: 12, y: 8))
        p.line(to: NSPoint(x: 36, y: 25))
        p.curve(
            to: NSPoint(x: 64, y: 25), controlPoint1: NSPoint(x: 45, y: 23), controlPoint2: NSPoint(x: 55, y: 23))
        p.line(to: NSPoint(x: 82, y: 12))
        p.curve(
            to: NSPoint(x: 92, y: 17), controlPoint1: NSPoint(x: 88, y: 8), controlPoint2: NSPoint(x: 92, y: 10))
        p.line(to: NSPoint(x: 92, y: 53))
        p.curve(
            to: NSPoint(x: 50, y: 89), controlPoint1: NSPoint(x: 92, y: 76), controlPoint2: NSPoint(x: 77, y: 89))
        p.close()
        p.lineJoinStyle = .round
        p.lineCapStyle = .round
        return p
    }
    static func draw(in rect: NSRect, color: NSColor, small: Bool = false) {
        NSGraphicsContext.saveGraphicsState()
        guard let g = NSGraphicsContext.current?.cgContext else {
            NSGraphicsContext.restoreGraphicsState()
            return
        }
        g.translateBy(x: rect.minX, y: rect.minY)
        g.scaleBy(x: rect.width / 100, y: rect.height / 100)
        color.setStroke()
        color.setFill()
        let shape = outline()
        shape.lineWidth = small ? 9.5 : 8.3
        shape.stroke()
        let w: CGFloat = small ? 10.5 : 9.5
        for x: CGFloat in [35.5, 64.5] {
            NSBezierPath(
                roundedRect: NSRect(x: x - w / 2, y: 46, width: w, height: 18.5), xRadius: w / 2, yRadius: w / 2
            ).fill()
        }
        NSGraphicsContext.restoreGraphicsState()
    }
    static func statusImage() -> NSImage {
        let image = NSImage(size: NSSize(width: 19, height: 18), flipped: true) { _ in
            draw(in: NSRect(x: 0.5, y: 0, width: 18, height: 18), color: .black, small: true)
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Cat的工具箱"
        return image
    }
}
