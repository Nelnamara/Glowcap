// Draws the app icon: four lit keycaps on a dark tile. Usage: swift icon.swift out.png
import AppKit
let size = 1024.0
let image = NSImage(size: NSSize(width: size, height: size), flipped: true) { _ in
    NSColor(srgbRed: 0.09, green: 0.094, blue: 0.10, alpha: 1).setFill()
    NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 186, yRadius: 186).fill()
    func cap(_ x: Double, _ y: Double, _ c: (Double, Double, Double)) {
        NSColor(srgbRed: c.0, green: c.1, blue: c.2, alpha: 1).setFill()
        NSBezierPath(roundedRect: NSRect(x: x, y: y, width: 196, height: 196), xRadius: 44, yRadius: 44).fill()
    }
    cap(414, 296, (1, 0.54, 0.12))
    cap(196, 514, (0.17, 0.78, 0.84)); cap(414, 514, (0.95, 0.95, 0.945)); cap(632, 514, (0.18, 0.48, 1))
    return true
}
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1024, pixelsHigh: 1024, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
image.draw(in: NSRect(x: 0, y: 0, width: 1024, height: 1024))
try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
