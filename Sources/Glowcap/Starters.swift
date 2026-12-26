import Foundation
import KeyboardKit

/// The themes Glowcap comes with. They go into the library once, and are ordinary themes from then on.
enum Starters {
    private static let modifiers: Set<String> = ["Esc", "Tab", "Caps", "LShift", "RShift", "LCtrl", "RCtrl", "Win", "LAlt", "RAlt", "Fn", "Back", "Enter", "NumEnter", "Ins", "Del", "PgUp", "PgDn", "button"]
    private static let moves: Set<String> = ["W", "A", "S", "D", "Up", "Down", "Left", "Right"]
    private static let numberPad = Set(ScopeII96.keys.filter { $0.x > 300 && $0.y > 30 && $0.id != "Right" }.map(\.id))
    private static func isFunction(_ k: PhysicalKey) -> Bool { k.id.first == "F" && Int(k.id.dropFirst()) != nil }

    private static func paint(_ color: (PhysicalKey) -> UInt32) -> [String: RGB] {
        Dictionary(uniqueKeysWithValues: ScopeII96.keys.map { ($0.id, RGB(hex: color($0))) })
    }
    /// Colors spread evenly along a line from 0 to 1.
    private static func blend(_ stops: [UInt32], _ at: (PhysicalKey) -> Double) -> [String: RGB] {
        Dictionary(uniqueKeysWithValues: ScopeII96.keys.map { k in
            let p = min(1, max(0, at(k))) * Double(stops.count - 1), i = min(Int(p), stops.count - 2)
            return (k.id, RGB(hex: stops[i]).mixed(with: RGB(hex: stops[i + 1]), p - Double(i)))
        })
    }
    private static func across(_ k: PhysicalKey) -> Double { (k.x - 13) / 350 }
    private static func down(_ k: PhysicalKey) -> Double { (k.y - 13) / 104 }

    /// The owner's Moonglade app: its violet, lavender, emerald and gold, deepened because pale colors turn white on keys.
    /// A crescent moon sits on the number pad and holds still while the sky around it drifts.
    private static let moon: Set<String> = ["Num/", "Num*", "Num7", "Num8", "Num4", "Num5", "Num1", "Num2", "Num0", "Num."]
    private static func moonglade(_ sky: UInt32, _ letters: UInt32) -> [String: RGB] {
        paint { k in
            if moon.contains(k.id) { return 0xFFB414 }
            if moves.contains(k.id) { return 0x14D282 }
            return modifiers.contains(k.id) || isFunction(k) || numberPad.contains(k.id) ? sky : letters
        }
    }

    static let all: [Theme] = [
        Theme(name: "Moonglade", colors: moonglade(0x2A0F96, 0x9650FF), motion: Motion(kind: .fade, speed: 0.6, other: moonglade(0x140650, 0x4B1EC8), otherName: "night")),
        // Still
        Theme(name: "Candlelight", colors: paint { modifiers.contains($0.id) ? 0xD04A00 : 0xFF8C1E }),
        Theme(name: "Moonlight", colors: paint { modifiers.contains($0.id) || isFunction($0) ? 0x1636C8 : 0xA8C4FF }),
        Theme(name: "Darkroom", colors: paint { modifiers.contains($0.id) ? 0x480000 : 0x8C0000 }),
        Theme(name: "Game Night", colors: paint { k in
            if moves.contains(k.id) { return 0xFF6A00 }
            if ["1", "2", "3", "4", "5", "Q", "E", "R", "F"].contains(k.id) { return 0x00C8E6 }
            if ["Space", "LShift", "LCtrl", "Tab", "Esc"].contains(k.id) { return 0xFFFFFF }
            return 0x1C0A5A
        }),
        Theme(name: "Mint and Coral", colors: paint { modifiers.contains($0.id) || moves.contains($0.id) && !["W", "A", "S", "D"].contains($0.id) ? 0xFF4632 : isFunction($0) || numberPad.contains($0.id) ? 0x00B478 : 0x46FFB4 }),
        Theme(name: "Sunset", colors: blend([0x4A14C8, 0xC81E96, 0xFF3C3C, 0xFF8200, 0xFFC828], down)),
        // Moving
        Theme(name: "Rainbow", colors: blend([0xFF0000, 0xFF7800, 0xFFDC00, 0x14E632, 0x00C8E6, 0x1E46FF, 0xB414FF], across), motion: Motion(kind: .wave, speed: 0.8)),
        Theme(name: "Ocean", colors: blend([0x00E6C8, 0x0096FF, 0x0A32E6, 0x0A14A0], down), motion: Motion(kind: .wave, speed: 0.5)),
        Theme(name: "Northern Lights", colors: blend([0x00FF78, 0x00DCB4, 0x3CFF50, 0x00B4C8], across),
              motion: Motion(kind: .fade, speed: 0.6, other: blend([0x7828FF, 0x1E50FF, 0xC828DC, 0x5A14E6], across), otherName: "violet")),
        Theme(name: "Starfield", colors: paint { k in ["Q", "Y", "Num8", "B", "F6", ";", "Num1", "LAlt", "="].contains(k.id) ? 0xFFD27D : k.code.map { $0 % 3 == 0 } == true ? 0x5078FF : 0xDCE6FF }, motion: Motion(kind: .twinkle, speed: 0.8)),
        Theme(name: "Fireflies", colors: paint { ($0.code ?? 0) % 4 == 0 ? 0xFFC800 : 0x96F000 }, motion: Motion(kind: .twinkle, speed: 0.5)),
        Theme(name: "Embers", colors: blend([0x780000, 0xDC1E00, 0xFF6400, 0xFFA014], down), motion: Motion(kind: .breathe, speed: 0.6)),
    ]
}

extension Library {
    /// The ones that aren't here, whatever they were renamed to.
    var missingStarters: [Theme] { Starters.all.filter { s in !themes.contains { $0.colors == s.colors && $0.motion == s.motion } } }

    /// Each only once, so a deleted theme stays deleted. Returns true when it added any.
    mutating func addStartersOnce() -> Bool {
        let had = starters ?? 0
        guard had < 2 else { return false }
        starters = 2
        // Moonglade came second; libraries at 1 were given all the others.
        return add(missingStarters.filter { had == 0 || $0.name == "Moonglade" }) > 0
    }
}
