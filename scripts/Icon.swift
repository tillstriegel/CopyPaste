import AppKit

func drawIcon(size: Int) -> Data {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
                                  bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                  colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    let scale = CGFloat(size) / 1024
    NSGraphicsContext.current!.cgContext.scaleBy(x: scale, y: scale)
    let base = NSBezierPath(roundedRect: NSRect(x: 102, y: 102, width: 820, height: 820),
                            xRadius: 188, yRadius: 188)
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowBlurRadius = 28
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.30)
    shadow.shadowOffset = NSSize(width: 0, height: -16)
    shadow.set()
    NSColor.systemBlue.setFill()
    base.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(colors: [
        NSColor(srgbRed: 0.21, green: 0.8, blue: 0.98, alpha: 1),
        NSColor(srgbRed: 0.07, green: 0.41, blue: 0.96, alpha: 1),
        NSColor(srgbRed: 0.21, green: 0.17, blue: 0.74, alpha: 1)
    ])!.draw(in: base, angle: -72)
    NSColor.white.withAlphaComponent(0.3).setStroke()
    base.lineWidth = 5
    base.stroke()
    NSGraphicsContext.saveGraphicsState()
    let rotation = NSAffineTransform()
    rotation.translateX(by: 440, yBy: 553)
    rotation.rotate(byDegrees: 12)
    rotation.concat()
    NSColor.white.withAlphaComponent(0.78).setFill()
    NSBezierPath(roundedRect: NSRect(x: -178, y: -224, width: 356, height: 448), xRadius: 60, yRadius: 60).fill()
    NSGraphicsContext.restoreGraphicsState()
    let card = NSBezierPath(roundedRect: NSRect(x: 384, y: 242, width: 382, height: 470), xRadius: 68, yRadius: 68)
    NSGraphicsContext.saveGraphicsState()
    shadow.shadowColor = NSColor(srgbRed: 0.06, green: 0.15, blue: 0.55, alpha: 0.45)
    shadow.shadowOffset = NSSize(width: -6, height: -10)
    shadow.set()
    NSColor.white.setFill()
    card.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSColor(srgbRed: 0.11, green: 0.42, blue: 0.91, alpha: 1).setFill()
    for (i, width) in [242, 242, 154].enumerated() {
        NSBezierPath(roundedRect: NSRect(x: 454, y: 546 - i * 90, width: width, height: 38),
                     xRadius: 19, yRadius: 19).fill()
    }
    NSGraphicsContext.restoreGraphicsState()
    return bitmap.representation(using: .png, properties: [:])!
}

let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = "icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"
        try drawIcon(size: size * scale).write(to: directory.appendingPathComponent(name))
    }
}
