import AppKit

// Finder places the live icons at (160, 151) and (426, 151), measured from
// the top left. Cover the full window even when its optional bars are hidden.
let width = 600
let height = 360
let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width * 2,
    pixelsHigh: height * 2, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
    isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
bitmap.size = NSSize(width: width, height: height)
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)

func rgb(_ hex: Int) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat(hex >> 8 & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: 1)
}

let canvas = NSRect(origin: .zero, size: bitmap.size)
NSGradient(colors: [rgb(0xf3f9e8), .white, .white, rgb(0xe0f6ed)])!
    .draw(in: canvas, angle: -90)

let target = NSBezierPath(roundedRect: NSRect(x: 336, y: 102, width: 180, height: 186),
                          xRadius: 32, yRadius: 32)
NSGradient(starting: rgb(0xeaf9df), ending: rgb(0xdaf4e9))!.draw(in: target, angle: -68)

func instruction(_ parts: [String], top: CGFloat, size: CGFloat, color: NSColor) {
    let line = NSMutableAttributedString()
    for (index, part) in parts.enumerated() {
        let emphasized = index % 2 == 1
        line.append(NSAttributedString(string: part, attributes: [
            .font: NSFont(name: emphasized ? "HelveticaNeue-Medium" : "HelveticaNeue", size: size)
                ?? NSFont.systemFont(ofSize: size, weight: emphasized ? .semibold : .regular),
            .foregroundColor: emphasized ? NSColor.black : color
        ]))
    }
    line.draw(at: NSPoint(x: (canvas.width - line.size().width) / 2,
                          y: canvas.height - top - line.size().height))
}
instruction(["To install, drag ", "MenuWish", " to ", "Applications"], top: 29, size: 13, color: rgb(0x737373))

let arrow = NSBezierPath()
arrow.move(to: NSPoint(x: 239, y: 211))
arrow.curve(to: NSPoint(x: 347, y: 211), controlPoint1: NSPoint(x: 270, y: 228),
            controlPoint2: NSPoint(x: 313, y: 228))
arrow.move(to: NSPoint(x: 341, y: 225))
arrow.line(to: NSPoint(x: 347, y: 211))
arrow.line(to: NSPoint(x: 332, y: 207))
arrow.lineWidth = 2.5
arrow.lineCapStyle = .round
arrow.lineJoinStyle = .round
rgb(0x339865).setStroke()
arrow.stroke()

// Echo the four-point glints on the mouse button.
func glint(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat, _ color: NSColor) {
    let star = NSBezierPath()
    let points = [NSPoint(x: 0, y: radius), NSPoint(x: radius * 0.8, y: 0),
                  NSPoint(x: 0, y: -radius), NSPoint(x: -radius * 0.8, y: 0)]
    star.move(to: points[0])
    for i in points.indices {
        star.curve(to: points[(i + 1) % 4], controlPoint1: .zero, controlPoint2: .zero)
    }
    var transform = AffineTransform()
    transform.translate(x: x, y: y)
    star.transform(using: transform)
    color.setFill()
    star.fill()
}
glint(223, 248, 12, rgb(0x86cf51))
glint(235, 258, 6, rgb(0x42b878))
NSGraphicsContext.restoreGraphicsState()
// PackBits keeps repeated pixels easy for the DMG's LZMA compressor to find.
try bitmap.representation(using: .tiff, properties: [.compressionMethod: NSBitmapImageRep.TIFFCompression.packBits.rawValue])!
    .write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
