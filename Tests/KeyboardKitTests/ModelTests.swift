import XCTest
@testable import KeyboardKit

final class ModelTests: XCTestCase {
    func testEveryBoardIsWhole() {
        XCTAssertEqual(Board.all.count, Board.plans.count * 2)
        for b in Board.all.values {
            XCTAssertEqual(Set(b.keys.map(\.id)), Set(b.lights.keys), b.id)
            let lights = b.lights.values.flatMap { $0 }
            XCTAssertEqual(Set(lights).count, lights.count, "\(b.id) has two keys on one light")
            XCTAssertEqual(b.isISO, b.byID["#"] != nil && b.byID["<"] != nil && b.byID["\\"] == nil, b.id)
            for (i, k) in b.keys.enumerated() {
                XCTAssert(k.x - k.w * 9.525 > 0 && k.x + k.w * 9.525 < b.width && k.y - k.h * 9.525 > 0 && k.y + k.h * 9.525 < b.height, "\(b.id) \(k.id) sticks out")
                // The tall Enter's narrow half leaves room for the key beside it, so only its lower width counts.
                for o in b.keys[..<i] where abs(k.x - o.x) < (k.w + o.w) * 9.525 - 1.5 && abs(k.y - o.y) < (k.h + o.h) * 9.525 - 1.5 { XCTFail("\(b.id): \(k.id) lies on \(o.id)") }
            }
        }
    }

    func testTheEuropeanShapeMovesNoOtherLight() {
        // The key beside Enter goes, but its column stays, so everything to the right keeps its number.
        for p in Board.plans where p.id != "claymore2" {
            let us = p.board(iso: false).lights, eu = p.board(iso: true).lights
            for (id, l) in us where id != "\\" { XCTAssertEqual(eu[id], l, "\(p.id) \(id)") }
        }
    }

    func testNoTwoModelsShareAProduct() {
        let plugged = KeyboardModel.all.flatMap { $0.cable + $0.dongle }, omni = KeyboardModel.all.compactMap(\.omni)
        XCTAssertEqual(Set(plugged).count, plugged.count)
        XCTAssertEqual(Set(omni).count, omni.count)
        XCTAssertEqual(Set(KeyboardModel.all.map(\.id)).count, KeyboardModel.all.count)
        XCTAssertFalse(plugged.contains(KeyboardConnection.omni))
        XCTAssertEqual(KeyboardModel.all.filter(\.tried).map(\.id), ["scope2-96"], "only what someone has really used")
        XCTAssertEqual(KeyboardModel.all.filter(\.installsFirmware).map(\.id), ["scope2-96"])
        for m in KeyboardModel.all { for iso in [true, false] { XCTAssertEqual(m.board(iso: iso).isISO, iso) } }
    }

    func testTheScopeII96KeepsItsMeasuredTable() {
        let b = KeyboardModel.scopeII96.board(iso: false)
        XCTAssertEqual(b.keys, ScopeII96.keys)
        XCTAssertEqual(b.canvas.map(\.x), ScopeII96.keys.map(\.x))
        XCTAssertTrue(KeyboardModel.scopeII96.usesLampArray(iso: false))
        XCTAssertFalse(KeyboardModel.scopeII96.usesLampArray(iso: true))
    }

    func testPaintingFitsTheReceiver() {
        XCTAssertEqual(Command.paint([.init(id: 0x1A, color: RGB(1, 2, 3)), .init(id: 2, color: .off)]).bytes, [0xC0, 0x81, 2, 0, 0x1A, 1, 2, 3, 2, 0, 0, 0])
        XCTAssertLessThanOrEqual(Command.paint((0..<Command.maxPaint).map { .init(id: UInt8($0), color: .off) }).bytes.count, 63)
    }

    func testEffectsFollowTheModel() {
        func bytes(_ id: String, _ e: Effect) -> [[UInt8]] { KeyboardModel.with(id: id)!.commands(for: e, brightness: 100, color: RGB(9, 8, 7)).map(\.bytes) }
        XCTAssertEqual(bytes("scope2-96", .wave), [[0x51, 0x2C, 4, 2, 30, 100, 1, 0, 2], [0x51, 0x2C, 4, 1], [0x51, 0x2C, 4, 0]])
        XCTAssertEqual(bytes("scope-rx", .wave), [[0x51, 0x2C, 4, 0, 30, 100, 1, 0, 2]])
        XCTAssertEqual(bytes("k7", .still), [[0x51, 0x2C, 0, 0, 8, 100, 0, 0, 2, 9, 8, 7]])
        XCTAssertEqual(bytes("k1", .still), [[0x51, 0x2C, 0, 0, 1, 100, 0, 0, 9, 8, 7]])
        XCTAssertEqual(bytes("k1", .wave), [[0x51, 0x2C, 3, 0, 1, 100, 0, 0, 0, 5, 255, 0, 255],
                                            [0x51, 0x2C, 3, 0, 1, 100, 0, 0, 0, 1, 255, 0, 0, 2, 255, 255, 0, 3, 0, 255, 0, 4, 0, 0, 255]])
        XCTAssertEqual(bytes("k5", .wave).first?.prefix(13), [0x51, 0x2C, 4, 0, 30, 100, 0, 0, 5, 1, 255, 0, 0])
        for m in KeyboardModel.all { for e in m.effects { for c in m.commands(for: e, brightness: 100, color: .off) { XCTAssertLessThanOrEqual(c.bytes.count, 63) } } }
    }

    func testReceiverList() {
        // A mouse first, then the Scope II 96, then the end.
        XCTAssertEqual(KeyboardConnection.paired([0xA0, 0, 0, 0, 0x65, 0x1B, 1, 0, 0xB0, 0x1A, 1, 0, 0, 0, 0, 0, 9, 9, 9, 9]), [0x1B65, 0x1AB0])
        XCTAssertEqual(KeyboardConnection.paired([0xA0, 0, 0, 0, 0, 0, 0, 0]), [])
        XCTAssertEqual(KeyboardConnection.paired([0xA0, 0]), [])
    }

    func testShapeFromTheKeyboard() {
        func iso(_ n: UInt8) -> Bool? { KeyboardConnection.isISO([0x12, 0x12, 0, 0, 0, n, 0, 0]) }
        XCTAssertEqual(iso(3), true); XCTAssertEqual(iso(1), false); XCTAssertNil(iso(0), "asleep says nothing")
    }

    func testOlderRepliesOnTheCable() {
        let r: [UInt8] = [0x12, 0, 0, 0, 0, 3, 0x12, 4] + [UInt8](repeating: 0, count: 56)
        let i = KeyboardInfo(reply: r, over: .cable, omni: false, style: .older)!
        XCTAssertEqual(i.firmware, "3.12.04")
        XCTAssertFalse(i.asleep, "a wired keyboard that leaves the rest blank isn't asleep")
        XCTAssertEqual(PowerInfo(reply: [0x12, 1, 0, 0, 0, 200, 2, 0, 0, 0, 77], percentAt: 10)?.percent, 77)
    }

    /// For comparing the layouts with other sources: writes them all where GLOWCAP_LAYOUTS says.
    func testWriteLayouts() throws {
        guard let path = ProcessInfo.processInfo.environment["GLOWCAP_LAYOUTS"] else { throw XCTSkip("only on request") }
        let all = Board.all.mapValues { b in b.keys.map { k in ["id": k.id, "x": k.x, "y": k.y, "w": k.w, "h": k.h, "lights": b.lights[k.id]!.map(Int.init)] as [String: Any] } }
        try JSONSerialization.data(withJSONObject: all).write(to: URL(filePath: path))
    }
}
