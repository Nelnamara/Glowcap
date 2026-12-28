import Foundation

/// What a key is called and which number remaps it. The same on every model.
public struct KeyInfo: Identifiable, Hashable, Sendable {
    public let id, label, name: String
    public let code: UInt8?

    public static let all: [KeyInfo] = ScopeII96.keys.map { KeyInfo(id: $0.id, label: $0.label, name: $0.name, code: $0.code) } + [
        KeyInfo(id: "PrtSc", label: "PrtSc", name: "Print Screen", code: 0x7C), KeyInfo(id: "ScrLk", label: "ScrLk", name: "Scroll Lock", code: 0x7D),
        KeyInfo(id: "Pause", label: "Pause", name: "Pause", code: 0x7E), KeyInfo(id: "Home", label: "Home", name: "Home", code: 0x50),
        KeyInfo(id: "End", label: "End", name: "End", code: 0x51), KeyInfo(id: "Menu", label: "Menu", name: "Menu", code: 0x41),
        KeyInfo(id: "#", label: "#", name: "#", code: 0x2A), KeyInfo(id: "<", label: "<", name: "<", code: 0x2D),
        KeyInfo(id: "Copilot", label: "AI", name: "Copilot", code: nil),
        KeyInfo(id: "Logo", label: "Logo", name: "the logo light", code: nil), KeyInfo(id: "Glow", label: "", name: "the light strip", code: nil),
    ]
    public static let byID = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
}

/// The keys of one model as they lie on the desk, and the number of the light under each.
public struct Board: Identifiable, Sendable {
    public let id: String
    public let keys: [PhysicalKey]
    public let width, height: Double
    /// European shape: a tall Enter, and an extra key beside the left Shift.
    public let isISO: Bool
    /// Light numbers for `Command.paint`: column times eight plus row.
    public let lights: [String: [UInt8]]
    public let byID: [String: PhysicalKey]
    /// The same keys squeezed onto the Scope II 96's size, which is what motion is worked out on.
    public let canvas: [PhysicalKey]

    init(id: String, keys: [PhysicalKey], lights: [String: [UInt8]], isISO: Bool, size: (Double, Double)? = nil) {
        self.id = id; self.keys = keys; self.lights = lights; self.isISO = isISO
        width = size?.0 ?? keys.map { $0.x + $0.w * ScopeII96.pitch / 2 }.max()! + 4.7
        height = size?.1 ?? keys.map { $0.y + $0.h * ScopeII96.pitch / 2 }.max()! + 4.9
        byID = Dictionary(uniqueKeysWithValues: keys.map { ($0.id, $0) })
        let sx = ScopeII96.width / width, sy = ScopeII96.height / height
        canvas = keys.map { PhysicalKey(id: $0.id, label: $0.label, name: $0.name, x: $0.x * sx, y: $0.y * sy, w: $0.w, h: $0.h, code: $0.code) }
    }

    /// Keys with what is printed on them in another language. Their ids say where they are, so nothing else changes.
    public func relabeled(_ labels: [String: String]) -> Board {
        Board(id: id, keys: keys.map { k in
            labels[k.id].map { PhysicalKey(id: k.id, label: $0, name: $0, x: k.x, y: k.y, w: k.w, h: k.h, code: k.code, overhang: k.overhang) } ?? k
        }, lights: lights, isISO: isISO, size: (width, height))
    }
    public func label(_ id: String) -> String { byID[id]?.label ?? KeyInfo.byID[id]?.label ?? id }
    public func name(_ id: String) -> String { byID[id]?.name ?? KeyInfo.byID[id]?.name ?? id }
}

/// A layout in short form. A row is a list of keys: `Back:2@15` is two keys wide with its light in column 15,
/// `Num+:1x2` is two rows tall, `_.5` is a gap. Without a column a light sits one column after the one before it.
struct BoardPlan: Sendable {
    var id: String
    var rows: [String]
    /// The light row of the first row of keys.
    var firstRow = 0
    /// Millimetres of space under the function row.
    var gap = 4.95
    /// The light column of the key beside the tall Enter, where it isn't simply the next one.
    var isoColumn: Int?
    /// A light strip around the case, as column and row.
    var glow: [(Int, Int)] = []

    private struct Token { var id: String, w = 1.0, h = 1.0, columns: [Int]? = nil }

    private static func token(_ s: Substring) -> Token {
        // A key can itself be @, : or a comma, so the first character always belongs to the name.
        let at = s.dropFirst().lastIndex(of: "@"), head = at.map { s[..<$0] } ?? s
        let colon = head.dropFirst().lastIndex(of: ":")
        var t = Token(id: String(colon.map { head[..<$0] } ?? head))
        if let colon {
            let size = head[head.index(after: colon)...].split(separator: "x").map { Double($0)! }
            t.w = size[0]; t.h = size.count > 1 ? size[1] : 1
        }
        t.columns = at.map { s[s.index(after: $0)...].split(separator: ",").map { Int($0)! } }
        return t
    }

    func board(iso: Bool) -> Board {
        let pitch = ScopeII96.pitch, left = 3.475
        var keys: [PhysicalKey] = [], lights: [String: [UInt8]] = [:]
        for (r, row) in rows.enumerated() {
            let y = 13 + Double(r) * pitch + (r > 0 ? gap : 0), light = firstRow + r
            var x = left, column = -1
            func add(_ t: Token, overhang: Double = 0) {
                let columns = t.columns ?? [column + 1], info = KeyInfo.byID[t.id]!
                column = columns.last!
                lights[t.id] = columns.map { UInt8($0 * 8 + light) }
                // Tall keys reach down, but the tall Enter reaches up from the row its light belongs to.
                let middle = y + (t.h - 1) / 2 * pitch * (overhang > 0 ? -1 : 1)
                keys.append(PhysicalKey(id: t.id, label: info.label, name: info.name, x: x + t.w * pitch / 2, y: middle, w: t.w, h: t.h, code: info.code, overhang: overhang))
                x += t.w * pitch
            }
            for s in row.split(separator: " ") {
                if s.first == "_" { x += Double("0" + s.dropFirst())! * pitch; continue }
                var t = Self.token(s)
                if iso, t.id == "\\" { x += t.w * pitch; column = t.columns?.last ?? column + 1; continue }
                if iso, t.id == "Enter" { add(Token(id: "#", columns: isoColumn.map { [$0] })); t.w = 1.25; t.h = 2; add(t, overhang: 0.25); continue }
                if iso, t.id == "LShift" { t.w = 1.25; add(t); add(Token(id: "<")); continue }
                add(t)
            }
        }
        if !glow.isEmpty {
            let right = keys.map { $0.x + $0.w * pitch / 2 }.max()!, w = (right - left) / pitch, info = KeyInfo.byID["Glow"]!
            lights["Glow"] = glow.map { UInt8($0.0 * 8 + $0.1) }
            keys.append(PhysicalKey(id: "Glow", label: info.label, name: info.name, x: (left + right) / 2, y: 13 + Double(rows.count) * pitch + gap - 4, w: w, h: 0.4, code: nil))
        }
        return Board(id: iso ? id + "-iso" : id, keys: keys, lights: lights, isISO: iso)
    }
}

extension Board {
    private static let numbers = "1 2 3 4 5 6 7 8 9 0 - =", top = "W E R T Y U I O P [ ]", home = "S D F G H J K L ; '", low = "X C V B N M , . /"
    private static let mods = "LCtrl:1.25 Win:1.25 LAlt:1.25"

    // 65%: no function row.
    private static func small(_ id: String, firstRow: Int) -> BoardPlan {
        BoardPlan(id: id, rows: ["Esc \(numbers) Back:2 Ins", "Tab:1.5 Q \(top) \\:1.5 Del", "Caps:1.75 A \(home) Enter:2.25@13 PgUp",
                                 "LShift:2.25 Z@2 \(low) RShift:1.75 Up PgDn", "\(mods) Space:6.25@6 RAlt@9 Fn RCtrl Left Down Right"], firstRow: firstRow, gap: 0)
    }
    static let falchion = small("falchion", firstRow: 0), falchionRX = small("falchion-rx", firstRow: 1)

    // 75%
    static let azoth = BoardPlan(id: "azoth", rows: ["Esc F1 F2 F3 F4 F5 F6 F7 F8 F9 F10 F11 F12", "` \(numbers) Back:2 Ins@15", "Tab:1.5 Q \(top) \\:1.5 Del@15",
        "Caps:1.75 A \(home) Enter:2.25@13 PgUp@15", "LShift:2.25 Z@2 \(low) RShift:1.75 Up@14 PgDn", "\(mods) Space:6.25@6 RAlt@10 Fn RCtrl Left Down Right"], gap: 1.5)
    static let ace75 = BoardPlan(id: "ace75", rows: ["Esc _.25 F1 F2 F3 F4 _.25 F5 F6 F7 F8 _.25 F9 F10 F11 F12 _.25 Home End", "` \(numbers) Back:2 Ins", "Tab:1.5 Q \(top) \\:1.5 Del",
        "Caps:1.75 A \(home) Enter:2.25@13 PgUp", "LShift:2.25 Z@2 \(low) RShift:1.75 Up PgDn", "\(mods) Space:6.25@6 RAlt@9 Fn Copilot Left Down Right"], gap: 1.5)

    // 96%
    private static func compact(_ id: String, space: String) -> BoardPlan {
        BoardPlan(id: id, rows: ["Esc F1 F2 F3 F4 F5 F6 F7 F8 F9 F10 F11 F12 Ins Del PgUp PgDn _.2 button", "` \(numbers) Back:2 _.4 NumLock@15 Num/ Num* Num-",
            "Tab:1.5 Q \(top) \\:1.5 _.4 Num7@15 Num8 Num9 Num+:1x2", "Caps:1.75 A \(home) Enter:2.25@13 _.4 Num4@15 Num5 Num6",
            "LShift:2.25 Z@2 \(low) RShift:1.75 _.2 Up@14 _.2 Num1 Num2 Num3 NumEnter:1x2", "\(mods) \(space) RAlt@10 Fn RCtrl _.2 Left Down Right _.2 Num0 Num."])
    }
    static let scope96 = compact("scope2-96", space: "Space:6.25@5,6,7"), scope96RX = compact("scope2-96-rx", space: "Space:6.25@4,5,6,7,8")
    static let k3gen2 = BoardPlan(id: "k3-gen2", rows: ["Esc F1@2 F2 F3 F4 F5 F6 F7 F8 F9@11 F10 F11 F12 Del@16 Ins@15 PgUp@17 PgDn", "` \(numbers) Back:2@14 _.4 NumLock Num/ Num* Num-",
        "Tab:1.5 Q \(top) \\:1.5@14 _.4 Num7 Num8 Num9 Num+:1x2", "Caps:1.75 A \(home) Enter:2.25@14 _.4 Num4 Num5 Num6",
        "LShift:2.25 Z@2 \(low) RShift:1.75@13 _.2 Up _.2 Num1 Num2 Num3 NumEnter:1x2", "\(mods) Space:7@6 Fn:1.25@10 RCtrl _.2 Left@13 Down Right _.2 Num0 Num."], isoColumn: 13)

    // Full size and without a number pad. `win` is the light column of the Win key, which moved between generations.
    private static func large(_ id: String, win: Int, space: String = "6", logo: String = "", pad: Bool = true, glow: [(Int, Int)] = []) -> BoardPlan {
        func side(_ keys: String) -> String { pad ? " _.5 " + keys : "" }
        return BoardPlan(id: id, rows: [
            "Esc _1 F1@3 F2 F3 F4 _.5 F5@8 F6 F7 F8 _.5 F9 F10 F11 F12 _.5 " + (pad ? "PrtSc ScrLk Pause" : "") + logo,
            "` 1@2 2 3 4 5 6 7 8 9 0 - = Back:2@15 _.5 Ins Home PgUp" + side("NumLock Num/ Num* Num-"),
            "Tab:1.5 Q@2 \(top) \\:1.5@15 _.5 Del End PgDn" + side("Num7 Num8 Num9 Num+:1x2"),
            "Caps:1.75 A@2 \(home) Enter:2.25@15" + (pad ? " _4 Num4@19 Num5 Num6" : ""),
            "LShift:2.25 Z@2 \(low) RShift:2.75@15 _1.5 Up@17" + (pad ? " _1.5 Num1@19 Num2 Num3 NumEnter:1x2" : ""),
            "LCtrl:1.25 Win:1.25@\(win) LAlt:1.25 Space:6.25@\(space) RAlt:1.25@9 Fn:1.25@11 Menu:1.25 RCtrl:1.25@15 _.5 Left Down Right" + side("Num0:2 Num.@21"),
        ], glow: glow)
    }
    static let tufK7 = large("k7", win: 1)
    static let flare = large("flare", win: 1, logo: " _.5 Logo:4@23", glow: [(23, 1), (23, 2)])
    static let flareII = large("flare2", win: 2, logo: " _.5 Logo:4@21,22")
    static let flareIIAnimate = large("flare2-animate", win: 2, glow: (0..<30).map { ($0, 6) })
    static let scopeII = large("scope2", win: 1, space: "5,6,7", logo: " _.5 Logo:4@20")
    static let scopeTKL = large("scope-tkl", win: 2, logo: "Logo:3@16,18", pad: false, glow: (0..<26).map { ($0, 6) })
    static let claymoreII = BoardPlan(id: "claymore2", rows: ["Esc _1 F1@2 F2 F3 F4 _.5 F5@7 F6 F7 F8 _.5 F9@12 F10 F11 F12 _.5 PrtSc ScrLk Pause", "` \(numbers) Back:2 _.5 Ins@16 Home PgUp",
        "Tab:1.5 Q \(top) \\:1.5 _.5 Del@16 End PgDn", "Caps:1.75 A \(home) Enter:2.25@13", "LShift:2.25 Z \(low) RShift:2.75@13 _1.5 Up@17",
        "\(mods) Space:6.25@4 RAlt:1.25@9 Fn:1.25 Menu:1.25 RCtrl:1.25@13 _.5 Left@16 Down Right"])

    static let plans = [falchion, falchionRX, azoth, ace75, scope96, scope96RX, k3gen2, tufK7, flare, flareII, flareIIAnimate, scopeII, scopeTKL, claymoreII]

    /// Measured on the real keyboard, so it keeps its own table.
    public static let scopeII96 = Board(id: "scope2-96", keys: ScopeII96.keys, lights: scope96.board(iso: false).lights, isISO: false, size: (ScopeII96.width, ScopeII96.height))

    public static let all: [String: Board] = Dictionary(uniqueKeysWithValues: (plans.flatMap { [$0.board(iso: false), $0.board(iso: true)] }.filter { $0.id != "scope2-96" } + [scopeII96]).map { ($0.id, $0) })
}
