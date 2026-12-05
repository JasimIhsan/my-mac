// Draws the My Mac app icon and writes every size the asset catalog needs.
// Usage: swift scripts/make-icon.swift MyMac/Assets.xcassets/AppIcon.appiconset
import AppKit

let outDir = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "AppIcon.appiconset")
try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

/// The 1024×1024 master, drawn in a flipped-free CoreGraphics context (origin bottom-left).
func drawIcon(in ctx: CGContext) {
    let canvas: CGFloat = 1024
    // macOS icon grid: the body is 824 wide with a 100 px margin.
    let body = CGRect(x: 100, y: 100, width: 824, height: 824)
    let shape = NSBezierPath(roundedRect: body, xRadius: 185, yRadius: 185)

    // Soft shadow under the body.
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: NSColor.black.withAlphaComponent(0.35).cgColor)
    color(0x2347C9).setFill()
    shape.fill()
    ctx.restoreGState()

    // Body gradient, top-left bright blue to bottom-right indigo.
    ctx.saveGState()
    shape.addClip()
    let gradient = NSGradient(colors: [color(0x5B9BFF), color(0x3466F0), color(0x2B2FB8)],
                              atLocations: [0, 0.5, 1], colorSpace: .sRGB)!
    gradient.draw(in: body, angle: -60)
    // Gentle highlight across the top.
    let shine = NSGradient(colors: [NSColor.white.withAlphaComponent(0.22), NSColor.white.withAlphaComponent(0)])!
    shine.draw(in: CGRect(x: body.minX, y: body.midY, width: body.width, height: body.height / 2), angle: -90)
    ctx.restoreGState()

    // Storage ring: used space in colours, free space faint.
    let center = CGPoint(x: canvas / 2, y: canvas / 2 - 6)
    let radius: CGFloat = 228
    let thickness: CGFloat = 96
    let segments: [(fraction: CGFloat, color: NSColor)] = [
        (0.40, NSColor.white),
        (0.20, color(0x5EF0CF)),
        (0.13, color(0xFFC94D)),
        (0.09, color(0xFF7FA4)),
        (0.18, NSColor.white.withAlphaComponent(0.22)),
    ]
    let gap: CGFloat = 0.035   // radians between segments
    var angle = CGFloat.pi / 2  // start at 12 o'clock, go clockwise
    ctx.setLineWidth(thickness)
    ctx.setLineCap(.butt)
    for segment in segments {
        let sweep = segment.fraction * 2 * .pi
        ctx.setStrokeColor(segment.color.cgColor)
        ctx.addArc(center: center, radius: radius, startAngle: angle - gap / 2,
                   endAngle: angle - sweep + gap / 2, clockwise: true)
        ctx.strokePath()
        angle -= sweep
    }

    // Sparkles in the middle: "cleaned".
    func sparkle(at p: CGPoint, size s: CGFloat) {
        let path = CGMutablePath()
        let k: CGFloat = 0.18   // waist of the star
        path.move(to: CGPoint(x: p.x, y: p.y + s))
        path.addQuadCurve(to: CGPoint(x: p.x + s, y: p.y), control: CGPoint(x: p.x + s * k, y: p.y + s * k))
        path.addQuadCurve(to: CGPoint(x: p.x, y: p.y - s), control: CGPoint(x: p.x + s * k, y: p.y - s * k))
        path.addQuadCurve(to: CGPoint(x: p.x - s, y: p.y), control: CGPoint(x: p.x - s * k, y: p.y - s * k))
        path.addQuadCurve(to: CGPoint(x: p.x, y: p.y + s), control: CGPoint(x: p.x - s * k, y: p.y + s * k))
        ctx.addPath(path)
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.fillPath()
    }
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -4), blur: 12, color: NSColor.black.withAlphaComponent(0.25).cgColor)
    sparkle(at: CGPoint(x: center.x - 14, y: center.y - 10), size: 92)
    sparkle(at: CGPoint(x: center.x + 70, y: center.y + 72), size: 38)
    ctx.restoreGState()
}

func render(pixels: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    let gc = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = gc
    gc.imageInterpolation = .high
    let ctx = gc.cgContext
    ctx.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
    drawIcon(in: ctx)
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

var images: [[String: String]] = []
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
        try render(pixels: points * scale).write(to: outDir.appendingPathComponent(name))
        images.append(["idiom": "mac", "size": "\(points)x\(points)", "scale": "\(scale)x", "filename": name])
    }
}
let contents: [String: Any] = ["images": images, "info": ["author": "xcode", "version": 1]]
let json = try JSONSerialization.data(withJSONObject: contents, options: [.prettyPrinted, .sortedKeys])
try json.write(to: outDir.appendingPathComponent("Contents.json"))
print("Wrote \(images.count) icons to \(outDir.path)")
