import Foundation

/// How a keyboard sends its version: which reply bytes, first to last.
enum VersionStyle: Sendable { case newer, older }

/// One ASUS keyboard: how to find it and what it can do.
public struct KeyboardModel: Identifiable, Sendable {
    public enum Lighting: Sendable {
        /// The standard lamp array, proven on the Scope II 96.
        case lampArray
        /// Colors by light number in ASUS's own message.
        case direct
        /// A handful of zones: only built-in effects.
        case zones
    }

    public let id: String
    public let name: String
    /// USB product numbers: on the cable, on a receiver of its own, and as ASUS's shared Omni receiver lists it.
    public let cable: [Int]
    public var dongle: [Int] = []
    public var omni: Int?
    let plan: BoardPlan
    public var lighting = Lighting.direct
    /// Where the battery's percentage is in the answer. nil without a battery, or when nobody knows.
    public var battery: Int?
    /// Newer models take wave, ripple and quicksand in several pieces.
    public var splitsEffects = false
    /// The value for normal speed. The scale differs between generations.
    public var speed: UInt8 = 30
    var version = VersionStyle.newer
    /// Has the wheel with four modes and announces what it does.
    public var hasWheel = false
    /// Someone has used Glowcap with a real one.
    public var tried = false

    public var canPaint: Bool { lighting != .zones }
    /// Only this one's update has been checked byte by byte.
    public var installsFirmware: Bool { id == "scope2-96" }
    public var effects: [Effect] { lighting == .zones ? [.still, .breathing, .colorCycle, .wave] : [.still, .breathing, .colorCycle, .wave, .ripple, .reactive, .starryNight, .rain] }

    public func board(iso: Bool) -> Board { Board.all[iso ? plan.id + "-iso" : plan.id]! }
    /// The measured lamp numbers are for the American shape.
    func usesLampArray(iso: Bool) -> Bool { lighting == .lampArray && !iso }

    public static let scopeII96 = KeyboardModel(id: "scope2-96", name: "Strix Scope II 96", cable: [0x1AAE], omni: 0x1AB0, plan: Board.scope96, lighting: .lampArray, battery: 5, splitsEffects: true, hasWheel: true, tried: true)

    public static let all: [KeyboardModel] = [
        scopeII96,
        KeyboardModel(id: "scope2-96-rx", name: "Strix Scope II 96 RX", cable: [0x1B78], omni: 0x1B7A, plan: Board.scope96RX, battery: 5, splitsEffects: true, hasWheel: true),
        KeyboardModel(id: "scope2", name: "Strix Scope II", cable: [0x1AB3], plan: Board.scopeII, splitsEffects: true),
        KeyboardModel(id: "scope2-rx", name: "Strix Scope II RX", cable: [0x1AB5], plan: Board.scopeII, splitsEffects: true),
        KeyboardModel(id: "azoth", name: "Azoth", cable: [0x1A83], dongle: [0x1A85], omni: 0x1A85, plan: Board.azoth, battery: 5, splitsEffects: true),
        KeyboardModel(id: "azoth-x", name: "Azoth X", cable: [0x1C24], dongle: [0x1C25], plan: Board.azoth, battery: 5, splitsEffects: true),
        KeyboardModel(id: "azoth-extreme", name: "Azoth Extreme", cable: [0x1B3F], omni: 0x1B42, plan: Board.azoth, battery: 5, splitsEffects: true),
        KeyboardModel(id: "azoth-extreme-se", name: "Azoth Extreme SE", cable: [0x1CEF], omni: 0x1CF1, plan: Board.azoth, battery: 5, splitsEffects: true),
        KeyboardModel(id: "falchion", name: "Falchion", cable: [0x193C], dongle: [0x193E], plan: Board.falchion, battery: 10, version: .older),
        KeyboardModel(id: "falchion-rx-lp", name: "Falchion RX Low Profile", cable: [0x1B04], omni: 0x1B06, plan: Board.falchionRX, battery: 10, splitsEffects: true),
        KeyboardModel(id: "falchion-ace", name: "Falchion Ace", cable: [0x1A64], plan: Board.falchion),
        KeyboardModel(id: "falchion-ace-hfx", name: "Falchion Ace HFX", cable: [0x1B7E], plan: Board.falchionRX, splitsEffects: true),
        KeyboardModel(id: "falchion-ace-75", name: "Falchion Ace 75 HE", cable: [0x1C7D], plan: Board.ace75, splitsEffects: true),
        KeyboardModel(id: "scope", name: "Strix Scope", cable: [0x18F8], plan: Board.flareII, version: .older),
        KeyboardModel(id: "scope-rx", name: "Strix Scope RX", cable: [0x1951], plan: Board.flareII, version: .older),
        KeyboardModel(id: "scope-rx-eva", name: "Strix Scope RX EVA Edition", cable: [0x1A55], plan: Board.flareII, version: .older),
        KeyboardModel(id: "scope-rx-eva02", name: "Strix Scope RX EVA-02 Edition", cable: [0x1B12], plan: Board.flareII, version: .older),
        KeyboardModel(id: "scope-nx", name: "Strix Scope NX Wireless Deluxe", cable: [0x19F6], dongle: [0x19F8], plan: Board.flareII),
        KeyboardModel(id: "scope-tkl", name: "Strix Scope TKL", cable: [0x190C, 0x1954], plan: Board.scopeTKL, version: .older),
        KeyboardModel(id: "scope-nx-tkl", name: "Strix Scope NX TKL Moonlight White", cable: [0x19D0], plan: Board.scopeTKL, version: .older),
        KeyboardModel(id: "scope-rx-tkl", name: "Strix Scope RX TKL Wireless Deluxe", cable: [0x1A05], dongle: [0x1A07], plan: Board.scopeTKL, battery: 5, version: .older),
        KeyboardModel(id: "flare", name: "Strix Flare", cable: [0x1875, 0x18AF, 0x18CF], plan: Board.flare, speed: 8, version: .older),
        KeyboardModel(id: "flare2", name: "Strix Flare II", cable: [0x19FE], plan: Board.flareII, version: .older),
        KeyboardModel(id: "flare2-animate", name: "Strix Flare II Animate", cable: [0x19FC], plan: Board.flareIIAnimate),
        KeyboardModel(id: "claymore2", name: "Claymore II", cable: [0x196B], plan: Board.claymoreII, battery: 5, speed: 8, version: .older),
        KeyboardModel(id: "k1", name: "TUF Gaming K1", cable: [0x1945], plan: Board.tufK7, lighting: .zones, speed: 1, version: .older),
        KeyboardModel(id: "k3", name: "TUF Gaming K3", cable: [0x194B], plan: Board.tufK7, speed: 8),
        KeyboardModel(id: "k3-gen2", name: "TUF Gaming K3 Gen II", cable: [0x1B30, 0x1C60, 0x1C5E], plan: Board.k3gen2, speed: 8),
        KeyboardModel(id: "k5", name: "TUF Gaming K5", cable: [0x1899], plan: Board.tufK7, lighting: .zones, version: .older),
        KeyboardModel(id: "k7", name: "TUF Gaming K7", cable: [0x18AA], plan: Board.tufK7, speed: 8, version: .older),
        KeyboardModel(id: "tx98", name: "TUF Gaming TX98", cable: [0x1B3A], plan: Board.k3gen2, speed: 8),
    ]
    public static func with(id: String?) -> KeyboardModel? { all.first { $0.id == id } }
}
