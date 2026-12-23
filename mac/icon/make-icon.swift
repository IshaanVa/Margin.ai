// Draws the Margin Anywhere app icon and writes AppIcon.icns next to this file.
// Run: swift mac/icon/make-icon.swift  (needs iconutil, which ships with macOS)
import AppKit

func color(_ rgb: Int, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat(rgb >> 8 & 255) / 255,
            blue: CGFloat(rgb & 255) / 255, alpha: alpha)
}

// One 1024-point master, drawn on Apple's macOS grid: an 824-point body with room for its shadow.
func draw(_ side: CGFloat) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(side), pixelsHigh: Int(side),
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: side, height: side)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = side / 1024
    let body = CGRect(x: 100 * s, y: 112 * s, width: 824 * s, height: 824 * s)
    let shape = NSBezierPath(roundedRect: body, xRadius: 185 * s, yRadius: 185 * s)

    // Soft drop shadow under the body.
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor(white: 0, alpha: 0.28)
    shadow.shadowOffset = NSSize(width: 0, height: -10 * s)
    shadow.shadowBlurRadius = 22 * s
    shadow.set()
    color(0x7a1f3d).setFill()
    shape.fill()
    NSGraphicsContext.restoreGraphicsState()

    // Brand gradient: wine to rose to apricot, as on the selection bubble.
    NSGraphicsContext.saveGraphicsState()
    shape.addClip()
    NSGradient(colorsAndLocations: (color(0x6e1a37), 0), (color(0xc45878), 0.52), (color(0xf0a35e), 1))?
        .draw(in: body, angle: 62)
    // A gentle top sheen so the tile reads as glass, light enough for dark and light docks.
    NSGradient(colorsAndLocations: (NSColor(white: 1, alpha: 0.18), 0), (NSColor(white: 1, alpha: 0.04), 0.45),
               (NSColor(white: 1, alpha: 0), 0.62))?.draw(in: body, angle: -90)
    // Faint inner glow at the bottom edge.
    NSGradient(colorsAndLocations: (NSColor(white: 1, alpha: 0), 0.8), (NSColor(white: 1, alpha: 0.12), 1))?
        .draw(in: body, angle: -90 + 180)
    NSGraphicsContext.restoreGraphicsState()

    // The margin mark: a page rule and a shorter note beside it.
    let bars = [CGRect(x: 386, y: 308, width: 118, height: 432), CGRect(x: 578, y: 272, width: 60, height: 316)]
    NSGraphicsContext.saveGraphicsState()
    let lift = NSShadow()
    lift.shadowColor = color(0x4a0f24, 0.45)
    lift.shadowOffset = NSSize(width: 0, height: -8 * s)
    lift.shadowBlurRadius = 26 * s
    lift.set()
    for bar in bars {
        let r = CGRect(x: bar.minX * s, y: bar.minY * s, width: bar.width * s, height: bar.height * s)
        let path = NSBezierPath(roundedRect: r, xRadius: r.width / 2, yRadius: r.width / 2)
        NSColor.white.setFill()
        path.fill()
    }
    NSGraphicsContext.restoreGraphicsState()
    for bar in bars {
        let r = CGRect(x: bar.minX * s, y: bar.minY * s, width: bar.width * s, height: bar.height * s)
        let path = NSBezierPath(roundedRect: r, xRadius: r.width / 2, yRadius: r.width / 2)
        NSGraphicsContext.saveGraphicsState()
        path.addClip()
        NSGradient(colors: [NSColor(white: 1, alpha: 1), color(0xffe9ef)])?.draw(in: r, angle: -90)
        NSGraphicsContext.restoreGraphicsState()
    }

    // Hairline rim keeps the edge crisp on light backgrounds.
    color(0xffffff, 0.22).setStroke()
    let rim = NSBezierPath(roundedRect: body.insetBy(dx: 1.5 * s, dy: 1.5 * s), xRadius: 183.5 * s, yRadius: 183.5 * s)
    rim.lineWidth = 3 * s
    rim.stroke()
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let here = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
let set = FileManager.default.temporaryDirectory.appendingPathComponent("AppIcon.iconset")
try? FileManager.default.removeItem(at: set)
try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = scale == 1 ? "icon_\(base)x\(base).png" : "icon_\(base)x\(base)@2x.png"
        try draw(CGFloat(base * scale)).representation(using: .png, properties: [:])!
            .write(to: set.appendingPathComponent(name))
    }
}
let task = Process()
task.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
task.arguments = ["-c", "icns", set.path, "-o", here.appendingPathComponent("AppIcon.icns").path]
try task.run()
task.waitUntilExit()
try? FileManager.default.removeItem(at: set)
guard task.terminationStatus == 0 else {
    FileHandle.standardError.write(Data("iconutil failed\n".utf8))
    exit(1)
}
print("Wrote AppIcon.icns")
