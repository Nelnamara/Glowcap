import Foundation
import KeyboardKit

/// Makes a set of painted colors move. Glowcap draws every frame itself, so it runs only while the app does.
struct Motion: Codable, Equatable {
    enum Kind: String, Codable, CaseIterable {
        case breathe, wave, twinkle, fade, layers
        var title: String {
            switch self { case .breathe: "Breathe"; case .wave: "Wave"; case .twinkle: "Twinkle"; case .fade: "Fade"; case .layers: "Imported" }
        }
    }
    static let speeds = 0.25...3.0

    var kind: Kind
    var speed = 1.0
    /// The other end of a fade. For layers, the colors they came with, so a key painted since then can be told apart.
    var other: [String: RGB]?
    var otherName: String?
    var layers: [Layer]?

    var title: String { kind == .fade ? "Fade to \(otherName ?? "another theme")" : kind.title }

    /// The key's color at `phase`, which counts seconds at normal speed.
    func color(_ key: PhysicalKey, index: Int, base: RGB, phase: Double) -> RGB {
        func swing(_ turns: Double) -> Double { 0.5 - 0.5 * cos(2 * .pi * turns) }
        switch kind {
        case .breathe: return base.scaled(0.12 + 0.88 * swing(phase / 4))
        case .wave: return base.scaled(0.15 + 0.85 * pow(swing(key.x / 260 - phase / 2.5), 1.5))
        case .twinkle:
            // Every key sparkles at its own moment, at a slightly different pace.
            let own = Double(index * 7919 % 101) / 101, turn = phase * (0.22 + 0.16 * own) + own * 7
            let f = turn - turn.rounded(.down)
            return base.scaled(0.2 + 0.8 * (f < 0.4 ? swing(f / 0.4) : 0))
        case .fade: return base.mixed(with: other?[key.id] ?? .off, swing(phase / 8))
        case .layers: return base == other?[key.id] ?? .off ? layers?.color(key, index: index, phase: phase) ?? base : base
        }
    }

    func frame(_ colors: [String: RGB], on board: Board = .scopeII96, phase: Double) -> [String: RGB] {
        var out: [String: RGB] = [:]
        for (i, k) in board.canvas.enumerated() { out[k.id] = color(k, index: i, base: colors[k.id] ?? .off, phase: phase) }
        return out
    }
}

extension RGB {
    func scaled(_ f: Double) -> RGB { mixed(with: .off, 1 - f) }
    func mixed(with o: RGB, _ f: Double) -> RGB {
        let f = min(1, max(0, f))
        func mix(_ a: UInt8, _ b: UInt8) -> UInt8 { UInt8((Double(a) + (Double(b) - Double(a)) * f).rounded()) }
        return RGB(mix(r, o.r), mix(g, o.g), mix(b, o.b))
    }
}
