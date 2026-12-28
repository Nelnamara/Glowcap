import Foundation
import IOKit.hid

/// An ASUS device that looks like a keyboard but isn't on the list. Read from what macOS already knows; nothing is opened.
public struct UnknownKeyboard: Equatable, Sendable {
    public let product: Int
    public let name: String
    /// Usage page, usage and report sizes of each interface: what it takes to add the model.
    public let interfaces: [String]

    /// Mice show a keyboard interface as well, for their side buttons.
    private static let mice = ["mouse", "gladius", "keris", "harpe", "chakram", "pugio", "spatha", "impact", "balteus", "carry", "gaming m", "receiver", "omni", "dongle"]

    public static func find() -> UnknownKeyboard? {
        let known = Set(KeyboardModel.all.flatMap { $0.cable + $0.dongle } + [FirmwareTarget.keyboard, .receiver].flatMap { [$0.product, $0.bootloader] })
        return scan().filter { p, f in f.types && !known.contains(p) && !mice.contains(where: f.name.lowercased().contains) }
            .min { $0.key < $1.key }.map { UnknownKeyboard(product: $0.key, name: $0.value.name, interfaces: $0.value.interfaces.sorted()) }
    }

    /// The same details for a device that is on the list, for a report about it.
    public static func interfaces(of product: Int) -> [String] { scan()[product]?.interfaces.sorted() ?? [] }

    private static func scan() -> [Int: (name: String, interfaces: [String], types: Bool)] {
        let match = IOServiceMatching(kIOHIDDeviceKey) as NSMutableDictionary
        match[kIOHIDVendorIDKey] = KeyboardConnection.vendor
        var list: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, match, &list) == KERN_SUCCESS else { return [:] }
        defer { IOObjectRelease(list) }
        var found: [Int: (name: String, interfaces: [String], types: Bool)] = [:]
        while case let s = IOIteratorNext(list), s != 0 {
            defer { IOObjectRelease(s) }
            func value(_ key: String) -> Any? { IORegistryEntryCreateCFProperty(s, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() }
            func number(_ key: String) -> Int { value(key) as? Int ?? 0 }
            let page = number(kIOHIDPrimaryUsagePageKey), usage = number(kIOHIDPrimaryUsageKey), product = number(kIOHIDProductIDKey)
            var f = found[product] ?? (value(kIOHIDProductKey) as? String ?? "", [], false)
            f.interfaces.append(String(format: "%04X/%02X in %d out %d feature %d", page, usage, number(kIOHIDMaxInputReportSizeKey), number(kIOHIDMaxOutputReportSizeKey), number(kIOHIDMaxFeatureReportSizeKey)))
            f.types = f.types || page == kHIDPage_GenericDesktop && usage == kHIDUsage_GD_Keyboard
            found[product] = f
        }
        return found
    }
}
