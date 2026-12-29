// Draws the app icon. Run from the project folder: swift scripts/make-icon.swift
import AppKit

let side = 1024.0, rgb = CGColorSpaceCreateDeviceRGB()
func color(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) -> CGColor { CGColor(red: r, green: g, blue: b, alpha: a) }
func gradient(_ colors: [CGColor], _ stops: [CGFloat]? = nil) -> CGGradient {
    CGGradient(colorsSpace: rgb, colors: colors as CFArray, locations: stops)!
}

let g = CGContext(
    data: nil, width: Int(side), height: Int(side), bitsPerComponent: 8, bytesPerRow: 0, space: rgb,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
let middle = CGPoint(x: 512, y: 512)
func circle(_ radius: Double, at p: CGPoint = middle) -> CGRect {
    CGRect(x: p.x - radius, y: p.y - radius, width: radius * 2, height: radius * 2)
}

// Body
let body = CGPath(
    roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 186, cornerHeight: 186, transform: nil)
g.saveGState(); g.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: color(0, 0, 0, 0.35)); g.addPath(body);
g.setFillColor(color(0.12, 0.12, 0.13)); g.fillPath(); g.restoreGState()
g.saveGState(); g.addPath(body); g.clip()
g.drawLinearGradient(
    gradient([color(0.27, 0.27, 0.29), color(0.09, 0.09, 0.10)]), start: CGPoint(x: 0, y: 924), end: CGPoint(x: 0, y: 100),
    options: [])
g.restoreGState()

// Lens
g.saveGState(); g.setShadow(offset: CGSize(width: 0, height: -10), blur: 30, color: color(0, 0, 0, 0.6));
g.setFillColor(color(0.05, 0.05, 0.06)); g.fillEllipse(in: circle(238)); g.restoreGState()
g.setStrokeColor(color(0.62, 0.62, 0.65)); g.setLineWidth(12); g.strokeEllipse(in: circle(232))
g.setFillColor(color(0.10, 0.10, 0.11)); g.fillEllipse(in: circle(196))
g.saveGState(); g.addEllipse(in: circle(156)); g.clip()
g.drawRadialGradient(
    gradient(
        [color(0.98, 0.66, 0.42), color(0.72, 0.30, 0.40), color(0.16, 0.16, 0.38), color(0.03, 0.03, 0.08)], [0, 0.34, 0.72, 1]),
    startCenter: CGPoint(x: 530, y: 470), startRadius: 0, endCenter: middle, endRadius: 170, options: [.drawsAfterEndLocation])
g.restoreGState()
g.setFillColor(color(1, 1, 1, 0.85)); g.fillEllipse(in: circle(26, at: CGPoint(x: 446, y: 588)))
g.setFillColor(color(1, 1, 1, 0.35)); g.fillEllipse(in: circle(12, at: CGPoint(x: 492, y: 622)))

// Focus corners
g.setStrokeColor(color(0.36, 0.90, 0.48)); g.setLineWidth(30); g.setLineCap(.round); g.setLineJoin(.round)
for (x, y) in [(-1.0, -1.0), (1, -1), (1, 1), (-1, 1)] {
    let corner = CGPoint(x: 512 + x * 290, y: 512 + y * 290)
    g.move(to: CGPoint(x: corner.x - x * 110, y: corner.y)); g.addLine(to: corner);
    g.addLine(to: CGPoint(x: corner.x, y: corner.y - y * 110)); g.strokePath()
}

let full = g.makeImage()!, work = FileManager.default.temporaryDirectory.appendingPathComponent("AppIcon-\(getpid()).iconset")
try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
func save(_ pixels: Int, _ url: URL) throws {
    let c = CGContext(
        data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0, space: rgb,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.interpolationQuality = .high; c.draw(full, in: CGRect(x: 0, y: 0, width: pixels, height: pixels))
    try NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!.write(to: url)
}
for size in [16, 32, 128, 256, 512] {
    try save(size, work.appendingPathComponent("icon_\(size)x\(size).png"))
    try save(size * 2, work.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}
let tool = Process(); tool.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil");
tool.arguments = ["-c", "icns", work.path, "-o", "assets/AppIcon.icns"]
try tool.run(); tool.waitUntilExit()
try save(256, URL(fileURLWithPath: "assets/icon.png"))
try? FileManager.default.removeItem(at: work)
