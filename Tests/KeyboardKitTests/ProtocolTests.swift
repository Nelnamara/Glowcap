import XCTest
@testable import KeyboardKit

final class ProtocolTests: XCTestCase {
    func testRemapMatchesWhatTheKeyboardAccepted() {
        // Insert to A, proven on the real keyboard.
        XCTAssertEqual(Job.commands(for: ScopeII96.byID["Ins"]!, job: .key("A")).map(\.bytes), [[0x51, 0x20, 0x4B, 0, 0x1F, 0]])
        XCTAssertEqual(Job.commands(for: ScopeII96.byID["Ins"]!, job: nil).map(\.bytes), [[0x51, 0x20, 0x4B, 0, 0x4B, 0]])
    }

    func testEveryMessageFitsTheReceiverReport() {
        for c in Combo.commands(on: 1, keys: [1, 2, 3, 4, 5]) { XCTAssertLessThanOrEqual(c.bytes.count, 63) }
    }

    func testInfoOverCable() {
        let reply: [UInt8] = [0x12, 0, 0, 0, 5, 0, 8, 0, 6, 4, 6, 0xB5] + [UInt8](repeating: 0, count: 52)
        let info = KeyboardInfo(reply: reply, over: .cable)!
        XCTAssertEqual(info.firmware, "8.00.05")
        XCTAssertNil(info.receiver)
        XCTAssertEqual(info.profile, 0)
        XCTAssertFalse(info.asleep)
    }

    func testCombosPlayOnce() {
        // The value 2 here repeated Command-C about 70 times on the real keyboard.
        XCTAssertEqual(Combo.commands(on: 0x4B, keys: [0x3B, 0x30]).first?.bytes, [0x51, 0x18, 1, 0, 0x4B])
    }

    func testComboPressesThenReleasesInReverseAndEndsOnce() {
        let steps = Combo.commands(on: 0x4B, keys: [0x3B, 0x30]).dropFirst().flatMap { $0.bytes.dropFirst(4) }
        XCTAssertEqual(steps, [0x3B, 2, 0, 0, 0x30, 2, 0, 0, 0x30, 1, 0, 0, 0x3B, 1, 0, 0, 0xFF, 0, 0, 0])
    }

    func testLayoutHasNoDuplicateLightsOrCodes() {
        let lights = ScopeII96.lamps.flatMap { $0 }, codes = ScopeII96.keys.compactMap(\.code)
        XCTAssertEqual(lights.sorted(), (0...100).map(UInt8.init))
        XCTAssertEqual(ScopeII96.lamps.count, ScopeII96.keys.count)
        XCTAssertEqual(Set(lights).count, lights.count)
        XCTAssertEqual(Set(codes).count, codes.count)
    }

    func testStatusReplies() {
        // Captured from the keyboard, awake and asleep, without the report ID.
        let awake: [UInt8] = [0x12, 0, 0, 0, 0x25, 0, 6, 0, 6, 4, 6, 5, 0, 8, 0, 0]
        let asleep: [UInt8] = [0x12, 0, 0, 0, 0x25, 0, 6, 0, 0, 0, 0, 0, 0, 0, 0, 0]
        let i = KeyboardInfo(reply: awake)!
        XCTAssertEqual(i.effect, Effect.wave.rawValue); XCTAssertEqual(i.profile, 0); XCTAssertEqual(i.firmware, "8.00.05"); XCTAssertEqual(i.receiver, "6.00.25"); XCTAssertFalse(i.asleep)
        XCTAssertTrue(KeyboardInfo(reply: asleep)!.asleep)
        XCTAssertEqual(PowerInfo(reply: [0x12, 1, 0, 0, 0, 0x31, 2, 1, 0, 0x14])?.percent, 49)
    }

    func testAnnouncements() {
        func e(_ b: UInt8...) -> KeyboardEvent? { KeyboardEvent(report: b + [0, 0, 0, 0]) }
        XCTAssertEqual(e(0x72, 1, 0, 0), .wheel(up: true))
        XCTAssertEqual(e(0x72, 4, 0, 0), .wheel(up: false))
        XCTAssertEqual(e(0x91, 0, 0, 3), .wheelMode(3))
        XCTAssertEqual(e(0x81, 3, 0, 1), .awake)
        XCTAssertEqual(e(0x81, 3, 0, 0), .asleep)
        XCTAssertNil(e(0x81, 5, 0, 0))
        XCTAssertNil(e(0x72, 0, 0, 0))
        XCTAssertNil(e(0x71, 1, 2, 3), "which keys are down must never get through")
    }

    /// The Scope II 96 answers this way over the cable.
    func testPaintAnswers() {
        let paint = Command.paint([.init(id: 0, color: RGB(255, 90, 0))])
        XCTAssertTrue(paint.isAnswered(by: [0xC0, 0x82, 14, 0]))
        XCTAssertTrue(paint.isAnswered(by: [0xC0, 0x81, 14, 0]))
        XCTAssertFalse(paint.isAnswered(by: [0x12, 0x82, 0, 0]))
        XCTAssertTrue(Command.readInfo.isAnswered(by: Command.readInfo.bytes))
        XCTAssertFalse(Command.selectProfile(0).isAnswered(by: [0x51, 0x01, 0, 0]))
    }

    func testWhetherItIsStillPainted() {
        // Captured over the cable while painted: it still names Wave.
        let quiet = KeyboardInfo(reply: [0x12, 0, 0, 0, 5, 0, 8, 0, 6, 4, 6, 0xFF, 0, 0, 0, 0], over: .cable)!
        XCTAssertTrue(KeyboardConnection.isPainted(quiet, tells: false, was: true))
        XCTAssertFalse(KeyboardConnection.isPainted(quiet, tells: false, was: false))
        XCTAssertFalse(KeyboardConnection.isPainted(quiet, tells: true, was: true), "one that tells has taken its lights back")
        let telling = KeyboardInfo(reply: [0x12, 0, 0, 0, 5, 0, 8, 0, 6, 0xF1, 6, 0xFF, 0, 0, 0, 0], over: .cable)!
        XCTAssertTrue(KeyboardConnection.isPainted(telling, tells: true, was: false))
        let asleep = KeyboardInfo(reply: [UInt8](repeating: 0, count: 16), over: .receiver)!
        XCTAssertFalse(KeyboardConnection.isPainted(asleep, tells: false, was: true))
    }
}
