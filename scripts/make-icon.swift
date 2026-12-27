// Draws the app icon. Run from the repo root: swift scripts/make-icon.swift
import AppKit
let dir = "VTVPro/Resources/Assets.xcassets/AppIcon.appiconset"
func png(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let t = NSAffineTransform(); t.scale(by: CGFloat(px) / 1024); t.concat()
    func rr(_ r: NSRect, _ c: CGFloat) -> NSBezierPath { NSBezierPath(roundedRect: r, xRadius: c, yRadius: c) }
    NSGradient(starting: NSColor(srgbRed: 0.24, green: 0.26, blue: 0.34, alpha: 1), ending: NSColor(srgbRed: 0.08, green: 0.09, blue: 0.13, alpha: 1))!
        .draw(in: rr(NSRect(x: 100, y: 100, width: 824, height: 824), 185), angle: -90)
    NSColor(white: 0.93, alpha: 1).setFill()
    rr(NSRect(x: 212, y: 330, width: 600, height: 400), 56).fill()
    rr(NSRect(x: 392, y: 248, width: 240, height: 40), 20).fill()
    NSGradient(starting: NSColor(srgbRed: 0.20, green: 0.45, blue: 0.95, alpha: 1), ending: NSColor(srgbRed: 0.36, green: 0.16, blue: 0.62, alpha: 1))!
        .draw(in: rr(NSRect(x: 240, y: 358, width: 544, height: 344), 34), angle: -60)
    NSColor.white.setFill(); NSBezierPath(ovalIn: NSRect(x: 414, y: 432, width: 196, height: 196)).fill()
    NSColor(srgbRed: 0.96, green: 0.23, blue: 0.26, alpha: 1).setFill(); NSBezierPath(ovalIn: NSRect(x: 438, y: 456, width: 148, height: 148)).fill()
    NSGraphicsContext.current?.flushGraphics()
    return rep.representation(using: .png, properties: [:])!
}
var images: [[String: String]] = []
for s in [16, 32, 128, 256, 512] { for scale in [1, 2] {
    let name = "icon_\(s)@\(scale)x.png"
    try png(s * scale).write(to: URL(fileURLWithPath: "\(dir)/\(name)"))
    images.append(["idiom": "mac", "size": "\(s)x\(s)", "scale": "\(scale)x", "filename": name])
} }
let json: [String: Any] = ["images": images, "info": ["author": "xcode", "version": 1]]
try JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys]).write(to: URL(fileURLWithPath: "\(dir)/Contents.json"))
