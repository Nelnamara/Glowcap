import Carbon
import KeyboardKit
import XCTest
@testable import Glowcap

final class ManyKeyboardsTests: XCTestCase {
    private let red = RGB(255, 0, 0), blue = RGB(0, 0, 255)

    func testAThemeKeepsItsOwnKeysOnEveryKeyboard() {
        let source = Board.scopeII96
        let t = Theme(name: "T", colors: Dictionary(uniqueKeysWithValues: source.keys.enumerated().map { ($1.id, RGB(UInt8($0), 1, 2)) }))
        XCTAssertEqual(t.fitted(to: source), t)
        for b in Board.all.values {
            let f = t.fitted(to: b)
            for (id, c) in t.colors { XCTAssertEqual(f.colors[id], c) }
            for k in b.keys { XCTAssertNotNil(f.colors[k.id], "\(b.id) \(k.id)") }
        }
    }

    func testMissingKeysCopyTheirNeighbor() {
        let from96 = Fit.gaps(from: .scopeII96, to: Board.all["scope2"]!)
        XCTAssertEqual(from96["Logo"], "button")
        XCTAssertEqual(from96["Menu"].map { ["Fn", "RCtrl"].contains($0) }, true)
        XCTAssertEqual(Fit.gaps(from: .scopeII96, to: Board.all["scope2-96-iso"]!)["#"].map { ["Enter", "'", "\\"].contains($0) }, true)
        XCTAssertEqual(Fit.gaps(from: .scopeII96, to: Board.all["scope2-96-iso"]!)["<"].map { ["LShift", "Z"].contains($0) }, true)
        XCTAssertEqual(Fit.gaps(from: Board.all["scope2"]!, to: .scopeII96)["button"], "Logo")
        XCTAssertEqual(Fit.gaps(from: .scopeII96, to: Board.all["ace75"]!)["Copilot"], "RCtrl")
        XCTAssertTrue(Fit.gaps(from: Board.all["scope2"]!, to: Board.all["falchion"]!).isEmpty)
    }

    func testFittingReachesFadesAndLayers() {
        var t = Theme(name: "T", colors: ["button": red])
        t.motion = Motion(kind: .fade, other: ["button": blue], otherName: "O")
        XCTAssertEqual(t.fitted(to: Board.all["scope2"]!).motion?.other?["Logo"], blue)
        t.motion = Motion(kind: .layers, layers: [Layer(kind: .still, keys: ["button"], stops: [.init(at: 0, color: red)]), Layer(kind: .still, stops: [.init(at: 0, color: blue)])])
        let l = t.fitted(to: Board.all["scope2"]!).motion!.layers!
        XCTAssertEqual(l[0].keys?.contains("Logo"), true)
        XCTAssertNil(l[1].keys, "every key stays every key")
    }

    func testAKeyTheThemeLeftOutStaysOut() {
        XCTAssertNil(Theme(name: "T", colors: ["W": red]).fitted(to: Board.all["scope2"]!).colors["Logo"])
        XCTAssertEqual(Theme(name: "T", colors: ["W": red], board: "from the future").fitted(to: .scopeII96).colors, ["W": red])
    }

    func testStartersMoveOnEveryBoard() {
        for b in Board.all.values { for t in Starters.all { if let m = t.motion {
            XCTAssertEqual(Set(m.frame(t.fitted(to: b).colors, on: b, phase: 1).keys), Set(b.keys.map(\.id)))
        } } }
    }

    func testEachModelHasItsOwnProfiles() throws {
        var lib = Library()
        lib.profiles[0].name = "Mine"; lib.unsaved = [0]
        let before = lib
        lib.use(model: "scope2-96")
        XCTAssertEqual(lib, before, "the first model was never written down")
        lib.use(model: "azoth")
        XCTAssertEqual(lib.profiles[0].name, "Profile 1"); XCTAssertEqual(lib.unsaved, [])
        lib.profiles[0].name = "Azoth's"
        lib = try JSONDecoder().decode(Library.self, from: JSONEncoder().encode(lib))
        lib.use(model: "scope2-96")
        XCTAssertEqual(lib.profiles[0].name, "Mine"); XCTAssertEqual(lib.unsaved, [0])
        lib.use(model: "azoth")
        XCTAssertEqual(lib.profiles[0].name, "Azoth's")
    }

    func testFirmwareOfOtherModels() throws {
        let azoth = Data(#"[{"pid":"6787","deviceFWVersion":"4.00.18","dongleFWVersion":"7.00.07"}]"#.utf8)
        XCTAssertEqual(try FirmwareList.version(asus: azoth, product: 0x1A83), "4.00.18")
        XCTAssertEqual(try FirmwareList.version(asus: Data("[]".utf8), product: 0x1B33), "")
        XCTAssertEqual(try FirmwareList.version(asus: Data(#"[{"pid":"6787","deviceFWVersion":"new"}]"#.utf8), product: 0x1A83), "")
        XCTAssertEqual(FirmwareList(keyboard: "8.00.04", receiver: "7.00.08").product, 0x1AAE, "lists from before there were others")
    }

    @MainActor func testLegends() throws {
        func layout(_ id: String) throws -> [String: String] {
            let all = TISCreateInputSourceList([kTISPropertyInputSourceID: "com.apple.keylayout.\(id)"] as CFDictionary, true).takeRetainedValue() as! [TISInputSource]
            guard let s = all.first else { throw XCTSkip("\(id) isn't on this Mac") }
            return Legends.read(s)
        }
        let de = try layout("German")
        XCTAssertEqual(de["Y"], "Z"); XCTAssertEqual(de["Z"], "Y"); XCTAssertEqual(de[";"], "Ö"); XCTAssertEqual(de["-"], "ß"); XCTAssertEqual(de["#"], "#"); XCTAssertEqual(de["<"], "<")
        let fr = try layout("French")
        XCTAssertEqual(fr["Q"], "A"); XCTAssertEqual(fr["A"], "Q"); XCTAssertEqual(fr["1"], "&")
        let uk = try layout("British")
        XCTAssertEqual(uk["A"], "A")
        print("LEGENDS", uk["#"] ?? "-", uk["<"] ?? "-", uk["`"] ?? "-", de["`"] ?? "-", de["="] ?? "-")
    }
}
