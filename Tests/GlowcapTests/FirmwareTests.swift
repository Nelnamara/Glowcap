import KeyboardKit
import XCTest
@testable import Glowcap

final class FirmwareTests: XCTestCase {
    func testReadsAsusList() throws {
        // As served on 26 December 2026.
        let served = #"[{"pid":"6830","toolVersion":"1.00.02","deviceFWVersion":"8.00.04","dongleFWVersion":"7.00.08","boosterFWVersion":"2.00.13","firmwareUpdateMethod":"STANDALONE_TOOL","filename":"Tool.zip"}]"#
        XCTAssertEqual(try FirmwareList(asus: Data(served.utf8)), FirmwareList(keyboard: "8.00.04", receiver: "7.00.08", file: "Tool.zip"))
        for bad in ["[]", "Bad Request", #"[{"pid":"6830","deviceFWVersion":"","dongleFWVersion":"7.00.08"}]"#] { XCTAssertThrowsError(try FirmwareList(asus: Data(bad.utf8))) }
    }

    /// ASUS's real package, which isn't kept with the source. Run with ASUS_ZIP=<path> to include it.
    func testReadsAsusPackage() throws {
        guard let path = ProcessInfo.processInfo.environment["ASUS_ZIP"] else { throw XCTSkip("no package given") }
        let p = try FirmwarePackage(zip: URL(filePath: path))
        XCTAssertEqual(try p.image(for: .keyboard, version: "8.00.04").version, "8.00.04")
        XCTAssertEqual(try p.image(for: .receiver, version: "7.00.08").version, "7.00.08")
        XCTAssertThrowsError(try p.image(for: .receiver, version: "7.00.09"))
    }

    /// Downloads ASUS's current package the way the app does. Run with DOWNLOAD=1.
    func testDownloadsFromAsus() async throws {
        guard ProcessInfo.processInfo.environment["DOWNLOAD"] != nil else { throw XCTSkip("needs the internet") }
        let list = try await FirmwareList.fetch(product: FirmwareList.packaged, omni: true), p = try await FirmwarePackage.download(list)
        defer { p.remove() }
        XCTAssertEqual(try p.image(for: .keyboard, version: list.keyboard).version, list.keyboard)
        XCTAssertEqual(try p.image(for: .receiver, version: list.receiver).version, list.receiver)
    }

    func testReadsSettings() {
        let s = FirmwarePackage.sections("\u{FEFF}[Package Info]\r\nVersion = 1.00.02\r\n;Mouse = x\r\n[Omni FW Info]\r\nCmd 1 = m 1ACE 1ACF 48 64 FF02 FF00 4\r\nCmd 2 = \r\n")
        XCTAssertEqual(s["Omni FW Info"], ["Cmd 1": FirmwareTarget.receiver.layout, "Cmd 2": ""])
    }

    func testComparesVersions() {
        XCTAssertTrue(FirmwareList.isNewer("7.00.08", than: "6.00.25"))
        XCTAssertFalse(FirmwareList.isNewer("8.00.04", than: "8.00.05"))
        XCTAssertFalse(FirmwareList.isNewer("8.00.05", than: "8.00.05"))
        XCTAssertTrue(FirmwareList.isNewer("8.00.10", than: "8.00.0A"))
        XCTAssertFalse(FirmwareList.isNewer("7.00.08", than: ""), "no reading, no announcement")
    }
}
