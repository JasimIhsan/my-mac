// Draws the background of the My Mac installer window (640 × 400 points).
//   swift scripts/dmg/background.swift <output folder>
// Writes background.png and background@2x.png; build-release.sh combines them into one TIFF.
import AppKit

let width: CGFloat = 640, height: CGFloat = 400
// Icon centres, in Finder's coordinates (origin top left). Keep in step with layout.applescript.
let appCentre = CGPoint(x: 170, y: 200), applicationsCentre = CGPoint(x: 470, y: 200)

func draw(scale: CGFloat) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(width * scale), pixelsHigh: Int(height * scale),
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: width, height: height)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext
    // Flip so y runs downwards, like Finder.
    ctx.translateBy(x: 0, y: height); ctx.scaleBy(x: 1, y: -1)

    // Soft light background with a cool glow, so Finder's icon labels stay readable.
    NSGradient(colors: [NSColor(srgbRed: 0.97, green: 0.98, blue: 1.0, alpha: 1),
                        NSColor(srgbRed: 0.90, green: 0.93, blue: 0.99, alpha: 1)])!
        .draw(in: NSRect(x: 0, y: 0, width: width, height: height), angle: 90)
    for (centre, colour) in [(CGPoint(x: 90, y: 60), NSColor(srgbRed: 0.45, green: 0.55, blue: 1, alpha: 0.18)),
                             (CGPoint(x: 580, y: 380), NSColor(srgbRed: 0.75, green: 0.45, blue: 1, alpha: 0.14))] {
        NSGradient(colors: [colour, colour.withAlphaComponent(0)])!
            .draw(fromCenter: centre, radius: 0, toCenter: centre, radius: 300, options: [])
    }

    // Drop zones: a soft card under each icon.
    for centre in [appCentre, applicationsCentre] {
        let card = NSBezierPath(roundedRect: NSRect(x: centre.x - 92, y: centre.y - 92, width: 184, height: 196),
                                xRadius: 28, yRadius: 28)
        NSColor.white.withAlphaComponent(0.65).setFill(); card.fill()
        NSColor(srgbRed: 0.35, green: 0.45, blue: 0.85, alpha: 0.12).setStroke(); card.lineWidth = 1; card.stroke()
    }

    // Arrow from the app to Applications.
    let start = appCentre.x + 108, end = applicationsCentre.x - 108, y = appCentre.y - 4
    let shaft = NSBezierPath()
    shaft.move(to: CGPoint(x: start, y: y)); shaft.line(to: CGPoint(x: end - 10, y: y))
    shaft.lineWidth = 4; shaft.lineCapStyle = .round
    let dash: [CGFloat] = [2, 10]; shaft.setLineDash(dash, count: 2, phase: 0)
    let blue = NSColor(srgbRed: 0.27, green: 0.42, blue: 0.98, alpha: 1)
    blue.withAlphaComponent(0.55).setStroke(); shaft.stroke()
    let head = NSBezierPath()
    head.move(to: CGPoint(x: end - 14, y: y - 11)); head.line(to: CGPoint(x: end, y: y)); head.line(to: CGPoint(x: end - 14, y: y + 11))
    head.lineWidth = 4; head.lineCapStyle = .round; head.lineJoinStyle = .round
    blue.setStroke(); head.stroke()

    // Text: drawn with a flipped context so AppKit lays it out the right way up.
    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
    func text(_ string: String, size: CGFloat, weight: NSFont.Weight, colour: NSColor, y: CGFloat) {
        let style = NSMutableParagraphStyle(); style.alignment = .center
        NSAttributedString(string: string, attributes: [.font: NSFont.systemFont(ofSize: size, weight: weight),
                                                        .foregroundColor: colour, .paragraphStyle: style, .kern: -0.2])
            .draw(in: NSRect(x: 0, y: y, width: width, height: size * 1.5))
    }
    text("Install My Mac", size: 24, weight: .bold, colour: NSColor(srgbRed: 0.08, green: 0.10, blue: 0.20, alpha: 1), y: 34)
    text("Drag the app onto the Applications folder", size: 13, weight: .regular,
         colour: NSColor(srgbRed: 0.30, green: 0.34, blue: 0.45, alpha: 1), y: 70)
    text("Your settings are kept when you update", size: 11, weight: .medium,
         colour: NSColor(srgbRed: 0.40, green: 0.44, blue: 0.56, alpha: 0.9), y: 352)
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let folder = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? ".")
for (scale, name) in [(1, "background.png"), (2, "background@2x.png")] as [(CGFloat, String)] {
    try! draw(scale: scale).representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent(name))
}
