// Draws the app icon: a dark TV-like tile with frosted panels and a coral accent.
// Usage: swift tools/make-icon.swift <output.iconset>
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments[1])
try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

func draw(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(px) / 1024
    func r(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> NSRect { NSRect(x: x * s, y: y * s, width: w * s, height: h * s) }
    // tile
    let tile = NSBezierPath(roundedRect: r(100, 100, 824, 824), xRadius: 185 * s, yRadius: 185 * s)
    NSGradient(colors: [NSColor(srgbRed: 0.42, green: 0.27, blue: 0.47, alpha: 1),
                        NSColor(srgbRed: 0.91, green: 0.55, blue: 0.42, alpha: 1)])!.draw(in: tile, angle: -90)
    // panels
    let glass = NSColor(srgbRed: 0.055, green: 0.067, blue: 0.078, alpha: 0.78)
    glass.setFill()
    NSBezierPath(roundedRect: r(190, 530, 380, 290), xRadius: 48 * s, yRadius: 48 * s).fill()
    NSBezierPath(roundedRect: r(600, 530, 234, 290), xRadius: 48 * s, yRadius: 48 * s).fill()
    NSBezierPath(roundedRect: r(190, 204, 424, 296), xRadius: 48 * s, yRadius: 48 * s).fill()
    NSBezierPath(roundedRect: r(644, 204, 190, 296), xRadius: 48 * s, yRadius: 48 * s).fill()
    // clock digits as rounded bars
    NSColor(srgbRed: 0.95, green: 0.95, blue: 0.93, alpha: 1).setFill()
    NSBezierPath(roundedRect: r(236, 640, 220, 70), xRadius: 35 * s, yRadius: 35 * s).fill()
    // sun
    NSColor(srgbRed: 0.965, green: 0.78, blue: 0.306, alpha: 1).setFill()
    NSBezierPath(ovalIn: r(672, 630, 90, 90)).fill()
    // event lines with coral dot
    NSColor(srgbRed: 1, green: 0.416, blue: 0.322, alpha: 1).setFill()
    NSBezierPath(ovalIn: r(236, 400, 44, 44)).fill()
    NSColor(srgbRed: 0.78, green: 0.8, blue: 0.81, alpha: 1).setFill()
    NSBezierPath(roundedRect: r(300, 404, 260, 36), xRadius: 18 * s, yRadius: 18 * s).fill()
    NSBezierPath(roundedRect: r(236, 290, 300, 36), xRadius: 18 * s, yRadius: 18 * s).fill()
    // month dots
    for i in 0..<3 { for j in 0..<3 {
        NSBezierPath(ovalIn: r(684 + CGFloat(i) * 44, 270 + CGFloat(j) * 60, 22, 22)).fill()
    } }
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for (name, px) in [("16x16", 16), ("16x16@2x", 32), ("32x32", 32), ("32x32@2x", 64), ("128x128", 128),
                   ("128x128@2x", 256), ("256x256", 256), ("256x256@2x", 512), ("512x512", 512), ("512x512@2x", 1024)] {
    try! draw(px).write(to: out.appendingPathComponent("icon_\(name).png"))
}
