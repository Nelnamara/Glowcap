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

    /// This model wants some effects split into several messages.
    var parts: Int { switch self { case .wave, .ripple: 3; case .quicksand: 2; default: 1 } }

    func commands(speed: UInt8, brightness: Int, color: RGB) -> [Command] {
        (0..<parts).map { i in
            .effect(self, speed: speed, brightness: UInt8(min(100, max(0, brightness))), color: color,
                    part: UInt8(parts - 1 - i), first: i == 0)
        }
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
    public var firmware: String
    /// The receiver's own version, when the answer came through it.
    public var receiver: String?
    /// The receiver answers for a sleeping keyboard with everything after its own version blank.
    public var asleep: Bool

    /// `reply` starts at the command byte (no report ID).
    init?(reply r: [UInt8], over kind: ConnectionKind = .receiver) {
        guard r.count > 13 else { return nil }
        effect = r[9]
        asleep = r[8...13].allSatisfy { $0 == 0 }
        // The keyboard says 1-6 and calls its first profile 6.
        profile = (1...6).contains(r[10]) ? Int(r[10]) % 6 : nil
        // Bytes 4-6 are the version of whatever is plugged in: the receiver, or the keyboard itself.
        let v = kind == .cable ? 4 : 11
        func version(at i: Int) -> String { String(format: "%X.%02X.%02X", r[i + 2], r[i + 1], r[i]) }
        firmware = version(at: v)
        receiver = kind == .receiver ? version(at: 4) : nil
    }
}

public struct PowerInfo: Equatable, Sendable {
    public var percent: Int
    public var sleep: UInt8
    public var charging: Bool

    init?(reply r: [UInt8]) {
        guard r.count > 8, r[5] <= 100 else { return nil }
        percent = Int(r[5]); sleep = r[6]; charging = r[8] == 1
    }
}
