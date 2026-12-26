import AppKit

// Only the app's own 419 × 680 pt green wallpaper fixture is expected here.
// Check strips inside the gaps, excluding the antialiased edge of each card.
enum GlassCheck: Error {
    case invalidInput, invalidImage, unexpectedDimensions, unreadablePixel, darkSeam
}
guard CommandLine.arguments.count == 2 else { throw GlassCheck.invalidInput }
let url = URL(fileURLWithPath: CommandLine.arguments[1])
guard let image = NSBitmapImageRep(data: try Data(contentsOf: url)) else { throw GlassCheck.invalidImage }
let scale = image.pixelsWide / 419
guard (1...3).contains(scale), image.pixelsWide == 419 * scale, image.pixelsHigh == 680 * scale else {
    throw GlassCheck.unexpectedDimensions
}
var regions = [177, 297, 401, 473, 589].map { CGRect(x: 42, y: $0 - 3, width: 335, height: 6) }
regions.append(CGRect(x: 254, y: 179, width: 6, height: 116))
regions.append(CGRect(x: 206, y: 403, width: 7, height: 67))
for center in [140, 218, 272, 326] {
    regions.append(CGRect(x: center - 3, y: 591, width: 6, height: 49))
}
regions.append(CGRect(x: 35, y: 40, width: 7, height: 599))
regions.append(CGRect(x: 377, y: 40, width: 8, height: 599))
var samples = 0
var dark = 0
var minimum: CGFloat = 1
for region in regions {
    for y in (Int(region.minY) * scale)..<(Int(region.maxY) * scale) {
        for x in (Int(region.minX) * scale)..<(Int(region.maxX) * scale) {
            guard let color = image.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else {
                throw GlassCheck.unreadablePixel
            }
            let level = 0.2126 * color.redComponent + 0.7152 * color.greenComponent + 0.0722 * color.blueComponent
            if level < 0.22 { dark += 1 }
            minimum = min(minimum, level)
            samples += 1
        }
    }
}
print("Glass gaps:", regions.count, "regions,", samples, "pixels, dark:", dark, "minimum:", Int(minimum * 255))
guard dark == 0 else { throw GlassCheck.darkSeam }
