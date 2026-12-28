import XCTest
@testable import KeyboardKit

final class LampTests: XCTestCase {
    /// What a real Scope II 96 says about its lights: x and y in mm and the key's USB number.
    private let real: [Lamp] = """
        13,13,29 32,13,3a 51,13,3b 70,13,3c 89,13,3d 108,13,3e 127,13,3f 146,13,40 165,13,41 184,13,42 204,13,43 223,13,44 242,13,45 261,13,49 280,13,4c
        299,13,4b 318,13,4e 341,13,00 13,37,35 32,37,1e 51,37,1f 70,37,20 89,37,21 108,37,22 127,37,23 146,37,24 165,37,25 184,37,26 204,37,27 223,37,2d
        242,37,2e 270,37,2a 306,37,53 325,37,54 344,37,55 363,37,56 18,56,2b 42,56,14 61,56,1a 80,56,08 99,56,15 118,56,17 137,56,1c 156,56,18 175,56,0c
        194,56,12 213,56,13 232,56,2f 251,56,30 275,56,31 306,56,5f 325,56,60 344,56,61 363,66,57 20,75,39 46,75,04 65,75,16 84,75,07 104,75,09 123,75,0a
        142,75,0b 161,75,0d 180,75,0e 199,75,0f 218,75,33 237,75,34 268,75,28 306,75,5c 325,75,5d 344,75,5e 25,94,e1 56,94,1d 75,94,1b 94,94,06 113,94,19
        132,94,05 151,94,11 170,94,10 189,94,36 208,94,37 227,94,38 253,94,e5 283,98,52 306,94,59 325,94,5a 344,94,5b 363,103,58 15,113,e0 39,113,e3 63,113,e2
        109,113,2c 134,113,2c 159,113,2c 203,113,e6 222,113,00 241,113,e4 264,117,50 283,117,51 302,117,4f 325,113,62 344,113,63
        """.split(whereSeparator: \.isWhitespace).enumerated().map { i, s in
            let p = s.split(separator: ",")
            return Lamp(id: UInt8(i), x: Double(p[0])!, y: Double(p[1])!, key: UInt8(p[2], radix: 16)!)
        }

    func testARealKeyboardsLightsLandOnTheMeasuredKeys() {
        XCTAssertEqual(Lamps.assign(real, to: .scopeII96), ScopeII96.lampsByID)
    }

    /// The same lights over a drawn layout, as for a model nobody has measured.
    func testADrawnLayoutGivesTheSame() {
        let drawn = Board.scope96.board(iso: false)
        XCTAssertEqual(Lamps.assign(real, to: drawn), ScopeII96.lampsByID)
    }

    func testEveryBoardFindsItsOwnLights() {
        for b in Board.all.values {
            var lamps: [Lamp] = [], want: [String: [UInt8]] = [:]
            for k in b.keys { lamps.append(Lamp(id: UInt8(lamps.count), x: k.x + 6, y: k.y - 4, key: Lamps.usage(of: k.id) ?? 0)); want[k.id] = [UInt8(lamps.count - 1)] }
            XCTAssertEqual(Lamps.assign(lamps, to: b), want, b.id)
        }
    }

    func testAnotherShapeIsRefused() {
        XCTAssertNil(Lamps.assign(real, to: Board.all["scope2"]!), "a full-size keyboard has keys these lights don't")
        XCTAssertNil(Lamps.assign([], to: .scopeII96))
        XCTAssertNil(Lamps.assign(real.map { Lamp(id: $0.id, x: $0.x, y: $0.y, key: 0) }, to: .scopeII96))
    }

    func testReadsAReport() {
        var r = [UInt8](repeating: 0, count: 29)
        r[0] = 3; r[1] = 87; r[3] = 0x98; r[4] = 0x3A; r[7] = 0x68; r[8] = 0xB9; r[9] = 1; r[28] = 0xE0
        XCTAssertEqual(Lamp(report: r), Lamp(id: 87, x: 15, y: 113, key: 0xE0))
        XCTAssertNil(Lamp(report: [3, 0, 0]))
    }
}
