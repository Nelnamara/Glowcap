import Foundation
import KeyboardKit

struct Profile: Codable, Equatable {
    var name: String
    /// nil means the app has never changed this profile's lighting, so the keyboard's own stays.
    var lighting: Lighting?
    var colors: [String: RGB] = [:]
    /// Moves your own colors. nil keeps them still.
    var motion: Motion?
    var effectColor = RGB(hex: 0xFF8A1F)
    var brightness = 100
    var jobs: [String: Job] = [:]
    /// Keys put back to normal since the last save. They have no job, but the keyboard still has to hear about them.
    var resets: Set<String>?

    var changedKeys: Set<String> { Set(jobs.keys).union(resets ?? []) }

    mutating func give(_ job: Job?, to ids: Set<String>) {
        for id in ids { jobs[id] = job }
        resets = job == nil ? (resets ?? []).union(ids) : resets?.subtracting(ids)
    }

    enum Lighting: Codable, Equatable, Hashable {
        case myColors
        case effect(Effect)
    }
}

struct Theme: Codable, Equatable, Identifiable {
    var id = UUID()
    var name: String
    var colors: [String: RGB]
    var motion: Motion?
}

/// What "Export" writes: one theme or many. A PaintDeck backup reads as one too, because it also keeps its themes under `themes`.
struct ThemeFile: Codable {
    var kind = "PaintDeck themes"
    var version = 1
    var themes: [Theme]

    private struct Incoming: Decodable { var themes: [Theme] }

    /// Themes with at least one key this keyboard has. Keys it doesn't have are left out.
    static func read(_ data: Data) throws -> [Theme] {
        let known = Set(ScopeII96.keys.map(\.id))
        return try JSONDecoder().decode(Incoming.self, from: data).themes.compactMap { t in
            let colors = t.colors.filter { known.contains($0.key) }
            return colors.isEmpty ? nil : Theme(name: t.name, colors: colors, motion: t.motion?.kind == .layers && t.motion?.layers?.isReasonable != true ? nil : t.motion)
        }
    }

    static func data(_ themes: [Theme]) throws -> Data {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try e.encode(ThemeFile(themes: themes))
    }
}

/// What turning the wheel does in its custom mode.
enum WheelAction: String, Codable, CaseIterable {
    case themes, profiles, effects
    var title: String { rawValue.capitalized }
}

struct Library: Codable, Equatable {
    var version = 1
    var profiles = (1...6).map { Profile(name: "Profile \($0)") }
    var themes: [Theme] = []
    /// Set once the ready-made themes have been added.
    var starters: Int?
    var batteryAlert = 0
    /// nil leaves the wheel's custom mode alone.
    var wheelAction: WheelAction?
    /// Profiles with changes that are not in the keyboard's own memory yet.
    var unsaved: Set<Int> = []

    /// Adds themes, skipping exact copies and numbering names that are taken. Returns how many were new.
    mutating func add(_ incoming: [Theme]) -> Int {
        let before = themes.count
        for t in incoming where !themes.contains(where: { $0.name == t.name && $0.colors == t.colors && $0.motion == t.motion }) {
            var new = t, n = 2
            while themes.contains(where: { $0.name == new.name }) { new.name = "\(t.name) \(n)"; n += 1 }
            themes.append(new)
        }
        return themes.count - before
    }

    static let folder = URL.applicationSupportDirectory.appending(path: "PaintDeck")
    static let file = folder.appending(path: "library.json")

    static func load(from url: URL = file) throws -> Library {
        let lib = try JSONDecoder().decode(Library.self, from: Data(contentsOf: url))
        guard lib.profiles.count == 6 else { throw CocoaError(.fileReadCorruptFile) }
        return lib
    }

    func write(to url: URL = file) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        try e.encode(self).write(to: url, options: .atomic)
    }
}

extension Effect {
    static let shown: [Effect] = [.still, .breathing, .colorCycle, .wave, .ripple, .reactive, .starryNight, .rain]
    var title: String {
        switch self {
        case .still: "Static"; case .breathing: "Breathing"; case .colorCycle: "Color cycle"; case .reactive: "Reactive"
        case .wave: "Wave"; case .ripple: "Ripple"; case .starryNight: "Starry night"; case .quicksand: "Quicksand"
        case .current: "Current"; case .rain: "Rain"
        }
    }
}
