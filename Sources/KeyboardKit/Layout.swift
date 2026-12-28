import Foundation

/// One physical key. Positions are millimetres and come from the keyboard's own
/// lamp report; `code` is the keyboard's own number for the key, not a HID usage.
public struct PhysicalKey: Identifiable, Hashable, Sendable {
    public let id: String
    public let label: String
    public let name: String
    public let x, y, w, h: Double
    /// nil when the key cannot be reassigned.
    public let code: UInt8?
    /// The tall Enter on European keyboards is this much wider to the left in its upper half, in key widths.
    public var overhang = 0.0
}

/// The Scope II 96, measured. Ready-made and imported themes are made on this one and fitted to the others.
public enum ScopeII96 {
    public static let width = 377.23, height = 131.43, pitch = 19.05

    private static func k(_ label: String, _ x: Double, _ y: Double, _ code: UInt8?,
                          w: Double = 1, h: Double = 1, id: String? = nil, name: String? = nil) -> PhysicalKey {
        PhysicalKey(id: id ?? label, label: label, name: name ?? label, x: x, y: y, w: w, h: h, code: code)
    }

    public static let keys: [PhysicalKey] = [
        k("Esc", 13, 13, 0x6E, name: "Escape"),
        k("F1", 32, 13, 0x70), k("F2", 51, 13, 0x71), k("F3", 70, 13, 0x72), k("F4", 89, 13, 0x73),
        k("F5", 108, 13, 0x74), k("F6", 127, 13, 0x75), k("F7", 146, 13, 0x76), k("F8", 165, 13, 0x77),
        k("F9", 184, 13, 0x78), k("F10", 204, 13, 0x79), k("F11", 223, 13, 0x7A), k("F12", 242, 13, 0x7B),
        k("Ins", 261, 13, 0x4B, name: "Insert"), k("Del", 280, 13, 0x4C, name: "Delete"),
        k("PgUp", 299, 13, 0x55, name: "Page Up"), k("PgDn", 318, 13, 0x56, name: "Page Down"),
        k("", 341, 13, nil, id: "button", name: "the button light"),

        k("`", 13, 37, 0x01), k("1", 32, 37, 0x02), k("2", 51, 37, 0x03), k("3", 70, 37, 0x04),
        k("4", 89, 37, 0x05), k("5", 108, 37, 0x06), k("6", 127, 37, 0x07), k("7", 146, 37, 0x08),
        k("8", 165, 37, 0x09), k("9", 184, 37, 0x0A), k("0", 204, 37, 0x0B), k("-", 223, 37, 0x0C),
        k("=", 242, 37, 0x0D), k("Back", 270, 37, 0x0F, w: 2, name: "Backspace"),
        k("Num", 306, 37, 0x5A, id: "NumLock", name: "Num Lock"), k("/", 325, 37, 0x5F, id: "Num/", name: "Keypad /"),
        k("*", 344, 37, 0x64, id: "Num*", name: "Keypad *"), k("−", 363, 37, 0x69, id: "Num-", name: "Keypad −"),

        k("Tab", 18, 56, 0x10, w: 1.5), k("Q", 42, 56, 0x11), k("W", 61, 56, 0x12), k("E", 80, 56, 0x13),
        k("R", 99, 56, 0x14), k("T", 118, 56, 0x15), k("Y", 137, 56, 0x16), k("U", 156, 56, 0x17),
        k("I", 175, 56, 0x18), k("O", 194, 56, 0x19), k("P", 213, 56, 0x1A), k("[", 232, 56, 0x1B),
        k("]", 251, 56, 0x1C), k("\\", 275, 56, 0x1D, w: 1.5),
        k("7", 306, 56, 0x5B, id: "Num7", name: "Keypad 7"), k("8", 325, 56, 0x60, id: "Num8", name: "Keypad 8"),
        k("9", 344, 56, 0x65, id: "Num9", name: "Keypad 9"), k("+", 363, 66, 0x6A, h: 1.92, id: "Num+", name: "Keypad +"),

        k("Caps", 20, 75, 0x1E, w: 1.75, name: "Caps Lock"), k("A", 46, 75, 0x1F), k("S", 65, 75, 0x20),
        k("D", 84, 75, 0x21), k("F", 104, 75, 0x22), k("G", 123, 75, 0x23), k("H", 142, 75, 0x24),
        k("J", 161, 75, 0x25), k("K", 180, 75, 0x26), k("L", 199, 75, 0x27), k(";", 218, 75, 0x28),
        k("'", 237, 75, 0x29), k("Enter", 268, 75, 0x2B, w: 2.25),
        k("4", 306, 75, 0x5C, id: "Num4", name: "Keypad 4"), k("5", 325, 75, 0x61, id: "Num5", name: "Keypad 5"),
        k("6", 344, 75, 0x66, id: "Num6", name: "Keypad 6"),

        k("Shift", 25, 94, 0x2C, w: 2.25, id: "LShift", name: "Left Shift"), k("Z", 56, 94, 0x2E), k("X", 75, 94, 0x2F),
        k("C", 94, 94, 0x30), k("V", 113, 94, 0x31), k("B", 132, 94, 0x32), k("N", 151, 94, 0x33),
        k("M", 170, 94, 0x34), k(",", 189, 94, 0x35), k(".", 208, 94, 0x36), k("/", 227, 94, 0x37),
        k("Shift", 253, 94, 0x39, w: 1.75, id: "RShift", name: "Right Shift"), k("↑", 283, 98, 0x53, id: "Up", name: "Up arrow"),
        k("1", 306, 94, 0x5D, id: "Num1", name: "Keypad 1"), k("2", 325, 94, 0x62, id: "Num2", name: "Keypad 2"),
        k("3", 344, 94, 0x67, id: "Num3", name: "Keypad 3"), k("Ent", 363, 103, 0x6C, h: 1.92, id: "NumEnter", name: "Keypad Enter"),

        k("Ctrl", 15, 113, 0x3A, w: 1.25, id: "LCtrl", name: "Left Ctrl"), k("Win", 39, 113, 0x3B, w: 1.25, name: "Win (Command)"),
        k("Alt", 63, 113, 0x3C, w: 1.25, id: "LAlt", name: "Left Alt (Option)"),
        k("Space", 134, 113, 0x3D, w: 6.25),
        k("Alt", 203, 113, 0x3E, id: "RAlt", name: "Right Alt (Option)"), k("Fn", 222, 113, nil),
        k("Ctrl", 241, 113, 0x40, id: "RCtrl", name: "Right Ctrl"),
        k("←", 264, 117, 0x4F, id: "Left", name: "Left arrow"), k("↓", 283, 117, 0x54, id: "Down", name: "Down arrow"),
        k("→", 302, 117, 0x59, id: "Right", name: "Right arrow"),
        k("0", 325, 113, 0x63, id: "Num0", name: "Keypad 0"), k(".", 344, 113, 0x68, id: "Num.", name: "Keypad ."),
    ]

    /// Standard lamp numbers for each key, in the order of `keys`.
    static let lamps: [[UInt8]] = [[0], [1], [2], [3], [4], [5], [6], [7], [8], [9], [10], [11], [12], [13], [14], [15], [16], [17], [18], [19], [20], [21], [22], [23], [24], [25], [26], [27], [28], [29], [30], [31], [32], [33], [34], [35], [36], [37], [38], [39], [40], [41], [42], [43], [44], [45], [46], [47], [48], [49], [50], [51], [52], [53], [54], [55], [56], [57], [58], [59], [60], [61], [62], [63], [64], [65], [66], [67], [68], [69], [70], [71], [72], [73], [74], [75], [76], [77], [78], [79], [80], [81], [82], [83], [84], [85], [86], [87], [88], [89], [90, 91, 92], [93], [94], [95], [96], [97], [98], [99], [100]]
    public static let lampsByID = Dictionary(uniqueKeysWithValues: zip(keys.map(\.id), lamps))

    public static let byID = Dictionary(uniqueKeysWithValues: keys.map { ($0.id, $0) })
}
