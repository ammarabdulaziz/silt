import AppKit
// Boxes drawn to scale, like the map, with one lifting out in the colour that means "leaving".
let out = CommandLine.arguments[1]
func draw(_ px: Int) -> Data {
    let r = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: r)
    let s = CGFloat(px) / 1024
    func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ hex: Int, _ rad: CGFloat = 28) {
        NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1).setFill()
        NSBezierPath(roundedRect: NSRect(x: x * s, y: y * s, width: w * s, height: h * s), xRadius: rad * s, yRadius: rad * s).fill()
    }
    box(100, 100, 824, 824, 0xF1F2F4, 186)
    box(196, 196, 300, 380, 0x3F6FC2); box(196, 600, 300, 228, 0x24877A)
    box(520, 196, 308, 170, 0xAD7A1F); box(520, 390, 142, 186, 0x7E57A8); box(686, 390, 142, 186, 0x4F6F7D)
    NSGraphicsContext.current!.saveGraphicsState()
    let t = NSAffineTransform(); t.translateX(by: 674 * s, yBy: 730 * s); t.rotate(byDegrees: 9); t.translateX(by: -674 * s, yBy: -730 * s); t.concat()
    let sh = NSShadow(); sh.shadowColor = .black.withAlphaComponent(0.28); sh.shadowBlurRadius = 34 * s; sh.shadowOffset = NSSize(width: 0, height: -14 * s); sh.set()
    box(534, 624, 300, 224, 0xE4512F)
    NSGraphicsContext.current!.restoreGraphicsState()
    return r.representation(using: .png, properties: [:])!
}
for b in [16, 32, 128, 256, 512] {
    try! draw(b).write(to: URL(fileURLWithPath: "\(out)/icon_\(b)x\(b).png")); try! draw(b * 2).write(to: URL(fileURLWithPath: "\(out)/icon_\(b)x\(b)@2x.png"))
}
