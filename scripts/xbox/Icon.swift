// Original local icon. Draw in a 1024-unit, bottom-up coordinate system at every output scale.
import AppKit

let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

func color(_ rgb: Int) -> NSColor {
    NSColor(srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
            blue: CGFloat(rgb & 255) / 255, alpha: 1)
}

func dot(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat, _ rgb: Int) {
    color(rgb).setFill()
    NSBezierPath(ovalIn: NSRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)).fill()
}

func artwork() {
    let tile = NSBezierPath(roundedRect: NSRect(x: 86, y: 86, width: 852, height: 852),
                            xRadius: 199, yRadius: 199)
    NSGraphicsContext.saveGraphicsState()
    let shade = NSShadow()
    shade.shadowColor = NSColor.black.withAlphaComponent(0.24)
    shade.shadowOffset = NSSize(width: 0, height: -12)
    shade.shadowBlurRadius = 20
    shade.set()
    color(0x0d297a).setFill()
    tile.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(starting: color(0x367eff), ending: color(0x142096))!.draw(in: tile, angle: -65)
    NSGraphicsContext.saveGraphicsState()
    tile.addClip()
    let panel = NSBezierPath()
    panel.move(to: CGPoint(x: 620, y: 950))
    panel.line(to: CGPoint(x: 240, y: 70))
    panel.line(to: CGPoint(x: 980, y: 70))
    panel.line(to: CGPoint(x: 980, y: 950))
    panel.close()
    color(0x041656).withAlphaComponent(0.27).setFill()
    panel.fill()
    NSGraphicsContext.restoreGraphicsState()
    color(0x8dc0ff).withAlphaComponent(0.5).setStroke()
    tile.lineWidth = 4
    tile.stroke()

    // Sculpted face and a lower rim. Keep the asymmetric layout legible in the Dock.
    let pad = NSBezierPath()
    pad.move(to: CGPoint(x: 371, y: 698))
    pad.curve(to: CGPoint(x: 653, y: 698), controlPoint1: CGPoint(x: 466, y: 682), controlPoint2: CGPoint(x: 558, y: 682))
    pad.curve(to: CGPoint(x: 817, y: 403), controlPoint1: CGPoint(x: 762, y: 718), controlPoint2: CGPoint(x: 807, y: 559))
    pad.curve(to: CGPoint(x: 688, y: 365), controlPoint1: CGPoint(x: 825, y: 290), controlPoint2: CGPoint(x: 759, y: 270))
    pad.line(to: CGPoint(x: 615, y: 438))
    pad.line(to: CGPoint(x: 409, y: 438))
    pad.line(to: CGPoint(x: 336, y: 365))
    pad.curve(to: CGPoint(x: 207, y: 403), controlPoint1: CGPoint(x: 265, y: 270), controlPoint2: CGPoint(x: 199, y: 290))
    pad.curve(to: CGPoint(x: 371, y: 698), controlPoint1: CGPoint(x: 217, y: 559), controlPoint2: CGPoint(x: 262, y: 718))
    pad.close()
    NSGraphicsContext.saveGraphicsState()
    let offset = NSAffineTransform()
    offset.translateX(by: 0, yBy: -22)
    offset.concat()
    color(0x7ab1fb).setFill()
    pad.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(starting: color(0xffffff), ending: color(0xbddcff))!.draw(in: pad, angle: -77)
    let ink = 0x101d51
    for (x, y) in [(346, 575), (596, 497)] {
        dot(CGFloat(x), CGFloat(y), 60, ink)
        dot(CGFloat(x), CGFloat(y) + 6, 44, 0x39508c)
        dot(CGFloat(x), CGFloat(y), 36, 0x182453)
    }
    color(ink).setFill()
    NSBezierPath(roundedRect: NSRect(x: 403, y: 455, width: 32, height: 98), xRadius: 7, yRadius: 7).fill()
    NSBezierPath(roundedRect: NSRect(x: 370, y: 488, width: 98, height: 32), xRadius: 7, yRadius: 7).fill()
    for (x, y) in [(681, 638), (681, 522), (623, 580), (739, 580)] {
        dot(CGFloat(x), CGFloat(y), 25, ink)
    }
    dot(681, 522, 16, 0xc6ff34)
    dot(512, 619, 15, ink)

    // Desktop pointer in the same acid accent as the UI.
    let arrow = NSBezierPath()
    arrow.move(to: CGPoint(x: 514, y: 453))
    for (x, y) in [(703, 327), (622, 317), (673, 218), (610, 188), (561, 285), (503, 227)] {
        arrow.line(to: CGPoint(x: x, y: y))
    }
    arrow.close()
    arrow.lineJoinStyle = .round
    arrow.lineWidth = 30
    color(ink).setStroke()
    arrow.stroke()
    color(0xc6ff34).setFill()
    arrow.fill()
}

for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = size * scale
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                                      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let context = NSGraphicsContext(bitmapImageRep: bitmap)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.cgContext.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
        artwork()
        NSGraphicsContext.restoreGraphicsState()
        let suffix = scale == 2 ? "@2x" : ""
        let filename = "icon_\(size)x\(size)\(suffix).png"
        try bitmap.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent(filename))
    }
}
