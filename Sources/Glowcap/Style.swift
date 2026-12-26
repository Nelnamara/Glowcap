import KeyboardKit
import SwiftUI

extension Color {
    init(_ c: RGB) { self.init(.sRGB, red: Double(c.r) / 255, green: Double(c.g) / 255, blue: Double(c.b) / 255) }
    init(hex: UInt32) { self.init(RGB(hex: hex)) }
    static let ground = Color(hex: 0x17181A), panel = Color(hex: 0x26282B), line = Color(hex: 0x55575B)
    static let ink = Color(hex: 0xF3F3F1), soft = Color(hex: 0xC9CAC6), signal = Color(hex: 0xFF8A1F)
}

extension RGB {
    var isLight: Bool { Double(r) * 0.299 + Double(g) * 0.587 + Double(b) * 0.114 > 140 }
    init(_ color: Color) {
        let c = NSColor(color).usingColorSpace(.sRGB) ?? .white
        self.init(UInt8((c.redComponent * 255).rounded()), UInt8((c.greenComponent * 255).rounded()), UInt8((c.blueComponent * 255).rounded()))
    }
}

struct Chip: ButtonStyle {
    var on = false
    var bordered = true
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .lineLimit(1)
            .padding(.horizontal, 13).frame(height: 32)
            .foregroundStyle(on ? Color.ground : Color.ink)
            .background(on ? Color.ink : .clear, in: Capsule())
            .overlay { if bordered { Capsule().strokeBorder(on ? Color.ink : Color.line) } }
            .contentShape(Capsule())
            .opacity(!enabled ? 0.45 : configuration.isPressed ? 0.7 : 1)
    }
}

/// Lays children out left to right and wraps, like words.
struct Flow: Layout {
    var gap: CGFloat = 6
    private func rows(_ width: CGFloat, _ views: Subviews) -> [(y: CGFloat, items: [(Int, CGFloat, CGSize)])] {
        var out: [(y: CGFloat, items: [(Int, CGFloat, CGSize)])] = [], x: CGFloat = 0, y: CGFloat = 0, tall: CGFloat = 0
        var row: [(Int, CGFloat, CGSize)] = []
        for (i, v) in views.enumerated() {
            let s = v.sizeThatFits(.unspecified)
            if x > 0, x + s.width > width { out.append((y, row)); row = []; y += tall + gap; x = 0; tall = 0 }
            row.append((i, x, s)); x += s.width + gap; tall = max(tall, s.height)
        }
        if !row.isEmpty { out.append((y, row)) }
        return out
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let w = proposal.width ?? 400, r = rows(w, subviews)
        guard let last = r.last else { return .zero }
        return CGSize(width: w, height: last.y + (last.items.map(\.2.height).max() ?? 0))
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for r in rows(bounds.width, subviews) {
            for (i, x, s) in r.items { subviews[i].place(at: CGPoint(x: bounds.minX + x, y: bounds.minY + r.y), proposal: ProposedViewSize(s)) }
        }
    }
}

struct Panel<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 13) { content }
            .padding(18)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color.panel, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}
