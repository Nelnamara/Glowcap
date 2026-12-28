import Foundation
import KeyboardKit
import os

/// Themes carry over between keyboards: a key the theme's own keyboard doesn't have copies the nearest one it does.
enum Fit {
    /// Where every key would be on one big keyboard.
    private static let places: [String: CGPoint] = {
        var p: [String: CGPoint] = [:]
        for id in ["flare-iso", "flare", "scope2-96", "ace75"] { for k in Board.all[id]!.keys where p[k.id] == nil { p[k.id] = CGPoint(x: k.x, y: k.y) } }
        // The Scope II 96's button light and Copilot stand where other models have their logo and right Ctrl.
        p["button"] = p["Logo"]; p["Copilot"] = p["RCtrl"]
        return p
    }()
    private static let cache = OSAllocatedUnfairLock(initialState: [String: [String: String]]())

    /// For each key only `to` has, the key of `from` to copy.
    static func gaps(from: Board, to: Board) -> [String: String] {
        guard from.id != to.id else { return [:] }
        return cache.withLock { cache in
            if let known = cache["\(from.id) \(to.id)"] { return known }
            var out: [String: String] = [:]
            for k in to.keys where from.byID[k.id] == nil {
                let me = places[k.id]!
                // Rows matter more than columns.
                func far(_ id: String) -> Double { let p = places[id]!; return hypot(me.x - p.x, (me.y - p.y) * 2) }
                out[k.id] = from.keys.map(\.id).min { far($0) < far($1) }
            }
            cache["\(from.id) \(to.id)"] = out
            return out
        }
    }
}

extension Theme {
    /// The theme as this keyboard shows it. Its own colors all stay, so saving it again loses nothing.
    func fitted(to target: Board) -> Theme {
        guard let own = Board.all[board ?? Board.scopeII96.id] else { return self }
        let gaps = Fit.gaps(from: own, to: target)
        guard !gaps.isEmpty else { return self }
        func fill(_ colors: [String: RGB]) -> [String: RGB] { gaps.reduce(into: colors) { c, g in if c[g.key] == nil { c[g.key] = c[g.value] } } }
        var t = self
        t.colors = fill(colors)
        t.motion?.other = motion?.other.map(fill)
        if let layers = motion?.layers {
            t.motion?.layers = layers.map { l in
                var l = l
                if let keys = l.keys { l.keys = keys.union(gaps.filter { !keys.contains($0.key) && keys.contains($0.value) }.keys) }
                return l
            }
        }
        return t
    }
}
