import KeyboardKit
import SwiftUI
import XCTest
@testable import Glowcap

final class LibraryTests: XCTestCase {
    private let file = FileManager.default.temporaryDirectory.appending(path: "glowcap-\(UUID()).json")
    override func tearDown() { try? FileManager.default.removeItem(at: file) }

    /// Backups and the app's own file use the same format, so everything has to survive the trip.
    func testEverythingSurvivesSavingAndLoading() throws {
        var lib = Library()
        lib.profiles[2] = Profile(name: "Raid", lighting: .effect(.ripple), colors: ["W": RGB(1, 2, 3)], brightness: 40,
                                  jobs: ["Ins": .screenshot, "F5": .media(.mute), "Del": .mouse(.middle), "F1": .key("A")])
        lib.profiles[0].lighting = .myColors
        lib.themes = [Theme(name: "Embers", colors: ["A": RGB(255, 0, 0)])]
        lib.batteryAlert = 20
        lib.unsaved = [0, 2]
        try lib.write(to: file)
        XCTAssertEqual(try Library.load(from: file), lib)
    }

    func testAResetIsStillSentLater() {
        var p = Profile(name: "x")
        p.give(.key("A"), to: ["Ins", "Del"])
        p.give(nil, to: ["Ins"])
        XCTAssertEqual(p.jobs, ["Del": .key("A")])
        XCTAssertEqual(p.changedKeys, ["Ins", "Del"])
        p.give(.media(.mute), to: ["Ins"])
        XCTAssertEqual(p.resets, [])
    }

    func testRefusesFilesThatAreNotBackups() throws {
        try Data("{\"hello\": 1}".utf8).write(to: file)
        XCTAssertThrowsError(try Library.load(from: file))
        var short = Library(); short.profiles.removeLast()
        try short.write(to: file)
        XCTAssertThrowsError(try Library.load(from: file))
    }

    func testThemesSurviveExportAndImport() throws {
        let made = [Theme(name: "Embers", colors: ["A": RGB(255, 0, 0)]), Theme(name: "Ice", colors: ["B": RGB(0, 0, 255)])]
        var lib = Library()
        XCTAssertEqual(lib.add(try ThemeFile.read(ThemeFile.data(made))), 2)
        XCTAssertEqual(lib.themes.map(\.name), ["Embers", "Ice"])
        XCTAssertEqual(lib.themes.map(\.colors), made.map(\.colors))
        // The same file again adds nothing; another theme with a taken name gets a number.
        XCTAssertEqual(lib.add(try ThemeFile.read(ThemeFile.data(made))), 0)
        XCTAssertEqual(lib.add([Theme(name: "Ice", colors: ["C": RGB(1, 1, 1)])]), 1)
        XCTAssertEqual(lib.themes.last?.name, "Ice 2")
    }

    func testImportReadsBackupsAndRejectsOtherFiles() throws {
        var lib = Library()
        lib.themes = [Theme(name: "Embers", colors: ["A": RGB(255, 0, 0), "NoSuchKey": RGB(1, 1, 1)])]
        try lib.write(to: file)
        XCTAssertEqual(try ThemeFile.read(Data(contentsOf: file)).first?.colors, ["A": RGB(255, 0, 0)])
        XCTAssertThrowsError(try ThemeFile.read(Data("{\"hello\": 1}".utf8)))
        XCTAssertTrue(try ThemeFile.read(ThemeFile.data([Theme(name: "x", colors: ["NoSuchKey": .off])])).isEmpty)
    }

    func testReadyMadeThemesArriveOnceAndLeaveYoursAlone() throws {
        var lib = Library()
        let mine = Theme(name: "Ocean", colors: ["A": RGB(1, 2, 3)])
        lib.themes = [mine]
        XCTAssertTrue(lib.addStartersOnce())
        XCTAssertEqual(lib.themes.count, 14); XCTAssertEqual(lib.themes[0], mine); XCTAssertTrue(lib.themes.contains { $0.name == "Ocean 2" })
        lib.themes.removeAll { $0.name == "Sunset" }
        let i = lib.themes.firstIndex { $0.name == "Embers" }!; lib.themes[i].name = "My fire"
        try lib.write(to: file)
        var again = try Library.load(from: file)
        XCTAssertFalse(again.addStartersOnce(), "a deleted one stays away")
        XCTAssertEqual(again.missingStarters.map(\.name), ["Sunset"], "a renamed one isn't missing")
    }

    func testMoongladeJoinsLibrariesThatHadTheFirstTwelve() throws {
        var lib = Library()
        lib.themes = Starters.all.filter { !["Moonglade", "Sunset"].contains($0.name) }; lib.starters = 1
        XCTAssertTrue(lib.addStartersOnce())
        XCTAssertEqual(lib.themes.count, 12, "Sunset was deleted, so it stays away"); XCTAssertEqual(lib.themes.last?.name, "Moonglade")
        XCTAssertFalse(lib.addStartersOnce())
    }

    func testThemesExportedAsPaintDeckStillOpen() throws {
        let old = String(decoding: try ThemeFile.data([Starters.all[1]]), as: UTF8.self).replacingOccurrences(of: "Glowcap", with: "PaintDeck")
        XCTAssertTrue(old.contains("PaintDeck themes"))
        XCTAssertEqual(try ThemeFile.read(Data(old.utf8)).first?.colors, Starters.all[1].colors)
    }

    func testReadyMadeThemesAreComplete() {
        let every = Set(ScopeII96.keys.map(\.id))
        for t in Starters.all { XCTAssertEqual(Set(t.colors.keys), every, t.name); XCTAssertTrue(t.colors.values.allSatisfy { $0 != .off }, t.name) }
        XCTAssertEqual(Set(Starters.all.map(\.name)).count, 13)
    }

    /// Draws them all to a picture. Run with SHEET=<path.png>.
    @MainActor func testDrawSheet() throws {
        guard let path = ProcessInfo.processInfo.environment["SHEET"] else { throw XCTSkip("no path given") }
        let w = 460.0, s = w / ScopeII96.width, h = ScopeII96.height * s
        func board(_ c: [String: RGB]) -> some View {
            Canvas { ctx, _ in for k in ScopeII96.keys { ctx.fill(Path(roundedRect: k.rect(s), cornerRadius: 3 * s), with: .color(Color(c[k.id] ?? .off))) } }.frame(width: w, height: h)
        }
        let sheet = VStack(alignment: .leading, spacing: 14) {
            ForEach(Starters.all) { t in HStack(spacing: 14) {
                Text(t.name).font(.system(size: 15, weight: .bold)).foregroundStyle(.white).frame(width: 130, alignment: .leading)
                board(t.colors)
                if let m = t.motion { board(m.frame(t.colors, phase: 1.3)); board(m.frame(t.colors, phase: 4)) }
            } }
        }.padding(20).frame(width: 1600, alignment: .leading).background(Color.ground)
        let image = try XCTUnwrap(ImageRenderer(content: sheet).cgImage)
        try XCTUnwrap(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])).write(to: URL(filePath: path))
    }

    func testMotionKeepsOffKeysDarkAndStaysWithinTheColor() {
        let colors = ["A": RGB(200, 100, 0)]
        for kind in [Motion.Kind.breathe, .wave, .twinkle] {
            let shots = stride(from: 0.0, to: 20, by: 0.1).map { Motion(kind: kind).frame(colors, phase: $0) }
            XCTAssertTrue(shots.allSatisfy { $0["B"] == .off && $0["A"]!.r <= 200 && $0["A"]!.b == 0 }, "\(kind)")
            let reds = shots.map { $0["A"]!.r }
            XCTAssertGreaterThan(reds.max()!, 190, "\(kind) reaches full color")
            XCTAssertLessThan(reds.min()!, 60, "\(kind) gets dim")
            // No visible jumps between frames.
            let fine = stride(from: 0.0, to: 20, by: 0.04).map { Int(Motion(kind: kind).frame(colors, phase: $0)["A"]!.r) }
            XCTAssertLessThan(zip(fine, fine.dropFirst()).map { abs($0 - $1) }.max()!, 40, "\(kind) is smooth")
        }
    }

    func testFadeGoesFromOneThemeToTheOther() {
        let m = Motion(kind: .fade, other: ["A": RGB(0, 0, 255), "B": RGB(9, 9, 9)], otherName: "Ice")
        XCTAssertEqual(m.frame(["A": RGB(255, 0, 0)], phase: 0)["A"], RGB(255, 0, 0))
        XCTAssertEqual(m.frame(["A": RGB(255, 0, 0)], phase: 4)["A"], RGB(0, 0, 255))
        XCTAssertEqual(m.frame(["A": RGB(255, 0, 0)], phase: 4)["B"], RGB(9, 9, 9))
    }

    func testMotionTravelsWithExportedThemesAndOldFilesStillOpen() throws {
        let t = Theme(name: "Tide", colors: ["A": RGB(0, 0, 255)], motion: Motion(kind: .wave, speed: 2))
        XCTAssertEqual(try ThemeFile.read(ThemeFile.data([t])).first?.motion, t.motion)
        let old = #"{"themes":[{"id":"6F0E1B0E-6B1C-4E0C-9E0B-0C5B8E5D7A11","name":"Old","colors":{"A":{"r":1,"g":2,"b":3}}}]}"#
        XCTAssertNil(try ThemeFile.read(Data(old.utf8)).first?.motion)
    }
}
