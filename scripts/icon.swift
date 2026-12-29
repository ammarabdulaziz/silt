import AppKit
// Boxes drawn to scale, like the map, on graphite, with the one that is leaving lifted out in silver.
let out = CommandLine.arguments[1]
func color(_ hex: Int, _ a: CGFloat = 1) -> NSColor { NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: a) }
func draw(_ px: Int) -> Data {
    let r = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: r)
    let s = CGFloat(px) / 1024
    func shape(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ rad: CGFloat) -> NSBezierPath { NSBezierPath(roundedRect: NSRect(x: x * s, y: y * s, width: w * s, height: h * s), xRadius: rad * s, yRadius: rad * s) }
    func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ hex: Int) { color(hex).setFill(); shape(x, y, w, h, 44).fill() }
    let tile = shape(100, 100, 824, 824, 186)
    NSGraphicsContext.current!.saveGraphicsState(); tile.addClip()
    NSGradient(starting: color(0x4A5058), ending: color(0x22262B))!.draw(in: tile, angle: -60)
    let beam = NSBezierPath(); beam.move(to: NSPoint(x: 100 * s, y: 924 * s)); beam.line(to: NSPoint(x: 760 * s, y: 924 * s)); beam.line(to: NSPoint(x: 260 * s, y: 100 * s)); beam.line(to: NSPoint(x: 100 * s, y: 100 * s)); beam.close()
    color(0xFFFFFF, 0.07).setFill(); beam.fill()
    NSGraphicsContext.current!.restoreGraphicsState()
    box(220, 220, 280, 340, 0x737D88); box(220, 586, 280, 218, 0x87919C); box(526, 220, 278, 262, 0x606973)
    NSGraphicsContext.current!.saveGraphicsState()
    let t = NSAffineTransform(); t.translateX(by: 674 * s, yBy: 680 * s); t.rotate(byDegrees: 10); t.translateX(by: -674 * s, yBy: -680 * s); t.concat()
    let sh = NSShadow(); sh.shadowColor = .black.withAlphaComponent(0.35); sh.shadowBlurRadius = 34 * s; sh.shadowOffset = NSSize(width: 0, height: -14 * s); sh.set()
    box(532, 562, 290, 240, 0xE3E8ED)
    NSGraphicsContext.current!.restoreGraphicsState()
    return r.representation(using: .png, properties: [:])!
}
for b in [16, 32, 128, 256, 512] {
    try! draw(b).write(to: URL(fileURLWithPath: "\(out)/icon_\(b)x\(b).png")); try! draw(b * 2).write(to: URL(fileURLWithPath: "\(out)/icon_\(b)x\(b)@2x.png"))
}
