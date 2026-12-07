// Renders the app icon (1024×1024 PNG) with CoreGraphics. No text in the artwork, so renaming the app
// doesn't require a new icon.
//
// Usage: swift scripts/make-icon.swift <output.png>
// scripts/make-icon.sh wraps this and produces Resources/AppIcon.icns.
import AppKit

let size: CGFloat = 1024
let out = CommandLine.arguments.dropFirst().first ?? "AppIcon-1024.png"

func color(_ hex: UInt32, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: a)
}

/// Four-point "sparkle" star centred at `c`.
func sparkle(_ c: CGPoint, radius r: CGFloat, waist: CGFloat = 0.22) -> NSBezierPath {
    let p = NSBezierPath()
    let w = r * waist
    p.move(to: CGPoint(x: c.x, y: c.y + r))
    p.curve(to: CGPoint(x: c.x + r, y: c.y), controlPoint1: CGPoint(x: c.x + w * 0.35, y: c.y + w),
            controlPoint2: CGPoint(x: c.x + w, y: c.y + w * 0.35))
    p.curve(to: CGPoint(x: c.x, y: c.y - r), controlPoint1: CGPoint(x: c.x + w, y: c.y - w * 0.35),
            controlPoint2: CGPoint(x: c.x + w * 0.35, y: c.y - w))
    p.curve(to: CGPoint(x: c.x - r, y: c.y), controlPoint1: CGPoint(x: c.x - w * 0.35, y: c.y - w),
            controlPoint2: CGPoint(x: c.x - w, y: c.y - w * 0.35))
    p.curve(to: CGPoint(x: c.x, y: c.y + r), controlPoint1: CGPoint(x: c.x - w, y: c.y + w * 0.35),
            controlPoint2: CGPoint(x: c.x - w * 0.35, y: c.y + w))
    p.close()
    return p
}

guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size),
                                 bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                 colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
      let ctx = NSGraphicsContext(bitmapImageRep: rep) else { fatalError("no bitmap context") }
NSGraphicsContext.current = ctx
let cg = ctx.cgContext

// macOS icon grid: 824×824 rounded square centred in the 1024 canvas.
let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
let tilePath = NSBezierPath(roundedRect: tile, xRadius: 185, yRadius: 185)

// Soft drop shadow under the tile.
cg.saveGState()
cg.setShadow(offset: CGSize(width: 0, height: -14), blur: 32, color: NSColor.black.withAlphaComponent(0.35).cgColor)
color(0x2A1B6E).setFill()
tilePath.fill()
cg.restoreGState()

// Background: deep indigo → violet → cyan diagonal gradient.
cg.saveGState()
tilePath.addClip()
NSGradient(colors: [color(0x1E1B4B), color(0x5B21B6), color(0x7C3AED), color(0x0EA5E9)],
           atLocations: [0, 0.38, 0.62, 1], colorSpace: .sRGB)!
    .draw(in: tile, angle: -40)
// Glow behind the glass panel.
NSGradient(colors: [color(0xC4B5FD, 0.55), color(0xC4B5FD, 0)], atLocations: [0, 1], colorSpace: .sRGB)!
    .draw(fromCenter: CGPoint(x: 560, y: 520), radius: 0, toCenter: CGPoint(x: 560, y: 520), radius: 420, options: [])
// Sheen across the top.
NSGradient(colors: [NSColor.white.withAlphaComponent(0.16), NSColor.white.withAlphaComponent(0)],
           atLocations: [0, 1], colorSpace: .sRGB)!
    .draw(in: CGRect(x: tile.minX, y: tile.midY, width: tile.width, height: tile.height / 2), angle: -90)
cg.restoreGState()

// Back panel (a second window behind the overlay, for depth).
let back = CGRect(x: 232, y: 330, width: 430, height: 380)
let backPath = NSBezierPath(roundedRect: back, xRadius: 52, yRadius: 52)
NSColor.white.withAlphaComponent(0.10).setFill()
backPath.fill()
NSColor.white.withAlphaComponent(0.28).setStroke()
backPath.lineWidth = 5
backPath.stroke()

// Front "glass" overlay panel.
let front = CGRect(x: 318, y: 232, width: 476, height: 430)
let frontPath = NSBezierPath(roundedRect: front, xRadius: 58, yRadius: 58)
cg.saveGState()
cg.setShadow(offset: CGSize(width: 0, height: -18), blur: 40, color: color(0x0B0620, 0.55).cgColor)
color(0xFFFFFF, 0.20).setFill()
frontPath.fill()
cg.restoreGState()
cg.saveGState()
frontPath.addClip()
NSGradient(colors: [NSColor.white.withAlphaComponent(0.30), NSColor.white.withAlphaComponent(0.06)],
           atLocations: [0, 1], colorSpace: .sRGB)!.draw(in: front, angle: -90)
// Header bar strip.
NSColor.white.withAlphaComponent(0.16).setFill()
CGRect(x: front.minX, y: front.maxY - 74, width: front.width, height: 74).fill()
cg.restoreGState()
NSColor.white.withAlphaComponent(0.70).setStroke()
frontPath.lineWidth = 6
frontPath.stroke()

// Traffic-light dots in the header.
for (i, hex) in [UInt32(0xFF6B6B), 0xFFD166, 0x4ADE80].enumerated() {
    color(hex, 0.95).setFill()
    NSBezierPath(ovalIn: CGRect(x: front.minX + 34 + CGFloat(i) * 40, y: front.maxY - 50, width: 26, height: 26)).fill()
}

// Chat "message" lines inside the panel.
let lines: [(CGFloat, CGFloat, CGFloat)] = [(380, 300, 0.80), (380, 220, 0.55), (380, 260, 0.55)]
for (i, l) in lines.enumerated() {
    NSColor.white.withAlphaComponent(l.2).setFill()
    NSBezierPath(roundedRect: CGRect(x: l.0, y: front.maxY - 140 - CGFloat(i) * 56, width: l.1, height: 26),
                 xRadius: 13, yRadius: 13).fill()
}
// Prompt bar at the bottom of the panel.
let bar = CGRect(x: front.minX + 36, y: front.minY + 36, width: front.width - 72, height: 62)
NSColor.white.withAlphaComponent(0.22).setFill()
NSBezierPath(roundedRect: bar, xRadius: 31, yRadius: 31).fill()
NSColor.white.withAlphaComponent(0.9).setFill()
NSBezierPath(ovalIn: CGRect(x: bar.maxX - 54, y: bar.minY + 11, width: 40, height: 40)).fill()

// Sparkles (the "AI"), glowing, overlapping the panel's top-right corner.
cg.saveGState()
cg.setShadow(offset: .zero, blur: 46, color: color(0xFDE68A, 0.95).cgColor)
NSColor.white.setFill()
sparkle(CGPoint(x: 770, y: 690), radius: 128).fill()
cg.restoreGState()
cg.saveGState()
cg.setShadow(offset: .zero, blur: 24, color: color(0xFDE68A, 0.9).cgColor)
NSColor.white.withAlphaComponent(0.95).setFill()
sparkle(CGPoint(x: 640, y: 790), radius: 52).fill()
sparkle(CGPoint(x: 860, y: 540), radius: 38).fill()
cg.restoreGState()

NSGraphicsContext.current = nil
guard let png = rep.representation(using: .png, properties: [:]) else { fatalError("PNG encoding failed") }
try png.write(to: URL(fileURLWithPath: out))
print("Wrote \(out)")
