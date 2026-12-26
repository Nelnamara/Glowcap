import KeyboardKit
import SwiftUI
import XCTest
@testable import PaintDeck

/// The sample files here are written for the tests, in the shape real ones have.
final class ThemeImportTests: XCTestCase {
    // MARK: iCUE

    private func cue(_ layers: String, extra: String = "") -> Data {
        Data("""
        <?xml version="1.0" encoding="utf-8"?><cereal><value0><profile><name>Raid</name><properties size="dynamic"><value0><key>Keyboard</key><value><properties size="dynamic"><value0>
        <polymorphic_id>2147483650</polymorphic_id><polymorphic_name>AggregatedLightingsProperty::Proxy</polymorphic_name><ptr_wrapper><valid>1</valid><data><base/><channelProperties><value0><key>0</key><value>
        <value0><ptr_wrapper><data><base><layers size="dynamic">\(layers)</layers></base></data></ptr_wrapper></value0>\(extra)</value></value0></channelProperties></data></ptr_wrapper></value0></properties></value></value0></properties></profile></value0></cereal>
        """.utf8)
    }
    private func cueLayer(_ n: Int, _ light: String, keys: [String], id: String, option: String = "ConcreteLeds", enabled: Bool = true) -> String {
        """
        <value\(n)><polymorphic_id>9</polymorphic_id><ptr_wrapper><id>\(2147483700 + n)</id><data><base><name>x</name><keys size="dynamic">\(keys.enumerated().map { "<value\($0)>\($1)</value\($0)>" }.joined())</keys><enabled>\(enabled)</enabled><executionHints><startOnKeyPress>false</startOnKeyPress></executionHints><option>\(option)</option></base>
        <lighting>\(id)<ptr_wrapper><id>\(2147483800 + n)</id><data><base><base><name></name><duration>5000</duration></base>\(light)</base><opacity>255</opacity></data></ptr_wrapper></lighting></data></ptr_wrapper></value\(n)>
        """
    }
    private func named(_ n: UInt32, _ s: String) -> String { "<polymorphic_id>\(n | 0x8000_0000)</polymorphic_id><polymorphic_name>\(s)</polymorphic_name>" }
    private func stops(_ s: [(Double, String)]) -> String { "<transitions size=\"dynamic\">" + s.enumerated().map { "<value\($0)><time>\($1.0)</time><color>\($1.1)</color></value\($0)>" }.joined() + "</transitions>" }

    func testCueStillLayersStackWithTheFirstOnTop() throws {
        let data = cue(cueLayer(0, stops([(0, "#ffff0000")]), keys: ["W", "Escape", "KeypadEnter"], id: named(20, "StaticLighting"))
            + cueLayer(1, stops([(0, "#ff0000ff")]), keys: ["W", "A", "UpArrow"], id: "<polymorphic_id>20</polymorphic_id>")
            + cueLayer(2, stops([(0, "#ff00ff00")]), keys: ["B"], id: "<polymorphic_id>20</polymorphic_id>", enabled: false)
            + cueLayer(3, "", keys: ["A"], id: named(21, "TypeLighting")))
        let t = try XCTUnwrap(ThemeImport.read(data, fileName: "f").first)
        XCTAssertEqual(t.theme.name, "Raid"); XCTAssertNil(t.theme.motion)
        XCTAssertEqual(t.theme.colors.filter { $0.value != .off }, ["W": RGB(255, 0, 0), "Esc": RGB(255, 0, 0), "NumEnter": RGB(255, 0, 0), "A": RGB(0, 0, 255), "Up": RGB(0, 0, 255)])
        XCTAssertEqual(t.leftOut, ["key-press reactions"])
    }

    func testCueWaveFallsWithItsFirstColorInFront() throws {
        let light = stops([(0, "#ffffffff"), (0.2, "#ff00ff00"), (1, "#0000ff00")]) + "<velocity>40</velocity><tailLength>100</tailLength><isDoublesided>false</isDoublesided><angle>270</angle>"
        let t = try XCTUnwrap(ThemeImport.read(cue(cueLayer(0, light, keys: ["2", "W", "S", "X"], id: named(20, "WaveLighting"))), fileName: "f").first)
        let m = try XCTUnwrap(t.theme.motion)
        XCTAssertEqual(m.kind, .layers)
        // When the front reaches a key it turns white; keys above it are green and those below are dark.
        let y = ScopeII96.byID["W"]!.y, f = m.layers!.frame((y + 0.5) / 40)
        XCTAssertGreaterThan(f["W"]!.r, 230); XCTAssertEqual(f["S"], .off); XCTAssertEqual(f["X"], .off)
        XCTAssertLessThan(f["2"]!.r, 60); XCTAssertGreaterThan(f["2"]!.g, 200)
    }

    func testCueUsesTheUsersLayersBeforeBuiltInEffects() throws {
        let own = "<value1><ptr_wrapper><data><base><layers size=\"dynamic\">" + cueLayer(0, stops([(0, "#ff112233")]), keys: ["Q"], id: named(20, "StaticLighting")) + "</layers></base></data></ptr_wrapper></value1>"
        let data = cue(cueLayer(0, "<clockwise>true</clockwise>", keys: [], id: named(22, "SpiralRainbowLighting"), option: "AllLeds"), extra: own)
        XCTAssertEqual(try ThemeImport.read(data, fileName: "f").first?.theme.colors["Q"], RGB(0x11, 0x22, 0x33))
        let only = try ThemeImport.read(cue(cueLayer(0, "<clockwise>true</clockwise>", keys: [], id: named(22, "SpiralRainbowLighting"), option: "AllLeds")), fileName: "f")
        XCTAssertEqual(only.first?.theme.motion?.layers?.first?.kind, .wheel)
    }

    func testCueFilesFrom2017() throws {
        let text = String(decoding: cue(cueLayer(0, stops([(0, "#ff112233")]), keys: ["Q"], id: named(20, "StaticLighting"))), as: UTF8.self).replacingOccurrences(of: "Aggregated", with: "Advanced")
        XCTAssertEqual(try ThemeImport.read(Data(text.utf8), fileName: "f").first?.theme.colors["Q"], RGB(0x11, 0x22, 0x33))
    }

    // MARK: Razer

    private func chroma(_ layers: [[String: Any]], category: String = "keyboard") throws -> Data {
        try JSONSerialization.data(withJSONObject: ["version": 1, "profiles": [["title": "Neon", "devices": [["productId": 7, "category": category]], "layers": layers]]])
    }
    private func chromaLayer(_ name: String, _ params: [String: Any], _ codes: [String], visible: Bool = true) -> [String: Any] {
        ["name": name, "visible": visible, "regions": [["params": params, "devices": [["productId": 7, "leds": codes.map { ["row": 0, "col": 0, "inputType": "kbd", "inputData": $0] }]]]]]
    }

    func testRazerJSONUsesScanCodes() throws {
        let data = try chroma([
            chromaLayer("reactive", ["color": 0xFFFFFF, "playbackStart": "onPress"], ["[17,0]"]),
            ["type": "group", "layers": [chromaLayer("static", ["color": 0xFF0000], ["[17,0]", "[72,2]", "[28,2]"]), chromaLayer("static", ["color": 0x00FF00], ["[30,0]"], visible: false)]],
            chromaLayer("static", ["color": 0x0000FF], ["[17,0]", "[72,0]", "[41,0]"]),
        ])
        let t = try XCTUnwrap(ThemeImport.read(data, fileName: "f").first)
        XCTAssertEqual(t.theme.name, "Neon")
        XCTAssertEqual(t.theme.colors.filter { $0.value != .off }, ["W": RGB(255, 0, 0), "Up": RGB(255, 0, 0), "NumEnter": RGB(255, 0, 0), "Num8": RGB(0, 0, 255), "`": RGB(0, 0, 255)])
        XCTAssertEqual(t.leftOut, ["key-press reactions"])
    }

    func testRazerWaveFallsWithItsLastColorInFront() throws {
        let p: [String: Any] = ["width": 400, "speed": 15, "angle": 180, "colorStops": [["Stop": 75], ["Stop": 92, "Color": 0x00FF00], ["Stop": 96, "Color": 0xFFFFFF], ["Stop": 100]]]
        let l = try XCTUnwrap(ThemeImport.read(try chroma([chromaLayer("wave", p, ["[3,0]", "[17,0]", "[31,0]", "[45,0]"])]), fileName: "f").first?.theme.motion?.layers)
        // The white part passes the top key first and the bottom key last, with green behind it.
        func peak(_ id: String) -> Double { stride(from: 0.0, to: 13, by: 0.05).max { l.frame($0)[id]!.r < l.frame($1)[id]!.r }! }
        XCTAssertLessThan(peak("2"), peak("W")); XCTAssertLessThan(peak("W"), peak("S")); XCTAssertLessThan(peak("S"), peak("X"))
        let after = l.frame(peak("W") + 0.6)["W"]!
        XCTAssertGreaterThan(after.g, 120); XCTAssertLessThan(after.r, 60)
    }

    func testRazerZipReadsKeyNumbersAndGridPlaces() throws {
        func region(_ cells: String, _ color: String) -> String {
            "<EffectRegion><Cells><Item><Key><Device><Product_ID>545</Product_ID><Type>2</Type></Device></Key><Value><ArrayOfDeviceCell>\(cells)</ArrayOfDeviceCell></Value></Item><Item><Key><Device><Product_ID>92</Product_ID><Type>1</Type></Device></Key><Value><ArrayOfDeviceCell><DeviceCell><Row>0</Row><Col>1</Col></DeviceCell></ArrayOfDeviceCell></Value></Item></Cells><Start>auto</Start><Colors><RzColor>\(color)</RzColor></Colors></EffectRegion>"
        }
        let cells = "<DeviceCell><Row>2</Row><Col>3</Col><LedId>18</LedId></DeviceCell><DeviceCell><Row>5</Row><Col>17</Col><LedId>10545152</LedId></DeviceCell><DeviceCell><Row>5</Row><Col>2</Col><LedId>127</LedId></DeviceCell>"
        let under = "<EffectLayer><Effect>static</Effect><Regions>\(region("<DeviceCell><LedId>18</LedId></DeviceCell><DeviceCell><LedId>31</LedId></DeviceCell>", "<Green>255</Green>"))</Regions></EffectLayer>"
        let xml = "<?xml version=\"1.0\"?><LightingEffects><EffectLayers>\(under)<EffectLayer><Effect>static</Effect><Regions>\(region(cells, "<Red>255</Red><Blue>9</Blue>"))</Regions></EffectLayer></EffectLayers><Name>Old one</Name></LightingEffects>"
        for squeeze in [true, false] {
            let t = try XCTUnwrap(ThemeImport.read(try zip([("a.xml", Data(xml.utf8))], squeeze: squeeze), fileName: "f").first)
            XCTAssertEqual(t.theme.name, "Old one")
            XCTAssertEqual(t.theme.colors.filter { $0.value != .off }, ["W": RGB(255, 0, 9), "Down": RGB(255, 0, 9), "Win": RGB(255, 0, 9), "A": RGB(0, 255, 0)], "the last layer is on top")
        }
    }

    // MARK: Everything else

    func testMissingNumberPadCopiesItsNeighbours() throws {
        // Every key of a keyboard without a number pad, split into two colors.
        let codes = (1...53).filter { $0 != 55 }.map { "[\($0),0]" } + ["[54,0]", "[56,0]", "[57,0]", "[58,0]"] + (59...68).map { "[\($0),0]" } + ["[87,0]", "[88,0]", "[72,2]", "[75,2]", "[77,2]", "[80,2]"]
        let t = try XCTUnwrap(ThemeImport.read(try chroma([chromaLayer("static", ["color": 0x00FF00], ["[14,0]"]), chromaLayer("static", ["color": 0xFF0000], codes)]), fileName: "f").first)
        XCTAssertTrue(t.filledNumberPad)
        XCTAssertEqual(t.theme.colors["Num/"], RGB(0, 255, 0), "beside Backspace"); XCTAssertEqual(t.theme.colors["Num5"], RGB(255, 0, 0))
    }

    func testSaysWhyAFileCannotBeUsed() throws {
        func problem(_ d: Data) -> ThemeImport.Problem? { do { _ = try ThemeImport.read(d, fileName: "f"); return nil } catch { return error as? ThemeImport.Problem } }
        XCTAssertEqual(problem(Data("hello".utf8)), .notATheme)
        XCTAssertEqual(problem(Data()), .notATheme)
        XCTAssertEqual(problem(Data("{\"hello\": 1}".utf8)), .notATheme)
        XCTAssertEqual(problem(Data("<a><b/></a>".utf8)), .notATheme)
        XCTAssertEqual(problem(Data("<!DOCTYPE a [<!ENTITY b \"c\">]><cereal><profile><name>&b;</name></profile></cereal>".utf8)), .notATheme)
        XCTAssertEqual(problem(try chroma([chromaLayer("static", ["color": 1], ["[17,0]"])], category: "mouse")), .noKeyboard)
        XCTAssertEqual(problem(try chroma([chromaLayer("audio", [:], ["[17,0]"])])), .nothingToPlay(["sound effects"]))
        // Damaged zips, cut at every length and with every byte of the headers changed, never crash.
        let good = try zip([("a.xml", Data("<a/>".utf8))], squeeze: true)
        for n in 0..<good.count { _ = problem(good.prefix(n)); var bad = good; bad[n] = bad[n] ^ 0xFF; _ = problem(bad) }
    }

    func testPaintingOverAnImportedThemeShows() throws {
        let t = try XCTUnwrap(ThemeImport.read(try chroma([chromaLayer("spectrum", ["duration": 4000], ["[17,0]", "[30,0]"])]), fileName: "f").first).theme
        var colors = t.colors; colors["W"] = RGB(1, 2, 3)
        let shots = (0..<8).map { t.motion!.frame(colors, phase: Double($0) / 2) }
        XCTAssertEqual(Set(shots.map { $0["W"]! }), [RGB(1, 2, 3)]); XCTAssertGreaterThan(Set(shots.map { $0["A"]! }).count, 4)
        // And it all survives our own export.
        XCTAssertEqual(try ThemeFile.read(ThemeFile.data([t])).first?.motion, t.motion)
    }

    func testAThemeWithManyLayersIsQuickToDraw() {
        let l = Layer(kind: .wave, keys: Set(ScopeII96.keys.map(\.id)), stops: Layer.rainbow.map { .init(at: $0.at, color: $0.color, alpha: 0.02) }, travel: 50)
        let layers = Array(repeating: l, count: 25), start = Date()
        for i in 0..<20 { _ = layers.frame(Double(i)) }
        // 40 ms between frames; this is the slow debug build.
        XCTAssertLessThan(Date().timeIntervalSince(start) / 20, 0.03)
        print("PACE", Date().timeIntervalSince(start) / 20 * 1000, "ms a frame")
    }

    func testEveryKeyCanBeReachedFromEachBrand() throws {
        let all = Set(ScopeII96.keys.map(\.id)), ours = Set((1...100).map { "[\($0),0]" } + (1...100).map { "[\($0),2]" } + ["[29,4]"])
        let t = try XCTUnwrap(ThemeImport.read(try chroma([chromaLayer("static", ["color": 0xFF0000], Array(ours))]), fileName: "f").first)
        XCTAssertEqual(all.subtracting(t.theme.colors.filter { $0.value != .off }.keys), [])
    }

    /// Reads real files, from this Mac or straight from GitHub without saving them. Run with SAMPLES=<list of paths or repo|path> SHEET=<png>.
    @MainActor func testRealFiles() throws {
        let env = ProcessInfo.processInfo.environment
        guard let list = env["SAMPLES"] else { throw XCTSkip("no samples given") }
        var rows: [(String, ImportedTheme)] = []
        for line in try String(contentsOfFile: list, encoding: .utf8).split(separator: "\n") {
            // A line without "|" is a file on this Mac.
            let p = line.contains("|") ? line.split(separator: "|").map(String.init) : ["", String(line)], run = Process(), pipe = Pipe()
            run.executableURL = URL(filePath: "/opt/homebrew/bin/gh")
            run.arguments = ["api", "-H", "Accept: application/vnd.github.raw", "repos/\(p[0])/contents/\(p[1].addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)!)"]
            run.standardOutput = pipe; run.standardError = FileHandle.nullDevice
            let data: Data
            if p[0].isEmpty { data = try Data(contentsOf: URL(filePath: p[1])) } else { try run.run(); data = pipe.fileHandleForReading.readDataToEndOfFile(); run.waitUntilExit() }
            do {
                let name = (p[1] as NSString).lastPathComponent, made = try ThemeImport.read(data, fileName: name)
                for t in made { print("OK   \(name): \(t.theme.name), \(t.theme.colors.values.filter { $0 != .off }.count) keys, \(t.theme.motion?.layers?.count ?? 0) moving layers, left out \(t.leftOut)\(t.filledNumberPad ? ", pad filled" : "")") }
                rows += made.map { (name, $0) }
            } catch { print("NO   \(p[1]) (\(data.count) bytes): \(error.localizedDescription)") }
        }
        guard let path = env["SHEET"] else { return }
        let w = 330.0, s = w / ScopeII96.width
        func board(_ c: [String: RGB]) -> some View {
            Canvas { ctx, _ in for k in ScopeII96.keys { let v = c[k.id] ?? .off; ctx.fill(Path(roundedRect: k.rect(s), cornerRadius: 3 * s), with: .color(v == .off ? Color(hex: 0x303236) : Color(v))) } }.frame(width: w, height: ScopeII96.height * s)
        }
        let sheet = VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, r in HStack(spacing: 12) {
                Text(r.1.theme.name).font(.system(size: 13, weight: .bold)).foregroundStyle(.white).frame(width: 140, alignment: .leading)
                board(r.1.theme.colors)
                if let m = r.1.theme.motion { ForEach([1.0, 2, 3], id: \.self) { board(m.frame(r.1.theme.colors, phase: $0)) } }
            } }
        }.padding(16).frame(width: 1560, alignment: .leading).background(Color.ground)
        try XCTUnwrap(NSBitmapImageRep(cgImage: try XCTUnwrap(ImageRenderer(content: sheet).cgImage)).representation(using: .png, properties: [:])).write(to: URL(filePath: path))
    }

    private func zip(_ files: [(String, Data)], squeeze: Bool) throws -> Data {
        var out = Data(), list = Data()
        func n(_ v: Int, _ size: Int) -> Data { Data((0..<size).map { UInt8(v >> (8 * $0) & 255) }) }
        for (name, plain) in files {
            let body = squeeze ? try (plain as NSData).compressed(using: .zlib) as Data : plain
            let head = n(20, 2) + n(0, 2) + n(squeeze ? 8 : 0, 2) + n(0, 8) + n(body.count, 4) + n(plain.count, 4) + n(name.utf8.count, 2)
            list += n(0x0201_4B50, 4) + n(20, 2) + head + n(0, 12) + n(out.count, 4) + Data(name.utf8)
            out += n(0x0403_4B50, 4) + head + n(0, 2) + Data(name.utf8) + body
        }
        return out + list + n(0x0605_4B50, 4) + n(0, 4) + n(files.count, 2) + n(files.count, 2) + n(list.count, 4) + n(out.count, 4) + n(0, 2)
    }
}
