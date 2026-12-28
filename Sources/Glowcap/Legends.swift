import Carbon
import KeyboardKit

/// What is printed on a European keyboard differs per country, and it doesn't say which one it is.
/// The Mac's own input language is the best guess.
enum Legends {
    private static let codes: [String: Int] = [
        "A": kVK_ANSI_A, "B": kVK_ANSI_B, "C": kVK_ANSI_C, "D": kVK_ANSI_D, "E": kVK_ANSI_E, "F": kVK_ANSI_F, "G": kVK_ANSI_G, "H": kVK_ANSI_H, "I": kVK_ANSI_I,
        "J": kVK_ANSI_J, "K": kVK_ANSI_K, "L": kVK_ANSI_L, "M": kVK_ANSI_M, "N": kVK_ANSI_N, "O": kVK_ANSI_O, "P": kVK_ANSI_P, "Q": kVK_ANSI_Q, "R": kVK_ANSI_R,
        "S": kVK_ANSI_S, "T": kVK_ANSI_T, "U": kVK_ANSI_U, "V": kVK_ANSI_V, "W": kVK_ANSI_W, "X": kVK_ANSI_X, "Y": kVK_ANSI_Y, "Z": kVK_ANSI_Z,
        "1": kVK_ANSI_1, "2": kVK_ANSI_2, "3": kVK_ANSI_3, "4": kVK_ANSI_4, "5": kVK_ANSI_5, "6": kVK_ANSI_6, "7": kVK_ANSI_7, "8": kVK_ANSI_8, "9": kVK_ANSI_9, "0": kVK_ANSI_0,
        "-": kVK_ANSI_Minus, "=": kVK_ANSI_Equal, "[": kVK_ANSI_LeftBracket, "]": kVK_ANSI_RightBracket, ";": kVK_ANSI_Semicolon, "'": kVK_ANSI_Quote,
        ",": kVK_ANSI_Comma, ".": kVK_ANSI_Period, "/": kVK_ANSI_Slash, "#": kVK_ANSI_Backslash, "`": kVK_ISO_Section, "<": kVK_ANSI_Grave,
    ]

    @MainActor static func current() -> [String: String] { TISCopyCurrentKeyboardLayoutInputSource().map { read($0.takeRetainedValue()) } ?? [:] }

    @MainActor static func read(_ source: TISInputSource) -> [String: String] {
        guard let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return [:] }
        let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
        return data.withUnsafeBytes { bytes in
            let layout = bytes.bindMemory(to: UCKeyboardLayout.self).baseAddress!
            return codes.compactMapValues { code in
                var dead: UInt32 = 0, count = 0, out = [UniChar](repeating: 0, count: 4)
                // 41 is Apple's number for a European keyboard, whatever is plugged in now.
                guard UCKeyTranslate(layout, UInt16(code), UInt16(kUCKeyActionDisplay), 0, 41, OptionBits(kUCKeyTranslateNoDeadKeysMask), &dead, 4, &count, &out) == noErr else { return nil }
                let s = String(utf16CodeUnits: out, count: count).trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters))
                // "ß" would become "SS".
                return s.isEmpty ? nil : s.uppercased().count == 1 ? s.uppercased() : s
            }
        }
    }
}
