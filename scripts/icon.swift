// Draws the app icon: a glowing mushroom whose cap is a keycap, in Moonglade's violet and gold. Usage: swift icon.swift out.png
import AppKit

typealias Stop = (color: UInt32, alpha: Double, at: Double)
let space = CGColorSpace(name: CGColorSpace.sRGB)!
let light: UInt32 = 0xD9BDFF, violet: UInt32 = 0x9A5BFF, deep: UInt32 = 0x4A1CB8, halo: UInt32 = 0x9650FF
let gold: UInt32 = 0xFFB836, paleGold: UInt32 = 0xFFE9B0, spot: UInt32 = 0xFFD98A

let g = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
g.translateBy(x: 0, y: 1024); g.scaleBy(x: 1, y: -1)

func color(_ h: UInt32, _ a: Double = 1) -> CGColor {
    CGColor(colorSpace: space, components: [Double(h >> 16 & 255) / 255, Double(h >> 8 & 255) / 255, Double(h & 255) / 255, a])!
}
func gradient(_ s: [Stop]) -> CGGradient { CGGradient(colorsSpace: space, colors: s.map { color($0.color, $0.alpha) } as CFArray, locations: s.map { CGFloat($0.at) })! }
func saved(_ draw: () -> Void) { g.saveGState(); draw(); g.restoreGState() }
func shade(_ p: CGPath, _ s: [Stop], from a: CGPoint, to b: CGPoint) {
    saved { g.addPath(p); g.clip(); g.drawLinearGradient(gradient(s), start: a, end: b, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]) }
}
func shine(_ p: CGPath, _ s: [Stop], at c: CGPoint, radius: CGFloat, squash: CGFloat = 1) {
    saved { g.addPath(p); g.clip(); g.translateBy(x: c.x, y: c.y); g.scaleBy(x: 1, y: squash)
        g.drawRadialGradient(gradient(s), startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: radius, options: []) }
}
func glow(_ p: CGPath, _ c: CGColor, _ blur: CGFloat, fill: CGColor, drop: CGFloat = 0) {
    saved { g.setShadow(offset: CGSize(width: 0, height: -drop), blur: blur, color: c); g.addPath(p); g.setFillColor(fill); g.fillPath() }
}
func outline(_ p: CGPath, _ c: CGColor, _ width: CGFloat) { saved { g.addPath(p); g.setStrokeColor(c); g.setLineWidth(width); g.strokePath() } }
func rounded(_ pts: [CGPoint], _ r: CGFloat) -> CGPath {
    let p = CGMutablePath(), last = pts[pts.count - 1]
    p.move(to: CGPoint(x: (pts[0].x + last.x) / 2, y: (pts[0].y + last.y) / 2))
    for i in pts.indices { p.addArc(tangent1End: pts[i], tangent2End: pts[(i + 1) % pts.count], radius: r) }
    p.closeSubpath(); return p
}
/// Measured from the middle of the cap's lower edge.
func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: 512 + x, y: 612 + y) }

// The night behind it
let tile = CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 186, cornerHeight: 186, transform: nil)
glow(tile, color(0, 0.35), 24, fill: color(0x0A0818), drop: 10)
shade(tile, [(0x241A52, 1, 0), (0x0A0818, 1, 1)], from: CGPoint(x: 0, y: 100), to: CGPoint(x: 0, y: 924))
shine(tile, [(halo, 0.55, 0), (halo, 0.16, 0.55), (halo, 0, 1)], at: at(0, -120), radius: 560)

// Stem
let stem = CGMutablePath()
stem.move(to: at(-68, -30))
stem.addCurve(to: at(-106.25, 191.5), control1: at(-61.2, 88.8), control2: at(-106.25, 123.5))
stem.addCurve(to: at(106.25, 191.5), control1: at(-102, 255.25), control2: at(102, 255.25))
stem.addCurve(to: at(68, -30), control1: at(106.25, 123.5), control2: at(61.2, 88.8))
stem.closeSubpath()
shade(stem, [(0xCFC3E8, 1, 0), (0xFFF8EC, 1, 0.38), (0xA99BD0, 1, 1)], from: at(-102, 0), to: at(102, 0))
shade(stem, [(gold, 0.75, 0), (gold, 0.12, 0.5), (0x1A1240, 0.35, 1)], from: at(0, -30), to: at(0, 234))
glow(CGPath(ellipseIn: CGRect(x: 250, y: 568, width: 524, height: 78), transform: nil), color(gold, 0.9), 60, fill: color(paleGold))

// Keycap: the sides, the spots, then the top
let cap = rounded([at(-222, -345), at(222, -345), at(312, 6), at(-312, 6)], 66)
glow(cap, color(halo, 0.8), 70, fill: color(violet))
shade(cap, [(violet, 1, 0), (violet, 0.96, 0.3), (deep, 0.55, 0.75), (deep, 1, 1)], from: at(0, -240), to: at(0, 20))
shade(cap, [(0, 0.22, 0), (0, 0, 0.22), (0, 0, 0.78), (0, 0.22, 1)], from: at(-300, 0), to: at(300, 0))
saved {
    g.addPath(cap); g.clip()
    for (x, y, r) in [(-150, -78, 40), (6, -92, 34), (166, -66, 44), (-62, -18, 24), (92, -14, 20)] as [(CGFloat, CGFloat, CGFloat)] {
        let o = at(x - r, y - r * 0.86)
        glow(CGPath(ellipseIn: CGRect(x: o.x, y: o.y, width: 2 * r, height: 1.72 * r), transform: nil), color(spot, 0.7), 26, fill: color(spot, 0.97))
    }
}
let top = rounded([at(-196, -352), at(196, -352), at(232, -176), at(-232, -176)], 54)
shade(top, [(light, 1, 0), (violet, 1, 1)], from: at(0, -350), to: at(0, -170))
shine(top, [(deep, 0.35, 0), (deep, 0, 1)], at: at(0, -250), radius: 210, squash: 0.5)
outline(top, color(0xFFFFFF, 0.38), 5)
saved { g.addPath(tile); g.clip(); outline(tile, color(0xFFFFFF, 0.13), 6) }

try NSBitmapImageRep(cgImage: g.makeImage()!).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
