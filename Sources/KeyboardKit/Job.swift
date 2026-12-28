import Foundation

/// What a key does when it isn't doing its normal thing.
public enum Job: Codable, Hashable, Sendable {
    case key(String)
    case media(Media)
    case mouse(Mouse)
    case combo([String])

    public enum Media: String, Codable, CaseIterable, Sendable {
        case playPause, next, previous, stop, mute, volumeUp, volumeDown
        var code: UInt16 {
            switch self {
            case .playPause: 0xB7; case .stop: 0xB6; case .next: 0xB5; case .previous: 0xB4
            case .mute: 0xB8; case .volumeUp: 0xBB; case .volumeDown: 0xBC
            }
        }
        public var title: String {
            switch self {
            case .playPause: "Play or pause"; case .stop: "Stop"; case .next: "Next track"; case .previous: "Previous track"
            case .mute: "Mute"; case .volumeUp: "Volume up"; case .volumeDown: "Volume down"
            }
        }
        var short: String {
            switch self {
            case .playPause: "Play"; case .stop: "Stop"; case .next: "Next"; case .previous: "Prev"
            case .mute: "Mute"; case .volumeUp: "Vol+"; case .volumeDown: "Vol−"
            }
        }
    }

    public enum Mouse: String, Codable, CaseIterable, Sendable {
        case left, right, middle, scrollUp, scrollDown
        var code: UInt16 {
            switch self { case .left: 0x01F0; case .right: 0x01F1; case .middle: 0x01F2; case .scrollUp: 0x01E8; case .scrollDown: 0x01E9 }
        }
        public var title: String {
            switch self {
            case .left: "Left click"; case .right: "Right click"; case .middle: "Middle click"
            case .scrollUp: "Scroll up"; case .scrollDown: "Scroll down"
            }
        }
        var short: String {
            switch self { case .left: "Click"; case .right: "R clk"; case .middle: "M clk"; case .scrollUp: "Scr ↑"; case .scrollDown: "Scr ↓" }
        }
    }

    public static let screenshot = Job.combo(["Win", "LShift", "4"])
    public static let copy = Job.combo(["Win", "C"])
    public static let paste = Job.combo(["Win", "V"])
    private static let named: [Job: (String, String)] = [
        .screenshot: ("Screenshot", "Shot"), .copy: ("Copy", "Copy"), .paste: ("Paste", "Paste"),
    ]
    private static let symbols = ["LCtrl": "⌃", "RCtrl": "⌃", "LAlt": "⌥", "RAlt": "⌥", "LShift": "⇧", "RShift": "⇧", "Win": "⌘"]

    /// In the words printed on that keyboard.
    public func title(on board: Board) -> String {
        if let n = Self.named[self] { return n.0 }
        return switch self {
        case .key(let id): board.name(id)
        case .media(let m): m.title
        case .mouse(let m): m.title
        case .combo(let ids): ids.map { Self.symbols[$0] ?? board.label($0) }.joined()
        }
    }

    public func short(on board: Board) -> String {
        if let n = Self.named[self] { return n.1 }
        return switch self {
        case .key(let id): board.label(id)
        case .media(let m): m.short
        case .mouse(let m): m.short
        case .combo: title(on: board)
        }
    }

    /// Messages that give `key` this job; nil job puts the key back to normal.
    public static func commands(for key: PhysicalKey, job: Job?) -> [Command] {
        guard let code = key.code else { return [] }
        switch job {
        case nil: return [.remap(from: code, to: UInt16(code))]
        case .key(let id): return KeyInfo.byID[id]?.code.map { [.remap(from: code, to: UInt16($0))] } ?? []
        case .media(let m): return [.remap(from: code, to: m.code)]
        case .mouse(let m): return [.remap(from: code, to: m.code)]
        case .combo(let ids): return Combo.commands(on: code, keys: ids.compactMap { KeyInfo.byID[$0]?.code })
        }
    }
}
