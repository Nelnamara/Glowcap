import AppKit

extension NSImage {
    /// The app icon's keycap mushroom in one color. macOS makes it light or dark to suit the menu bar.
    static let menuBarMushroom: NSImage = {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
            guard let g = NSGraphicsContext.current?.cgContext else { return false }
            func rounded(_ pts: [CGPoint], _ r: CGFloat) -> CGPath {
                let p = CGMutablePath(), last = pts[pts.count - 1]
                p.move(to: CGPoint(x: (pts[0].x + last.x) / 2, y: (pts[0].y + last.y) / 2))
                for i in pts.indices { p.addArc(tangent1End: pts[i], tangent2End: pts[(i + 1) % pts.count], radius: r) }
                p.closeSubpath(); return p
            }
            g.addPath(rounded([CGPoint(x: 4.3, y: 1.5), CGPoint(x: 13.7, y: 1.5), CGPoint(x: 17.2, y: 11), CGPoint(x: 0.8, y: 11)], 2))
            g.addPath(rounded([CGPoint(x: 7, y: 12), CGPoint(x: 11, y: 12), CGPoint(x: 12, y: 17), CGPoint(x: 6, y: 17)], 1.1))
            g.fillPath()
            // The spots are holes, so the menu bar shows through.
            g.setBlendMode(.clear)
            for (x, y, r) in [(5.4, 7.6, 1.25), (9, 5, 1.25), (12.6, 7.6, 1.25)] { g.fillEllipse(in: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)) }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Glowcap"
        return image
    }()
}
