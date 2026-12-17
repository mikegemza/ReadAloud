import AppKit

// Draw the same vector at every macOS icon size.
func drawIcon(_ size: Int, to url: URL) throws {
    let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let context = NSGraphicsContext(bitmapImageRep: image)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    let scale = CGFloat(size) / 1024
    context.cgContext.scaleBy(x: scale, y: scale)
    func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> NSColor {
        NSColor(srgbRed: r / 255, green: g / 255, blue: b / 255, alpha: 1)
    }
    let tile = NSBezierPath(roundedRect: NSRect(x: 96, y: 96, width: 832, height: 832),
                            xRadius: 195, yRadius: 195)
    let shadow = NSShadow()
    shadow.shadowOffset = CGSize(width: 0, height: -14 * scale)
    shadow.shadowBlurRadius = 24 * scale
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.26)
    NSGraphicsContext.saveGraphicsState()
    shadow.set()
    rgb(70, 64, 202).setFill()
    tile.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(colors: [rgb(100, 173, 255), rgb(85, 88, 223), rgb(55, 35, 155)])!
        .draw(in: tile, angle: -58)
    NSColor.white.withAlphaComponent(0.24).setStroke()
    tile.lineWidth = 6
    tile.stroke()
    let bubble = NSBezierPath()
    bubble.move(to: CGPoint(x: 448, y: 310))
    bubble.curve(to: CGPoint(x: 316, y: 237), controlPoint1: CGPoint(x: 404, y: 265),
                 controlPoint2: CGPoint(x: 350, y: 236))
    bubble.curve(to: CGPoint(x: 330, y: 342), controlPoint1: CGPoint(x: 292, y: 237),
                 controlPoint2: CGPoint(x: 338, y: 290))
    bubble.curve(to: CGPoint(x: 224, y: 518), controlPoint1: CGPoint(x: 258, y: 382),
                 controlPoint2: CGPoint(x: 224, y: 438))
    bubble.line(to: CGPoint(x: 224, y: 555))
    bubble.curve(to: CGPoint(x: 448, y: 766), controlPoint1: CGPoint(x: 224, y: 682),
                 controlPoint2: CGPoint(x: 317, y: 766))
    bubble.line(to: CGPoint(x: 576, y: 766))
    bubble.curve(to: CGPoint(x: 800, y: 555), controlPoint1: CGPoint(x: 707, y: 766),
                 controlPoint2: CGPoint(x: 800, y: 682))
    bubble.line(to: CGPoint(x: 800, y: 521))
    bubble.curve(to: CGPoint(x: 576, y: 310), controlPoint1: CGPoint(x: 800, y: 392),
                 controlPoint2: CGPoint(x: 707, y: 310))
    bubble.close()
    NSGraphicsContext.saveGraphicsState()
    shadow.set()
    NSColor.white.setFill()
    bubble.fill()
    NSGraphicsContext.restoreGraphicsState()
    for (i, h) in [78, 158, 254, 174, 96].enumerated() {
        let rect = CGRect(x: 335 + 77 * i, y: 538 - h / 2, width: 46, height: h)
        let bar = NSBezierPath(roundedRect: rect, xRadius: 23, yRadius: 23)
        NSGradient(starting: rgb(68, 54, 179), ending: rgb(88, 126, 246))!.draw(in: bar, angle: 90)
    }
    NSGraphicsContext.restoreGraphicsState()
    try image.representation(using: .png, properties: [:])!.write(to: url)
}

let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
for size in [16, 32, 128, 256, 512] {
    for scale in 1...2 {
        let name = "icon_\(size)x\(size)" + (scale == 2 ? "@2x" : "") + ".png"
        try drawIcon(size * scale, to: folder.appendingPathComponent(name))
    }
}
