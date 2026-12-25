// Draws the TouchIsland app icon and writes AppIcon.icns next to this file.
// Run it only after changing the drawing: swift make-icon.swift
import AppKit

func draw(pixels: Int) -> Data {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    let context = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = context
    let unit = CGFloat(pixels) / 1024        // everything below is on a 1024-point grid
    context.cgContext.scaleBy(x: unit, y: unit)

    // Dark rounded square, with the margin macOS icons normally have.
    let square = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824),
                              xRadius: 185, yRadius: 185)
    NSGradient(starting: NSColor(srgbRed: 0.17, green: 0.18, blue: 0.23, alpha: 1),
               ending: NSColor(srgbRed: 0.04, green: 0.04, blue: 0.07, alpha: 1))!
        .draw(in: square, angle: -90)

    // Glowing pill. Shadow sizes ignore the scale, so they are multiplied by hand.
    let island = NSBezierPath(roundedRect: NSRect(x: 232, y: 412, width: 560, height: 200),
                              xRadius: 100, yRadius: 100)
    let glow = NSColor(srgbRed: 0.25, green: 0.85, blue: 0.80, alpha: 1)
    square.addClip()
    for radius in [170, 70] as [CGFloat] {
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = glow
        shadow.shadowBlurRadius = radius * unit
        shadow.set()
        glow.setFill()
        island.fill()
        NSGraphicsContext.restoreGraphicsState()
    }
    NSColor(srgbRed: 0.02, green: 0.03, blue: 0.05, alpha: 1).setFill()
    island.fill()
    glow.setStroke()
    island.lineWidth = 22
    island.stroke()

    // A small light at one end, like something live on the island.
    glow.setFill()
    NSBezierPath(ovalIn: NSRect(x: 296, y: 476, width: 72, height: 72)).fill()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
let iconset = FileManager.default.temporaryDirectory
    .appendingPathComponent("TouchIsland-\(UUID().uuidString).iconset")
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: iconset) }

for size in [16, 32, 128, 256, 512] {
    try draw(pixels: size).write(to: iconset.appendingPathComponent("icon_\(size)x\(size).png"))
    try draw(pixels: size * 2)
        .write(to: iconset.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}

let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", iconset.path, "-o",
                      folder.appendingPathComponent("AppIcon.icns").path]
try iconutil.run()
iconutil.waitUntilExit()
print(iconutil.terminationStatus == 0 ? "Wrote AppIcon.icns" : "iconutil failed")
