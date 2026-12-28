import Foundation

/// One light as the keyboard itself describes it, in the standard lamp array way.
public struct Lamp: Equatable, Sendable {
    public let id: UInt8
    /// Millimetres from the left and from the back.
    public let x, y: Double
    /// The standard USB number of its key, 0 when it has none.
    public let key: UInt8

    init(id: UInt8, x: Double, y: Double, key: UInt8) { self.id = id; self.x = x; self.y = y; self.key = key }

    /// `r` starts with the report ID.
    init?(report r: [UInt8]) {
        guard r.count >= 29, r[2] == 0 else { return nil }
        func mm(_ i: Int) -> Double { Double(UInt32(r[i]) | UInt32(r[i + 1]) << 8 | UInt32(r[i + 2]) << 16 | UInt32(r[i + 3]) << 24) / 1000 }
        self.init(id: r[1], x: mm(3), y: mm(7), key: r[28])
    }
}

public enum Lamps {
    /// Standard USB keyboard numbers.
    private static let usages: [UInt8: String] = {
        var u: [UInt8: String] = [:]
        for (i, c) in "ABCDEFGHIJKLMNOPQRSTUVWXYZ1234567890".enumerated() { u[UInt8(4 + i)] = String(c) }
        for (i, id) in ["Enter", "Esc", "Back", "Tab", "Space", "-", "=", "[", "]", "\\", "#", ";", "'", "`", ",", ".", "/", "Caps"].enumerated() { u[UInt8(0x28 + i)] = id }
        for n in 1...12 { u[UInt8(0x39 + n)] = "F\(n)" }
        for (i, id) in ["PrtSc", "ScrLk", "Pause", "Ins", "Home", "PgUp", "Del", "End", "PgDn", "Right", "Left", "Down", "Up", "NumLock", "Num/", "Num*", "Num-", "Num+", "NumEnter",
                        "Num1", "Num2", "Num3", "Num4", "Num5", "Num6", "Num7", "Num8", "Num9", "Num0", "Num.", "<", "Menu"].enumerated() { u[UInt8(0x46 + i)] = id }
        for (i, id) in ["LCtrl", "LShift", "LAlt", "Win", "RCtrl", "RShift", "RAlt"].enumerated() { u[UInt8(0xE0 + i)] = id }
        return u
    }()

    static func usage(of id: String) -> UInt8? { usages.first { $0.value == id }?.key }

    /// Which lamps lie under which key. nil when they don't fit this layout, so a wrong guess never paints the wrong keys.
    public static func assign(_ lamps: [Lamp], to board: Board) -> [String: [UInt8]]? {
        var out: [String: [UInt8]] = [:], loose: [Lamp] = [], dx = 0.0, dy = 0.0, n = 0.0
        for l in lamps {
            var id = usages[l.key]
            // Keyboards use either number for the key beside Enter.
            if id == "\\", board.isISO { id = "#" } else if id == "#", !board.isISO { id = "\\" }
            guard let id, let k = board.byID[id] else { loose.append(l); continue }
            out[id, default: []].append(l.id)
            if k.w == 1, k.h == 1 { dx += l.x - k.x; dy += l.y - k.y; n += 1 }
        }
        let expected = board.keys.filter { $0.code != nil }
        guard n > 0, Double(expected.filter { out[$0.id] != nil }.count) >= 0.95 * Double(expected.count) else { return nil }
        // Fn, logos and light strips have no number, so they go by where they are.
        let open = board.keys.filter { out[$0.id] == nil }
        for l in loose {
            func far(_ k: PhysicalKey) -> Double {
                hypot(max(0, abs(l.x - dx / n - k.x) - k.w * ScopeII96.pitch / 2), max(0, abs(l.y - dy / n - k.y) - k.h * ScopeII96.pitch / 2))
            }
            if let k = open.min(by: { far($0) < far($1) }), far(k) < ScopeII96.pitch { out[k.id, default: []].append(l.id) }
        }
        return out
    }
}
