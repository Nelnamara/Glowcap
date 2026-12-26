import Foundation
import KeyboardKit

/// One layer of an imported theme. Layers are stacked with the first on top.
struct Layer: Codable, Equatable {
    enum Kind: String, Codable { case still, cycle, wave, wheel, sparkle }
    /// A color along the layer's run, from 0 to 1. Alpha 0 lets the layers below show.
    struct Stop: Codable, Equatable {
        var at: Double, color: RGB, alpha = 1.0
    }

    var kind: Kind
    /// nil means every key.
    var keys: Set<String>?
    var stops: [Stop]
    /// cycle, wheel, sparkle: how long one round takes.
    var seconds = 4.0
    /// wave: the direction it travels, clockwise from up. Lengths are millimetres on the keyboard.
    var angle = 90.0, travel = 0.0, length = 100.0, gap = 100.0
    /// wave: starts in the middle and goes both ways. wheel: turns the other way.
    var both = false, reversed = false
    /// sparkle: every sparkle gets its own color.
    var random = false

    static let rainbow = [0xFF0000, 0xFFFF00, 0x00FF00, 0x00FFFF, 0x0000FF, 0xFF00FF, 0xFF0000].enumerated()
        .map { Stop(at: Double($0.offset) / 6, color: RGB(hex: UInt32($0.element))) }

    /// How far a wave has to go to cross the keyboard in this direction.
    static func span(_ angle: Double) -> Double {
        let a = angle * .pi / 180
        return abs(sin(a)) * ScopeII96.width + abs(cos(a)) * ScopeII96.height
    }

    /// Red, green, blue already multiplied by the alpha in the last place.
    typealias Light = SIMD4<Double>

    private func light(_ f: Double) -> Light {
        func at(_ s: Stop) -> Light { Light(Double(s.color.r), Double(s.color.g), Double(s.color.b), 1) * min(1, max(0, s.alpha)) }
        guard let first = stops.first, let last = stops.last else { return .zero }
        if f <= first.at { return at(first) }
        for (a, b) in zip(stops, stops.dropFirst()) where f <= b.at {
            return b.at > a.at ? at(a) + (at(b) - at(a)) * ((f - a.at) / (b.at - a.at)) : at(b)
        }
        return at(last)
    }

    func light(_ key: PhysicalKey, index: Int, phase: Double) -> Light {
        if let keys, !keys.contains(key.id) { return .zero }
        func part(_ x: Double) -> Double { x - x.rounded(.down) }
        let round = phase / max(0.05, seconds)
        switch kind {
        case .still: return light(0)
        case .cycle: return light(part(round))
        case .wheel:
            let turn = atan2(key.y - ScopeII96.height / 2, key.x - ScopeII96.width / 2) / (2 * .pi)
            return light(part(reversed ? turn + round : turn - round))
        case .wave:
            let a = angle * .pi / 180
            let along = (key.x - ScopeII96.width / 2) * sin(a) - (key.y - ScopeII96.height / 2) * cos(a)
            let place = both ? abs(along) : along + Self.span(angle) / 2
            let behind = part((travel * phase - place) / max(1, gap)) * max(1, gap) / max(1, length)
            return behind > 1 ? .zero : light(behind)
        case .sparkle:
            // Every key has its own moment and a slightly different pace.
            let own = Double(index * 7919 % 101) / 101, turn = round * (0.8 + 0.4 * own) + own * 7
            let f = part(turn) / 0.45
            guard f < 1 else { return .zero }
            let c = light(f)
            guard random else { return c }
            let hue = part(own * 13 + turn.rounded(.down) * 0.618)
            return Layer(kind: .still, stops: Self.rainbow).light(hue) * c.w
        }
    }
}

extension [Layer] {
    func color(_ key: PhysicalKey, index: Int, phase: Double) -> RGB {
        var sum = Layer.Light.zero
        for l in self {
            sum += l.light(key, index: index, phase: phase) * (1 - sum.w)
            if sum.w > 0.996 { break }
        }
        func byte(_ v: Double) -> UInt8 { UInt8(Swift.min(255, Swift.max(0, v.rounded()))) }
        return RGB(byte(sum.x), byte(sum.y), byte(sum.z))
    }

    func frame(_ phase: Double) -> [String: RGB] {
        Dictionary(uniqueKeysWithValues: ScopeII96.keys.enumerated().map { ($1.id, color($1, index: $0, phase: phase)) })
    }

    /// The brightest moment, which is what stays when the motion is switched off.
    var bestMoment: [String: RGB] {
        guard contains(where: { $0.kind != .still }) else { return frame(0) }
        func sum(_ f: [String: RGB]) -> Int { f.values.reduce(0) { $0 + Int($1.r) + Int($1.g) + Int($1.b) } }
        return (0..<48).map { frame(Double($0) / 4) }.max { sum($0) < sum($1) }!
    }

    /// Files can hold anything; this is far more than a real theme has.
    var isReasonable: Bool { !isEmpty && count <= 200 && allSatisfy { (1...64).contains($0.stops.count) } }
}
