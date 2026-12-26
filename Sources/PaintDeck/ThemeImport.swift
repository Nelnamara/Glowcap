import Compression
import Foundation
import KeyboardKit

/// Reads themes made in other brands' apps: Corsair iCUE and both of Razer's formats.
struct ImportedTheme {
    var theme: Theme
    var brand: String
    /// Effects that couldn't come along, in plain words.
    var leftOut: [String] = []
    /// The source keyboard has no number pad, so ours copies the keys beside it.
    var filledNumberPad = false
}

enum ThemeImport {
    enum Problem: LocalizedError, Equatable {
        case notATheme, noKeyboard, nothingToPlay([String])
        var errorDescription: String? {
            switch self {
            case .notATheme: "it isn't a theme PaintDeck can read"
            case .noKeyboard: "it has no lighting for a keyboard"
            case .nothingToPlay(let what): "it only has \(what.formatted(.list(type: .and))), which PaintDeck can't play"
            }
        }
    }

    static let extensions = ["cueprofile", "ChromaEffects"]

    static func read(_ data: Data, fileName: String) throws -> [ImportedTheme] {
        guard data.count < 40_000_000 else { throw Problem.notATheme }
        if data.starts(with: [0x50, 0x4B, 3, 4]) { return try RazerZip.read(data, fileName: fileName) }
        if data.first(where: { $0 > 32 && $0 < 128 }) == UInt8(ascii: "{") { return try RazerJSON.read(data, fileName: fileName) }
        return [try ICUE.read(data, fileName: fileName)]
    }

    /// Turns layers into a theme, or says why there's nothing to show.
    static func finish(_ found: [Layer], name: String, brand: String, leftOut: [String]) throws -> ImportedTheme {
        var layers = found.filter { $0.keys?.isEmpty != true && !$0.stops.isEmpty }
        let left = leftOut.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        guard layers.isReasonable else { throw left.isEmpty ? Problem.noKeyboard : Problem.nothingToPlay(left) }
        let filled = fillGaps(&layers)
        let colors = layers.bestMoment
        guard colors.values.contains(where: { $0 != .off }) else { throw left.isEmpty ? Problem.noKeyboard : Problem.nothingToPlay(left) }
        let moves = layers.contains { $0.kind != .still }
        let motion = moves ? Motion(kind: .layers, other: colors, otherName: nil, layers: layers) : nil
        let clean = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
        return ImportedTheme(theme: Theme(name: clean.isEmpty ? "Imported" : clean, colors: colors, motion: motion), brand: brand, leftOut: left, filledNumberPad: filled)
    }

    /// Keys the source keyboard doesn't have take part in whatever the nearest key does.
    private static func fillGaps(_ layers: inout [Layer]) -> Bool {
        guard !layers.contains(where: { $0.keys == nil }) else { return false }
        let present = layers.reduce(into: Set<String>()) { $0.formUnion($1.keys ?? []) }
        let pad = Set(ScopeII96.keys.filter { $0.id.hasPrefix("Num") }.map(\.id))
        // Only when the rest is covered: a theme that lights a few keys means to leave the others dark.
        guard present.count >= 65 else { return false }
        let noPad = present.isDisjoint(with: pad)
        let known = ScopeII96.keys.filter { present.contains($0.id) }
        for k in ScopeII96.keys where !present.contains(k.id) && (["Fn", "button"].contains(k.id) || noPad && pad.contains(k.id)) {
            func far(_ o: PhysicalKey) -> Double { hypot(k.x - o.x, (k.y - o.y) * 4) }
            guard let near = known.min(by: { far($0) < far($1) }) else { continue }
            for i in layers.indices where layers[i].keys?.contains(near.id) == true { layers[i].keys?.insert(k.id) }
        }
        return noPad
    }

    /// What to tell the person: what arrived, and what is different from the original.
    static func summary(_ all: [ImportedTheme]) -> [String] {
        guard let first = all.first else { return [] }
        var out = [all.count == 1 ? "Added \"\(first.theme.name)\" from \(first.brand)." : "Added \(all.count) themes: \(all.map(\.theme.name).formatted(.list(type: .and)))."]
        let left = all.flatMap(\.leftOut).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        if !left.isEmpty { out.append("Left out: \(left.formatted(.list(type: .and))).") }
        if all.contains(where: { $0.theme.motion != nil }) { out.append("The speed may differ from the original. You can change it under Motion.") }
        if all.contains(where: \.filledNumberPad) { out.append("The original has no number pad, so yours copies the keys beside it.") }
        return out
    }

    static func xml(_ data: Data) throws -> XMLElement {
        // No real theme declares its own entities; a file that does is trying something.
        guard data.range(of: Data("<!DOCTYPE".utf8)) == nil, data.range(of: Data("<!ENTITY".utf8)) == nil,
              let root = try? XMLDocument(data: data, options: [.nodeLoadExternalEntitiesNever]).rootElement() else { throw Problem.notATheme }
        return root
    }
}

extension XMLElement {
    func child(_ name: String) -> XMLElement? { elements(forName: name).first }
    func dig(_ path: String...) -> XMLElement? { path.reduce(self as XMLElement?) { $0?.child($1) } }
    func text(_ name: String) -> String? { child(name)?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) }
    func number(_ name: String) -> Double? { text(name).flatMap(Double.init) }
    var parts: [XMLElement] { (children ?? []).compactMap { $0 as? XMLElement } }
    /// Every element with this name, at any depth, in the file's order.
    func all(_ name: String) -> [XMLElement] { parts.flatMap { ($0.name == name ? [$0] : []) + $0.all(name) } }
}

// MARK: - Corsair iCUE

/// A `.cueprofile` is a C++ object tree written as XML: types are named once and then numbered, and so are shared objects.
private struct ICUE {
    private var types: [UInt32: String] = [:]
    private var objects: [UInt32: XMLElement] = [:]
    private var leftOut: [String] = []

    static func read(_ data: Data, fileName: String) throws -> ImportedTheme {
        let root = try ThemeImport.xml(data)
        guard let profile = root.dig("value0", "profile") ?? root.all("profile").first else { throw ThemeImport.Problem.notATheme }
        var me = ICUE()
        me.index(root)
        let layers = me.layers(root)
        return try ThemeImport.finish(layers, name: profile.text("name").flatMap { $0.isEmpty ? nil : $0 } ?? fileName, brand: "iCUE", leftOut: me.leftOut)
    }

    /// The top bit marks the first use of a number.
    private static func id(_ s: String?) -> UInt32? { s.flatMap(UInt32.init).map { $0 & 0x7FFF_FFFF } }

    private mutating func index(_ e: XMLElement) {
        if let n = Self.id(e.text("polymorphic_id")), let name = e.text("polymorphic_name") { types[n] = name }
        if e.name == "ptr_wrapper", let n = Self.id(e.text("id")), let d = e.child("data") { objects[n] = d }
        for p in e.parts { index(p) }
    }
    private func type(_ e: XMLElement) -> String { Self.id(e.text("polymorphic_id")).flatMap { types[$0] } ?? "" }
    private func object(_ e: XMLElement) -> XMLElement? {
        let p = e.child("ptr_wrapper")
        return p?.child("data") ?? Self.id(p?.text("id")).flatMap { objects[$0] }
    }

    private mutating func layers(_ root: XMLElement) -> [Layer] {
        // Lighting is kept per device. The keyboard has the user's own layers and a list for every built-in effect.
        let keyboards = root.all("key").filter { $0.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) == "Keyboard" }
            .compactMap { ($0.parent as? XMLElement)?.dig("value", "properties") }
        // Files from before 2018 keep them under "advanced" instead.
        let lists = ["AggregatedLightings", "AdvancedLightings"].flatMap { p in keyboards.flatMap(\.parts).filter { type($0).hasPrefix(p) } }.flatMap { $0.all("layers") }.map(\.parts)
        func picksKeys(_ l: XMLElement) -> Bool { object(l)?.all("keys").first?.parts.isEmpty == false }
        if let own = lists.filter({ $0.contains(where: picksKeys) }).max(by: { $0.count < $1.count }) { return own.compactMap { layer($0) } }
        for l in lists {
            let made = l.compactMap { layer($0) }
            if !made.isEmpty { return made }
        }
        return []
    }

    private mutating func layer(_ e: XMLElement) -> Layer? {
        guard let d = object(e), let base = d.child("base"), base.text("enabled") != "false", let holder = d.child("lighting") else { return nil }
        let names = base.child("keys")?.parts.compactMap { $0.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) } ?? []
        let everything = base.text("option") == "AllLeds"
        let keys = Set(names.compactMap { Self.keys[$0] })
        guard everything || !keys.isEmpty, let light = object(holder) else { return nil }
        let kind = type(holder)
        guard kind != "BasicNoneLighting" else { return nil }
        if base.dig("executionHints")?.text("startOnKeyPress") == "true" { leftOut.append("key-press reactions"); return nil }
        guard var l = Self.make(kind, light) else { leftOut.append(Self.words(kind)); return nil }
        l.keys = everything ? nil : keys
        let opacity = (light.all("opacity").first?.stringValue.flatMap(Double.init) ?? 255) / 255
        for i in l.stops.indices { l.stops[i].alpha *= opacity }
        return l
    }

    private static func make(_ kind: String, _ e: XMLElement) -> Layer? {
        let seconds = (e.all("duration").first?.stringValue.flatMap(Double.init) ?? 4000) / 1000
        let pace = e.all("speed").first?.stringValue.flatMap(Double.init) ?? 2
        var stops = (e.all("transitions").first?.parts ?? []).compactMap { t in
            color(t.text("color")).map { Layer.Stop(at: t.number("time") ?? 0, color: $0.0, alpha: $0.1) }
        }.sorted { $0.at < $1.at }
        let pair = [color(e.all("color1").first?.stringValue) ?? color(e.all("first").first?.stringValue),
                    color(e.all("color2").first?.stringValue) ?? color(e.all("second").first?.stringValue)].compactMap { $0 }
        func there(_ back: Bool) -> [Layer.Stop] {
            guard let a = pair.first, let b = pair.last else { return stops }
            return [Layer.Stop(at: 0, color: a.0, alpha: a.1), .init(at: back ? 0.5 : 1, color: b.0, alpha: b.1)] + (back ? [.init(at: 1, color: a.0, alpha: a.1)] : [])
        }
        switch kind {
        case "StaticLighting", "SolidLighting":
            return stops.first.map { Layer(kind: .still, stops: [$0]) }
        case "GradientLighting":
            return stops.isEmpty ? nil : Layer(kind: .cycle, stops: stops, seconds: seconds)
        case "BlinkLighting", "ColorShiftLighting", "ColorPulseLighting", "SingleColorPulseLighting":
            if pair.isEmpty, let c = stops.first { stops = [c, .init(at: 0.5, color: c.color, alpha: 0), .init(at: 1, color: c.color, alpha: c.alpha)] } else { stops = there(true) }
            // These two are timed by speed (1 to 3); their duration is only a leftover.
            let paced = kind != "BlinkLighting" && !e.all("speed").isEmpty
            if paced, e.all("random").first?.stringValue == "true" { stops = Layer.rainbow }
            return stops.isEmpty ? nil : Layer(kind: .cycle, stops: stops, seconds: paced ? 8 / max(1, pace) : seconds)
        case "RainbowLighting":
            return Layer(kind: .cycle, stops: Layer.rainbow, seconds: seconds)
        case "SpiralRainbowLighting":
            return Layer(kind: .wheel, stops: Layer.rainbow, seconds: seconds, reversed: e.all("clockwise").first?.stringValue == "false")
        case "RainbowWaveLighting", "ColorWaveLighting":
            if kind == "RainbowWaveLighting" { stops = Layer.rainbow } else { stops = there(true) }
            let span = ScopeII96.width
            return stops.isEmpty ? nil : Layer(kind: .wave, stops: stops, travel: span * max(1, pace) / 8, length: span, gap: span)
        case "WaveLighting":
            guard !stops.isEmpty, let speed = e.all("velocity").first?.stringValue.flatMap(Double.init), let tail = e.all("tailLength").first?.stringValue.flatMap(Double.init) else { return nil }
            // iCUE counts angles from the right, against the clock; the first color is the front of the wave.
            let angle = 90 - (e.all("angle").first?.stringValue.flatMap(Double.init) ?? 0)
            return Layer(kind: .wave, stops: stops, angle: angle, travel: speed, length: tail, gap: max(speed * seconds, tail), both: e.all("isDoublesided").first?.stringValue == "true")
        case "RainLighting":
            guard let a = pair.first, let b = pair.last else { return nil }
            return Layer(kind: .sparkle, stops: [.init(at: 0, color: a.0, alpha: a.1), .init(at: 0.5, color: b.0, alpha: b.1), .init(at: 1, color: b.0, alpha: 0)],
                         seconds: 6 / max(1, pace), random: e.all("random").first?.stringValue == "true")
        default: return nil
        }
    }

    /// "#aarrggbb", or the same as one number.
    private static func color(_ s: String?) -> (RGB, Double)? {
        guard let s = s?.trimmingCharacters(in: .whitespacesAndNewlines), let v = s.hasPrefix("#") ? UInt32(s.dropFirst(), radix: 16) : UInt32(s) else { return nil }
        return (RGB(hex: v & 0xFFFFFF), s.count == 7 && s.hasPrefix("#") ? 1 : Double(v >> 24) / 255)
    }

    private static func words(_ kind: String) -> String {
        switch kind {
        case let k where k.contains("Type"): "key-press reactions"
        case let k where k.contains("Ripple"): "ripples"
        case let k where k.contains("Visor"): "visor sweeps"
        case let k where k.contains("Temperature"): "temperature colors"
        case let k where k.contains("Audio") || k.contains("Visualizer") || k.contains("Music"): "sound effects"
        case let k where k.contains("Image") || k.contains("Canvas") || k.contains("Ambient") || k.contains("Video"): "pictures and screen colors"
        case "LightingLink": "lighting linked to another device"
        case "": "effects PaintDeck doesn't know"
        // "WatercolorSpectrumLighting" reads as "watercolor spectrum".
        default: kind.replacingOccurrences(of: "Lighting", with: "").reduce(into: "") { $0 += $1.isUppercase && !$0.isEmpty ? " " + $1.lowercased() : $1.lowercased() }
        }
    }

    private static let keys: [String: String] = {
        var m = ["Escape": "Esc", "GraveAccentAndTilde": "`", "MinusAndUnderscore": "-", "EqualsAndPlus": "=", "Backspace": "Back", "Tab": "Tab", "BracketLeft": "[", "BracketRight": "]",
                 "Backslash": "\\", "CapsLock": "Caps", "SemicolonAndColon": ";", "ApostropheAndDoubleQuote": "'", "Enter": "Enter", "LeftShift": "LShift", "RightShift": "RShift",
                 "CommaAndLessThan": ",", "PeriodAndBiggerThan": ".", "SlashAndQuestionMark": "/", "LeftCtrl": "LCtrl", "RightCtrl": "RCtrl", "LeftGui": "Win", "RightGui": "Fn",
                 "LeftAlt": "LAlt", "RightAlt": "RAlt", "Space": "Space", "UpArrow": "Up", "DownArrow": "Down", "LeftArrow": "Left", "RightArrow": "Right", "Insert": "Ins", "Delete": "Del",
                 "PageUp": "PgUp", "PageDown": "PgDn", "PauseBreak": "button", "NumLock": "NumLock", "KeypadSlash": "Num/", "KeypadAsterisk": "Num*", "KeypadMinus": "Num-",
                 "KeypadPlus": "Num+", "KeypadEnter": "NumEnter", "KeypadPeriodAndDelete": "Num."]
        for c in "ABCDEFGHIJKLMNOPQRSTUVWXYZ1234567890" { m[String(c)] = String(c) }
        for n in 0...9 { m["Keypad\(n)"] = "Num\(n)" }
        for n in 1...12 { m["F\(n)"] = "F\(n)" }
        return m
    }()
}

// MARK: - Razer

/// What both Razer formats say about a layer, in one shape.
private struct RazerEffect {
    var name: String
    var keys: Set<String>?
    var stops: [Layer.Stop] = []
    var colors: [RGB] = []
    var seconds: Double?
    var speed = 15.0, angle = 90.0, width = 100.0
    var split = false, random = false, onPress = false

    /// nil when PaintDeck can't play it.
    func layer() -> Layer? {
        guard !onPress else { return nil }
        /// Colors without places are spread evenly and come back to the first.
        func spread() -> [Layer.Stop] {
            if !stops.isEmpty { return stops }
            guard let first = colors.first else { return Layer.rainbow }
            return colors.enumerated().map { .init(at: Double($0) / Double(colors.count), color: $1) } + [.init(at: 1, color: first)]
        }
        /// Each color lights up and fades out again.
        func pulses(_ dark: Double) -> [Layer.Stop] {
            if !stops.isEmpty { return stops }
            let n = Double(colors.count)
            return colors.enumerated().flatMap { i, c in [Layer.Stop(at: Double(i) / n, color: c, alpha: dark), .init(at: (Double(i) + 0.5) / n, color: c), .init(at: Double(i + 1) / n, color: c, alpha: dark)] }
        }
        switch name {
        case "static": return colors.first.map { Layer(kind: .still, keys: keys, stops: [.init(at: 0, color: $0)]) }
        case "breathing":
            if random || colors.isEmpty && stops.isEmpty { return Layer(kind: .cycle, keys: keys, stops: Layer.rainbow, seconds: (seconds ?? 4) * 6) }
            return Layer(kind: .cycle, keys: keys, stops: pulses(0), seconds: seconds ?? 4)
        case "spectrum", "spectrumcycling": return Layer(kind: .cycle, keys: keys, stops: spread(), seconds: seconds ?? 18)
        case "wheel": return Layer(kind: .wheel, keys: keys, stops: spread(), seconds: 360 / max(4, speed))
        case "starlight":
            let any = random || colors.isEmpty && stops.isEmpty
            return Layer(kind: .sparkle, keys: keys, stops: any ? [.init(at: 0, color: .off, alpha: 0), .init(at: 0.5, color: .off), .init(at: 1, color: .off, alpha: 0)] : pulses(0), seconds: (seconds ?? 2) / 0.45, random: any)
        case "wave":
            // Razer's last color is the front of the wave, and the width is a share of the keyboard.
            let flipped = spread().reversed().map { Layer.Stop(at: 1 - $0.at, color: $0.color, alpha: $0.alpha) }
            let span = Layer.span(angle) * (split ? 0.5 : 1), long = max(5, span * width / 100)
            return Layer(kind: .wave, keys: keys, stops: flipped, angle: angle, travel: span * speed / 50, length: long, gap: long, both: split)
        default: return nil
        }
    }

    var words: String {
        if onPress || name.contains("reactive") { return "key-press reactions" }
        if name.contains("ripple") { return "ripples" }
        if name.contains("audio") { return "sound effects" }
        if name.contains("ambient") { return "screen colors" }
        if name.contains("fire") { return "fire" }
        return "effects PaintDeck doesn't know"
    }

    static func split(_ all: [RazerEffect]) -> (layers: [Layer], leftOut: [String]) {
        let used = all.filter { $0.name != "none" && $0.name != "off" && !$0.name.isEmpty && $0.keys?.isEmpty != true }
        return (used.compactMap { $0.layer() }, used.filter { $0.layer() == nil }.map(\.words))
    }
}

/// Synapse 3: a zip with one XML file per theme.
private enum RazerZip {
    static func read(_ data: Data, fileName: String) throws -> [ImportedTheme] {
        var made: [ImportedTheme] = [], problem = ThemeImport.Problem.notATheme
        for file in try Zip.files(in: data) where file.name.lowercased().hasSuffix(".xml") {
            do { made.append(try theme(try ThemeImport.xml(file.data), fileName: fileName)) } catch let p as ThemeImport.Problem { problem = p }
        }
        guard !made.isEmpty else { throw problem }
        return made
    }

    private static func theme(_ root: XMLElement, fileName: String) throws -> ImportedTheme {
        // This format lists the bottom layer first.
        guard let layers = root.child("EffectLayers")?.parts.reversed() else { throw ThemeImport.Problem.notATheme }
        // Type 2 is a keyboard. With several, take the one the theme uses most.
        func items(_ e: XMLElement) -> [XMLElement] { e.child("Cells")?.elements(forName: "Item").filter { $0.dig("Key", "Device")?.text("Type") == "2" } ?? [] }
        func model(_ i: XMLElement) -> String { i.dig("Key", "Device")?.text("Product_ID") ?? "" }
        func cells(_ i: XMLElement) -> [XMLElement] { i.dig("Value", "ArrayOfDeviceCell")?.parts ?? [] }
        let regions = layers.map { $0.child("Regions")?.parts ?? [] }
        var count: [String: Int] = [:]
        for i in regions.joined().flatMap(items) { count[model(i), default: 0] += cells(i).count }
        guard let best = count.max(by: { ($0.value, $0.key) < ($1.value, $1.key) })?.key else { throw ThemeImport.Problem.noKeyboard }

        let all = zip(layers, regions).flatMap { layer, regions in regions.map { r in
            var e = RazerEffect(name: (layer.text("Effect") ?? "").lowercased())
            e.keys = Set(items(r).filter { model($0) == best }.flatMap(cells).compactMap(key))
            let colors = r.child("Colors")?.parts.map { c in
                (RGB(byte(c, "Red"), byte(c, "Green"), byte(c, "Blue")), c.text("IsBlank") == "true" ? 0.0 : 1.0)
            } ?? []
            e.colors = colors.map(\.0)
            let places = r.child("Stops")?.parts.compactMap { $0.stringValue.flatMap(Double.init) } ?? []
            if places.count == colors.count { e.stops = zip(places, colors).map { .init(at: $0 / 100, color: $1.0, alpha: $1.1) } }
            if let ms = r.number("DurationMs"), ms > 0 { e.seconds = ms / 1000 }
            e.speed = r.number("Speed") ?? e.speed; e.angle = r.number("Angle") ?? e.angle; e.width = r.number("Width") ?? e.width
            e.split = r.text("Split") == "true"; e.random = r.text("RandomColor") == "true"
            let start = (r.text("Start") ?? "").lowercased(); e.onPress = start.contains("press") || start.contains("selected")
            return e
        } }
        let s = RazerEffect.split(all)
        return try ThemeImport.finish(s.layers, name: root.text("Name") ?? fileName, brand: "Razer", leftOut: s.leftOut)
    }

    private static func byte(_ e: XMLElement, _ n: String) -> UInt8 { UInt8(min(255, max(0, e.number(n) ?? 0))) }

    private static let byCode = Dictionary(uniqueKeysWithValues: ScopeII96.keys.compactMap { k in k.code.map { (Int($0), k.id) } })
    /// Older keyboards use the same key numbers as ours; the rest only give a place in Razer's grid.
    private static func key(_ c: XMLElement) -> String? {
        if let n = c.number("LedId"), n > 0, n < 256 { return [127: "Win", 201: "Fn", 126: "button"][Int(n)] ?? byCode[Int(n)] }
        guard let row = c.number("Row"), let col = c.number("Col") else { return nil }
        return grid[[Int(row), Int(col)]]
    }
    private static let grid: [[Int]: String] = {
        let rows: [[(Int, [String])]] = [
            [(1, ["Esc"]), (4, (1...12).map { "F\($0)" }), (18, ["button"])],
            [(1, ["`", "1", "2", "3", "4", "5", "6", "7", "8", "9", "0", "-", "=", "Back"]), (16, ["Ins"]), (18, ["PgUp", "NumLock", "Num/", "Num*", "Num-"])],
            [(1, ["Tab", "Q", "W", "E", "R", "T", "Y", "U", "I", "O", "P", "[", "]", "\\"]), (16, ["Del"]), (18, ["PgDn", "Num7", "Num8", "Num9", "Num+"])],
            [(2, ["Caps", "A", "S", "D", "F", "G", "H", "J", "K", "L", ";", "'", "Enter"]), (19, ["Num4", "Num5", "Num6"])],
            [(2, ["LShift", "Z", "X", "C", "V", "B", "N", "M", ",", ".", "/"]), (14, ["RShift"]), (17, ["Up"]), (19, ["Num1", "Num2", "Num3"])],
            [(1, ["LCtrl", "Win", "LAlt"]), (7, ["Space"]), (12, ["RAlt", "Fn"]), (15, ["RCtrl", "Left", "Down", "Right"]), (20, ["Num0", "Num.", "NumEnter"])],
        ]
        var g: [[Int]: String] = [:]
        for (r, runs) in rows.enumerated() { for (start, ids) in runs { for (i, id) in ids.enumerated() { g[[r, start + i]] = id } } }
        return g
    }()
}

/// Synapse 4: one JSON file. Every light says which key it is with that key's PC scan code.
private enum RazerJSON {
    typealias Dict = [String: Any]

    static func read(_ data: Data, fileName: String) throws -> [ImportedTheme] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? Dict, let profiles = root["profiles"] as? [Dict] else { throw ThemeImport.Problem.notATheme }
        var made: [ImportedTheme] = [], problem = ThemeImport.Problem.noKeyboard
        for p in profiles {
            do { made.append(try theme(p, fileName: fileName)) } catch let e as ThemeImport.Problem { problem = e }
        }
        guard !made.isEmpty else { throw problem }
        return made
    }

    private static func number(_ v: Any?) -> Double? { (v as? NSNumber)?.doubleValue }

    private static func theme(_ p: Dict, fileName: String) throws -> ImportedTheme {
        // Folders can hold layers, and either can be switched off.
        func open(_ ls: [Dict]) -> [Dict] { ls.filter { $0["visible"] as? Bool != false }.flatMap { l in (l["layers"] as? [Dict]).map(open) ?? [l] } }
        let layers = open(p["layers"] as? [Dict] ?? [])
        let regions = layers.flatMap { l in (l["regions"] as? [Dict] ?? []).map { (l["name"] as? String ?? "", $0) } }
        func used(_ r: Dict) -> [Dict] { r["devices"] as? [Dict] ?? [] }
        func leds(_ d: Dict) -> [Dict] { d["leds"] as? [Dict] ?? [] }

        let kinds = Dictionary((p["devices"] as? [Dict] ?? []).map { (Int(number($0["productId"]) ?? -1), $0["category"] as? String ?? "") }, uniquingKeysWith: { a, _ in a })
        var count: [Int: Int] = [:]
        for d in regions.flatMap({ used($0.1) }) {
            let id = Int(number(d["productId"]) ?? -1)
            if ["keyboard", "laptop", ""].contains(kinds[id] ?? "") { count[id, default: 0] += leds(d).filter { key($0) != nil }.count }
        }
        guard let best = count.filter({ $0.value > 0 }).max(by: { ($0.value, $0.key) < ($1.value, $1.key) })?.key else { throw ThemeImport.Problem.noKeyboard }

        let s = RazerEffect.split(regions.map { name, r in
            let v = r["params"] as? Dict ?? [:]
            var e = RazerEffect(name: name.lowercased())
            e.keys = Set(used(r).filter { Int(number($0["productId"]) ?? -1) == best }.flatMap(leds).compactMap(key))
            e.colors = ["color", "color2"].compactMap { color(v[$0]) }
            e.stops = (v["colorStops"] as? [Dict] ?? []).map { let c = color($0["Color"]); return .init(at: (number($0["Stop"]) ?? 0) / 100, color: c ?? .off, alpha: c == nil ? 0 : 1) }.sorted { $0.at < $1.at }
            if let ms = number(v["duration"]), ms > 0 { e.seconds = ms / 1000 }
            e.speed = number(v["speed"]) ?? e.speed; e.angle = number(v["angle"]) ?? e.angle; e.width = number(v["width"]) ?? e.width
            e.split = v["split"] as? Bool ?? false; e.random = v["randomColor"] as? Bool ?? false
            let start = (v["playbackStart"] as? String ?? "").lowercased(); e.onPress = start.contains("press") || start.contains("selected")
            return e
        })
        return try ThemeImport.finish(s.layers, name: p["title"] as? String ?? fileName, brand: "Razer", leftOut: s.leftOut)
    }

    private static func color(_ v: Any?) -> RGB? { number(v).flatMap { $0 >= 0 && $0 <= 0xFFFFFF ? RGB(hex: UInt32($0)) : nil } }

    /// "[82,2]" is scan code 82 with the "extended" mark.
    private static func key(_ led: Dict) -> String? {
        guard let s = led["inputData"] as? String else { return nil }
        let n = s.split { !$0.isNumber }.compactMap { Int($0) }
        guard n.count == 2 else { return nil }
        switch (led["inputType"] as? String, n[1]) {
        case ("kbd", 0), ("analog", 0): return plain[n[0]]
        case ("kbd", 2), ("analog", 2): return extended[n[0]]
        case ("kbd", 4): return n[0] == 29 ? "button" : nil
        case ("dkm", 16): return n[0] == 1 ? "Fn" : nil
        default: return nil
        }
    }
    private static let plain: [Int: String] = {
        let runs: [(Int, [String])] = [
            (1, ["Esc", "1", "2", "3", "4", "5", "6", "7", "8", "9", "0", "-", "=", "Back", "Tab", "Q", "W", "E", "R", "T", "Y", "U", "I", "O", "P", "[", "]", "Enter", "LCtrl"]),
            (30, ["A", "S", "D", "F", "G", "H", "J", "K", "L", ";", "'", "`", "LShift", "\\", "Z", "X", "C", "V", "B", "N", "M", ",", ".", "/", "RShift", "Num*", "LAlt", "Space", "Caps"]),
            (59, (1...10).map { "F\($0)" } + ["NumLock"]),
            (71, ["Num7", "Num8", "Num9", "Num-", "Num4", "Num5", "Num6", "Num+", "Num1", "Num2", "Num3", "Num0", "Num."]), (87, ["F11", "F12"]),
        ]
        return Dictionary(uniqueKeysWithValues: runs.flatMap { start, ids in ids.enumerated().map { (start + $0, $1) } })
    }()
    private static let extended = [28: "NumEnter", 29: "RCtrl", 53: "Num/", 56: "RAlt", 72: "Up", 73: "PgUp", 75: "Left", 77: "Right", 80: "Down", 81: "PgDn", 82: "Ins", 83: "Del", 91: "Win", 92: "Fn"]
}

/// Just enough to read a theme's zip from memory.
enum Zip {
    static func files(in data: Data) throws -> [(name: String, data: Data)] {
        let b = [UInt8](data)
        func n(_ at: Int, _ size: Int) throws -> Int {
            guard at >= 0, at + size <= b.count else { throw ThemeImport.Problem.notATheme }
            return (0..<size).reduce(0) { $0 | Int(b[at + $1]) << (8 * $1) }
        }
        // The list of files is at the end, behind a comment of at most 64 KB.
        guard b.count >= 22, let end = stride(from: b.count - 22, through: max(0, b.count - 22 - 65535), by: -1).first(where: { b[$0] == 0x50 && b[$0 + 1] == 0x4B && b[$0 + 2] == 5 && b[$0 + 3] == 6 })
        else { throw ThemeImport.Problem.notATheme }
        var at = try n(end + 16, 4), out: [(String, Data)] = [], total = 0
        for _ in 0..<min(try n(end + 10, 2), 200) {
            guard try n(at, 4) == 0x0201_4B50 else { throw ThemeImport.Problem.notATheme }
            let method = try n(at + 10, 2), packed = try n(at + 20, 4), size = try n(at + 24, 4), nameSize = try n(at + 28, 2), local = try n(at + 42, 4)
            guard at + 46 + nameSize <= b.count else { throw ThemeImport.Problem.notATheme }
            let name = String(decoding: b[(at + 46)..<(at + 46 + nameSize)], as: UTF8.self)
            at += 46 + nameSize + (try n(at + 30, 2)) + (try n(at + 32, 2))
            let start = local + 30 + (try n(local + 26, 2)) + (try n(local + 28, 2))
            total += size
            guard total <= 40_000_000, start + packed <= b.count else { throw ThemeImport.Problem.notATheme }
            guard size > 0 else { continue }
            let body = Array(b[start..<(start + packed)])
            switch method {
            case 0: out.append((name, Data(body)))
            case 8:
                // The size is fixed up front, so a file that lies about it can't grow past it.
                var plain = [UInt8](repeating: 0, count: size)
                guard compression_decode_buffer(&plain, size, body, body.count, nil, COMPRESSION_ZLIB) == size else { throw ThemeImport.Problem.notATheme }
                out.append((name, Data(plain)))
            default: throw ThemeImport.Problem.notATheme
            }
        }
        return out
    }
}
