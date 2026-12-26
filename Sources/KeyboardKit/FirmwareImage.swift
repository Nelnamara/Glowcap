import Foundation

/// One of the two devices whose firmware can be replaced. The numbers are the ones ASUS's own updater uses.
public struct FirmwareTarget: Equatable, Sendable {
    public let name: String
    /// USB product numbers: in normal use, and while it waits for an update.
    public let product: Int, bootloader: Int
    /// Where it listens in normal use.
    let page: Int, reportID: UInt8
    /// The part of memory that gets replaced. The bootloader lies outside it and is never written.
    public let start: Int, size: Int
    /// How ASUS's package describes it. An update described any other way is refused.
    public let section: String, layout: String

    public static let keyboard = FirmwareTarget(name: "keyboard", product: 0x1AAE, bootloader: 0x1AAF, page: 0xFF00, reportID: 0, start: 112 << 10, size: 200 << 10,
                                                section: "Device FW Info", layout: "m 1AAE 1AAF 112 200 FF00 FF00 4")
    public static let receiver = FirmwareTarget(name: "receiver", product: 0x1ACE, bootloader: 0x1ACF, page: 0xFF02, reportID: 2, start: 48 << 10, size: 64 << 10,
                                                section: "Omni FW Info", layout: "m 1ACE 1ACF 48 64 FF02 FF00 4")
    static let pageSize = 4096
}

/// A firmware file that has passed every check that can be made without the device.
public struct FirmwareImage: Sendable {
    public enum Problem: Error, Equatable { case tooShort, damaged, notAProgram, wrongDevice, wrongVersion }

    public let target: FirmwareTarget
    public let version: String
    let program: [UInt8]

    /// `version` is written the way ASUS does, such as 7.00.08.
    public init(file: [UInt8], for target: FirmwareTarget, version: String) throws {
        guard file.count >= target.start + target.size else { throw Problem.tooShort }
        let program = Array(file[target.start..<target.start + target.size])
        // The same sum the bootloader makes before it starts a program.
        let sum = Self.sum(program)
        guard sum != 0, sum == Self.word(program, program.count - 4) else { throw Problem.damaged }
        let stack = Self.word(program, 0), entry = Int(Self.word(program, 4))
        guard (0x2000_0000..<0x2010_0000).contains(stack), entry & 1 == 1, (target.start..<target.start + target.size).contains(entry) else { throw Problem.notAProgram }
        // The program holds its own USB description: maker, product number and version.
        let ids = Self.usbDescriptions(program)
        guard ids.contains(where: { $0.product == target.product }) else { throw Problem.wrongDevice }
        let parts = version.split(separator: ".").compactMap { Int($0, radix: 16) }
        guard parts.count == 3, ids.contains(where: { $0.product == target.product && $0.version == parts[0] << 8 | parts[2] }) else { throw Problem.wrongVersion }
        self.target = target; self.version = version; self.program = program
    }

    static func word(_ b: [UInt8], _ i: Int) -> UInt32 { UInt32(b[i]) | UInt32(b[i + 1]) << 8 | UInt32(b[i + 2]) << 16 | UInt32(b[i + 3]) << 24 }
    /// All words but the last, which holds the answer.
    static func sum(_ b: [UInt8]) -> UInt32 { stride(from: 0, to: b.count - 4, by: 4).reduce(0) { $0 &+ word(b, $1) } }

    /// Packet size 64, then maker, product and version. The receiver's program is partly compressed, so what comes before that isn't always whole.
    private static func usbDescriptions(_ b: [UInt8]) -> [(product: Int, version: Int)] {
        (0..<b.count - 7).filter { b[$0] == 64 && b[$0 + 1] == 0x05 && b[$0 + 2] == 0x0B }
            .map { (Int(b[$0 + 3]) | Int(b[$0 + 4]) << 8, Int(b[$0 + 5]) | Int(b[$0 + 6]) << 8) }
    }
}
