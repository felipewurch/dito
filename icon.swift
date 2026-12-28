import AppKit
// Draws the app icon in every size macOS requires.
let dir = CommandLine.arguments[1]
func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> NSColor { NSColor(srgbRed: r, green: g, blue: b, alpha: a) }
for (pt, scale) in [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)] {
    let px = pt * scale, s = CGFloat(px)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let box = NSBezierPath(roundedRect: NSRect(x: s * 0.1, y: s * 0.1, width: s * 0.8, height: s * 0.8), xRadius: s * 0.18, yRadius: s * 0.18)
    NSGradient(starting: rgb(0.95, 0.33, 0.24), ending: rgb(0.70, 0.07, 0.28))!.draw(in: box, angle: -60)
    // A wave that becomes a text cursor: voice on one side, writing on the other.
    NSColor.white.setFill()
    let w = s * 0.055
    for (i, h) in [0.12, 0.26, 0.42, 0.22].enumerated() {
        let x = s * (0.245 + CGFloat(i) * 0.105)
        NSBezierPath(roundedRect: NSRect(x: x, y: s * (0.5 - h / 2), width: w, height: s * h), xRadius: w / 2, yRadius: w / 2).fill()
    }
    let c = s * 0.70, half = s * 0.23, t = s * 0.045
    NSBezierPath(rect: NSRect(x: c - t / 2, y: s * 0.5 - half, width: t, height: half * 2)).fill()
    for y in [s * 0.5 - half, s * 0.5 + half - t] {
        NSBezierPath(roundedRect: NSRect(x: c - s * 0.065, y: y, width: s * 0.13, height: t), xRadius: t / 2, yRadius: t / 2).fill()
    }
    NSGraphicsContext.restoreGraphicsState()
    try! rep.representation(using: .png, properties: [:])!
        .write(to: URL(fileURLWithPath: "\(dir)/icon_\(pt)x\(pt)\(scale == 2 ? "@2x" : "").png"))
}
