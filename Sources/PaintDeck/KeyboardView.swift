import KeyboardKit
import SwiftUI

/// The keyboard, drawn from its own lamp positions. Paint by clicking or dragging.
struct KeyboardView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var stroking = false
    @State private var lastKey: String?

    private var moving: Bool {
        guard case .effect(let e) = model.profile.lighting else { return model.playing && !still }
        return e != .still && !still
    }

    var body: some View {
        GeometryReader { geo in
            let scale = geo.size.width / ScopeII96.width
            TimelineView(.animation(minimumInterval: 1 / 20, paused: !moving)) { time in
                Canvas { ctx, _ in draw(ctx, scale: scale, time: moving ? time.date.timeIntervalSinceReferenceDate : 0, phase: moving && model.playing ? model.phase(at: time.date) : nil) }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { touch($0.location, scale: scale) }
                .onEnded { _ in stroking = false; lastKey = nil })
            .accessibilityChildren {
                ZStack { ForEach(ScopeII96.keys) { key in
                    let r = rect(key, scale)
                    Button(describe(key)) { model.selection = [key.id]; if model.tool == .paint { model.beginStroke(); model.paint([key.id]) } }
                        .accessibilityAddTraits(model.selection.contains(key.id) ? .isSelected : [])
                        .frame(width: r.width, height: r.height)
                        .position(x: r.midX, y: r.midY)
                } }
                .frame(width: geo.size.width, height: geo.size.height)
            }
        }
        .aspectRatio(ScopeII96.width / ScopeII96.height, contentMode: .fit)
    }

    private func describe(_ key: PhysicalKey) -> String {
        key.name + (model.profile.jobs[key.id].map { ", does \($0.title)" } ?? "")
    }

    private func rect(_ k: PhysicalKey, _ s: CGFloat) -> CGRect { k.rect(s) }

    private func touch(_ point: CGPoint, scale: CGFloat) {
        guard let key = ScopeII96.keys.first(where: { rect($0, scale).contains(point) }), key.id != lastKey else { return }
        lastKey = key.id
        let shift = NSEvent.modifierFlags.contains(.shift)
        if model.tool == .paint {
            if !stroking { model.beginStroke() }
            model.selection = [key.id]
            model.paint([key.id])
        } else if shift && !stroking {
            if model.selection.contains(key.id), model.selection.count > 1 { model.selection.remove(key.id) } else { model.selection.insert(key.id) }
        } else if stroking { model.selection.insert(key.id) } else { model.selection = [key.id] }
        stroking = true
    }

    private func draw(_ ctx: GraphicsContext, scale s: CGFloat, time: Double, phase: Double?) {
        let p = model.profile
        for (i, key) in ScopeII96.keys.enumerated() {
            var lit = Preview.color(key, index: i, profile: p, time: time)
            if let phase, let motion = p.motion { lit = motion.color(key, index: i, base: lit ?? .off, phase: phase) }
            let shown = lit.map { $0 == .off ? RGB(hex: 0x303236) : $0 } ?? RGB(hex: 0x303236)
            let r = rect(key, s), shape = Path(roundedRect: r, cornerRadius: 3 * s, style: .continuous)
            ctx.fill(shape, with: .color(Color(shown)))
            if key.id == "button" { ctx.stroke(shape, with: .color(.line), lineWidth: 1) }
            let ink = shown.isLight ? Color.ground : Color.ink
            let job = p.jobs[key.id]
            var label = ctx.resolve(Text(job?.short ?? key.label).font(.system(size: 4.7 * s, weight: .semibold)).foregroundColor(ink))
            let size = label.measure(in: CGSize(width: 1000, height: 1000)), room = r.width - 3 * s
            if size.width > room { label = ctx.resolve(Text(job?.short ?? key.label).font(.system(size: 4.7 * s * room / size.width, weight: .semibold)).foregroundColor(ink)) }
            ctx.draw(label, at: CGPoint(x: r.midX, y: r.midY))
            if job != nil {
                let bar = CGRect(x: r.midX - 4 * s, y: r.maxY - 3.2 * s, width: 8 * s, height: 1 * s)
                ctx.fill(Path(roundedRect: bar, cornerRadius: 0.5 * s), with: .color(ink))
            }
            if model.selection.contains(key.id) {
                ctx.stroke(Path(roundedRect: r.insetBy(dx: 0.9 * s, dy: 0.9 * s), cornerRadius: 2.2 * s, style: .continuous), with: .color(.ground), lineWidth: 0.7 * s)
                ctx.stroke(Path(roundedRect: r.insetBy(dx: 0.1 * s, dy: 0.1 * s), cornerRadius: 3 * s, style: .continuous), with: .color(.white), lineWidth: 1 * s)
            }
        }
        let wheel = CGRect(x: 356.5 * s, y: 4.4 * s, width: 12.6 * s, height: 17.4 * s)
        ctx.fill(Path(roundedRect: wheel, cornerRadius: 3 * s), with: .color(Color(hex: 0x303236)))
        for n in 1..<9 {
            let y = wheel.minY + wheel.height * CGFloat(n) / 9
            ctx.fill(Path(CGRect(x: wheel.minX + 1.5 * s, y: y, width: wheel.width - 3 * s, height: 0.6 * s)), with: .color(Color(hex: 0x6A6C70)))
        }
    }
}

extension PhysicalKey {
    func rect(_ s: CGFloat) -> CGRect {
        let gap = 0.7, p = ScopeII96.pitch
        return CGRect(x: (x - w * p / 2 + gap) * s, y: (y - h * p / 2 + gap) * s, width: (w * p - 2 * gap) * s, height: (h * p - 2 * gap) * s)
    }
}

/// An on-screen impression of each built-in effect. The keyboard runs the real one.
enum Preview {
    static func color(_ k: PhysicalKey, index i: Int, profile p: Profile, time t: Double) -> RGB? {
        guard let lighting = p.lighting else { return nil }
        guard case .effect(let e) = lighting else { return p.colors[k.id] ?? .off }
        let c = p.effectColor
        func hue(_ h: Double) -> RGB { RGB(Color(hue: h - h.rounded(.down), saturation: 0.85, brightness: 1)) }
        func pulse(_ v: Double) -> RGB? { v > 0.08 ? c.dimmed(Int(min(1, v) * 100)) : nil }
        func twinkle(_ rate: Double) -> Double { let f = (t * rate + Double(i * 7919 % 101) / 101).truncatingRemainder(dividingBy: 1); return max(0, 1 - f * 3) }
        switch e {
        case .still, .current: return c
        case .breathing: return pulse(0.55 + 0.45 * sin(t * 1.6 + 1.5))
        case .colorCycle: return hue(t / 8)
        case .wave, .quicksand: return hue(k.x / 420 - t / 5)
        case .ripple: let d = hypot(k.x - 151, k.y - 75); return hue(d / 300 - t / 3)
        case .reactive: return k.id == "Space" ? c : nil
        case .starryNight: return pulse(twinkle(0.35))
        case .rain: let f = (t * 0.7 + Double(Int(k.x / 19) * 37 % 23) / 23 - k.y / 180); return pulse(1 - 3 * (f - f.rounded(.down)))
        }
    }
}
