// Draws the Archipelago app icon and writes Resources/AppIcon.icns.
// Run it only after changing the drawing: swift Scripts/make-icon.swift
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

    func color(_ hex: Int, _ alpha: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255,
                blue: CGFloat(hex & 255) / 255, alpha: alpha)
    }
    func pill(_ middle: NSPoint, _ width: CGFloat, _ height: CGFloat) -> NSBezierPath {
        NSBezierPath(roundedRect: NSRect(x: middle.x - width / 2, y: middle.y - height / 2, width: width, height: height),
                     xRadius: height / 2, yRadius: height / 2)
    }

    // Deep water, with the margin macOS icons normally have.
    let square = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824),
                              xRadius: 185, yRadius: 185)
    NSGradient(starting: color(0x1457C8), ending: color(0x050F38))!.draw(in: square, angle: -90)
    square.addClip()

    // An archipelago from above: three islands, and the water getting shallower towards them.
    let islands = [(NSPoint(x: 604, y: 694), 316.0, 124.0), (NSPoint(x: 432, y: 508), 432.0, 156.0),
                   (NSPoint(x: 650, y: 322), 260.0, 108.0)]
    for step in stride(from: 4, through: 1, by: -1) {
        let reach = CGFloat(step) * 40
        let shallows = NSBezierPath()
        for (middle, width, height) in islands { shallows.append(pill(middle, width + reach * 2, height + reach * 2)) }
        color(0x2FD0F5, 0.15).setFill()
        shallows.fill()
    }
    for (middle, width, height) in islands {
        let island = pill(middle, width, height)
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()          // its size ignores the scale, so multiply by hand
        shadow.shadowColor = color(0x021033, 0.55)
        shadow.shadowBlurRadius = 36 * unit
        shadow.shadowOffset = NSSize(width: 0, height: -10 * unit)
        shadow.set()
        NSColor.white.setFill()
        island.fill()
        NSGraphicsContext.restoreGraphicsState()
        NSGradient(starting: .white, ending: color(0xD3F0FF))!.draw(in: island, angle: -90)
    }

    // Something is live on the biggest one.
    color(0xFF5A4F).setFill()
    NSBezierPath(ovalIn: NSRect(x: 262, y: 470, width: 76, height: 76)).fill()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .deletingLastPathComponent().appendingPathComponent("Resources")
let iconset = FileManager.default.temporaryDirectory
    .appendingPathComponent("Archipelago-\(UUID().uuidString).iconset")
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
