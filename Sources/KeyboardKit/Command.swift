import Foundation

public struct RGB: Codable, Hashable, Sendable {
    public var r, g, b: UInt8
    public init(_ r: UInt8, _ g: UInt8, _ b: UInt8) { self.r = r; self.g = g; self.b = b }
    public init(hex: UInt32) { self.init(UInt8(hex >> 16 & 255), UInt8(hex >> 8 & 255), UInt8(hex & 255)) }
    public static let off = RGB(0, 0, 0)

    public func dimmed(_ percent: Int) -> RGB {
        let p = min(100, max(0, percent))
        return RGB(UInt8(Int(r) * p / 100), UInt8(Int(g) * p / 100), UInt8(Int(b) * p / 100))
    }
}

/// Effects the keyboard runs by itself. Raw values are the wire values.
public enum Effect: UInt8, Codable, CaseIterable, Sendable {
    case still = 0, breathing = 1, colorCycle = 2, reactive = 3, wave = 4
    case ripple = 5, starryNight = 6, quicksand = 7, current = 8, rain = 9
}

/// Every message this app is able to send. There is deliberately no way to send
/// arbitrary bytes: reset, calibration and firmware commands exist on this keyboard
/// and must never be reachable from here. Firmware updates have their own list, in `FirmwareUpdater`.
public enum Command: Equatable, Sendable {
    case readInfo
    case readPower
    case readLayout
    case readWheelMode
    /// Is the keyboard running its own lighting, or is a computer drawing it?
    case readOwnLighting
    /// The receiver ignores a computer's colors until this is on.
    case allowComputerLighting(Bool)
    /// `part` counts down to 0 for effects that are sent in several pieces.
    case effect(Effect, speed: UInt8, brightness: UInt8, color: RGB, part: UInt8, first: Bool)
    /// The TUF K1 and K5 have a handful of zones and their own arrangement of the same message.
    case zoneEffect(mode: UInt8, speed: UInt8, brightness: UInt8, rest: [UInt8])
    /// Colors by light number, at most `maxPaint` at a time. The first one takes the lights over.
    case paint([Light])
    case selectProfile(UInt8)
    case remap(from: UInt8, to: UInt16)
    /// Starts a combo that plays once per press. It does nothing until `save`.
    case beginCombo(key: UInt8)
    case comboSteps(key: UInt8, steps: [ComboStep], continued: Bool)
    case sleepAfter(UInt8)
    /// Writes the active profile to the keyboard's flash memory.
    case save

    public enum ComboStep: Equatable, Sendable {
        case press(UInt8), release(UInt8), end
        var bytes: [UInt8] {
            switch self {
            case .press(let k): [k, 2, 0, 0]
            case .release(let k): [k, 1, 0, 0]
            case .end: [0xFF, 0, 0, 0]
            }
        }
    }

    public static let maxComboSteps = 4

    public struct Light: Equatable, Sendable {
        var id: UInt8, color: RGB
    }
    /// One more would not fit the receiver's report.
    static let maxPaint = 14

    /// The keyboard repeats the first two bytes of what it was sent. Only to a paint message it may say 82 instead of 81.
    func isAnswered(by reply: [UInt8]) -> Bool {
        let sent = bytes
        guard reply.count > 1, reply[0] == sent[0] else { return false }
        if case .paint = self { return reply[1] == 0x81 || reply[1] == 0x82 }
        return reply[1] == sent[1]
    }

    /// Message bytes, without the report ID.
    public var bytes: [UInt8] {
        switch self {
        case .readInfo: return [0x12, 0x00]
        case .readPower: return [0x12, 0x01]
        case .readLayout: return [0x12, 0x12]
        case .readWheelMode: return [0x22, 0x01]
        case .readOwnLighting: return [0x12, 0x08]
        case .allowComputerLighting(let on): return [0x73, 0, 0, 0, on ? 1 : 0]
        case .effect(let effect, let speed, let brightness, let c, let part, let first):
            var b: [UInt8] = [0x51, 0x2C, effect.rawValue, part]
            guard first else { return b }
            let ownColors = effect.usesOwnColors
            b += [speed, min(100, brightness), ownColors ? 1 : 0, 0, 2]
            if !ownColors { b += [c.r, c.g, c.b] }
            return b
        case .zoneEffect(let mode, let speed, let brightness, let rest): return [0x51, 0x2C, mode, 0, speed, min(100, brightness), 0, 0] + rest
        case .paint(let lights):
            precondition(lights.count <= Self.maxPaint)
            return [0xC0, 0x81, UInt8(lights.count), 0] + lights.flatMap { [$0.id, $0.color.r, $0.color.g, $0.color.b] }
        case .selectProfile(let n): return [0x51, 0x00, 0, 0, n]
        case .remap(let from, let to): return [0x51, 0x20, from, 0, UInt8(to & 0xFF), UInt8(to >> 8)]
        case .beginCombo(let key):
            // 1 plays once. 2, which g-helper sends, repeats every 8 ms for as long as the key is down.
            return [0x51, 0x18, 1, 0, key]
        case .comboSteps(let key, let steps, let continued):
            precondition(steps.count <= Self.maxComboSteps)
            return [0x53, key, UInt8(steps.count), continued ? 1 : 0] + steps.flatMap(\.bytes)
        case .sleepAfter(let v): return [0x51, 0x38, 0, 0, v]
        case .save: return [0x50, 0x55]
        }
    }
}

public extension Effect {
    /// These pick their own colors on the keyboard; a color sent with them is ignored.
    var usesOwnColors: Bool { [.colorCycle, .wave, .ripple, .quicksand].contains(self) }

    /// Newer models want some effects split into several messages.
    var parts: Int { switch self { case .wave, .ripple: 3; case .quicksand: 2; default: 1 } }
}

public extension KeyboardModel {
    func commands(for effect: Effect, brightness: Int, color c: RGB) -> [Command] {
        let level = UInt8(min(100, max(0, brightness)))
        guard lighting == .zones else {
            let parts = splitsEffects ? effect.parts : 1
            return (0..<parts).map { .effect(effect, speed: speed, brightness: level, color: c, part: UInt8(parts - 1 - $0), first: $0 == 0) }
        }
        guard effect == .wave else { return [.zoneEffect(mode: effect.rawValue, speed: speed, brightness: level, rest: [c.r, c.g, c.b])] }
        let rainbow = [0xFF0000, 0xFFFF00, 0x00FF00, 0x0000FF, 0xFF00FF].enumerated().map { i, hex -> [UInt8] in
            let c = RGB(hex: UInt32(hex)); return [UInt8(i + 1), c.r, c.g, c.b]
        }
        // The K1 numbers its wave differently and wants the last color first.
        guard id == "k1" else { return [.zoneEffect(mode: effect.rawValue, speed: speed, brightness: level, rest: [5] + rainbow.flatMap { $0 })] }
        return [rainbow[4], rainbow[..<4].flatMap { $0 }].map { .zoneEffect(mode: 3, speed: speed, brightness: level, rest: [0] + $0) }
    }
}

public enum Combo {
    /// Presses every key in order, then releases them in reverse.
    public static func commands(on key: UInt8, keys: [UInt8]) -> [Command] {
        let steps = keys.map(Command.ComboStep.press) + keys.reversed().map(Command.ComboStep.release) + [.end]
        let chunks = stride(from: 0, to: steps.count, by: Command.maxComboSteps).map {
            Array(steps[$0..<min($0 + Command.maxComboSteps, steps.count)])
        }
        return [.beginCombo(key: key)] + chunks.enumerated().map {
            .comboSteps(key: key, steps: $0.element, continued: $0.offset > 0)
        }
    }
}

public struct KeyboardInfo: Equatable, Sendable {
    public var effect: UInt8
    /// 0-5, or nil when the reply makes no sense.
    public var profile: Int?
    /// Empty when it isn't known where this model keeps it.
    public var firmware: String
    /// The receiver's own version, when the answer came through it.
    public var receiver: String?
    /// The receiver answers for a sleeping keyboard with everything after its own version blank.
    public var asleep: Bool

    /// `reply` starts at the command byte (no report ID).
    /// `omni` is ASUS's shared receiver, which tells its own version too.
    init?(reply r: [UInt8], over kind: ConnectionKind = .receiver, omni: Bool = true, style: VersionStyle = .newer) {
        guard r.count > 13 else { return nil }
        effect = r[9]
        // On the cable a keyboard always answers for itself, and some models leave these blank.
        asleep = kind == .receiver && r[8...13].allSatisfy { $0 == 0 }
        // The keyboard says 1-6 and calls its first profile 6.
        profile = (1...6).contains(r[10]) ? Int(r[10]) % 6 : nil
        // Bytes 4-6 are the version of whatever is plugged in: the receiver, or the keyboard itself.
        func version(_ a: Int, _ b: Int, _ c: Int) -> String { String(format: "%X.%02X.%02X", r[a], r[b], r[c]) }
        firmware = kind == .receiver ? (style == .newer ? version(13, 12, 11) : "") : style == .newer ? version(6, 5, 4) : version(5, 6, 7)
        receiver = kind == .receiver && omni ? version(6, 5, 4) : nil
    }
}

public struct PowerInfo: Equatable, Sendable {
    public var percent: Int
    public var sleep: UInt8
    public var charging: Bool

    init?(reply r: [UInt8], percentAt p: Int = 5) {
        guard r.count > max(8, p), r[p] <= 100 else { return nil }
        percent = Int(r[p]); sleep = r[6]; charging = r[8] == 1
    }
}
