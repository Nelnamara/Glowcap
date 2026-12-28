import Foundation
import KeyboardKit

// Small hardware check tool: kbctl status | raw | listen <seconds> | lamps | colors | direct | effect <n> | profile <0-5> | sleep <0-4|255> | combo-test | combo-undo | check
let args = Array(CommandLine.arguments.dropFirst())
let kb = KeyboardConnection()
if args.first == "listen" { setbuf(stdout, nil); kb.onEvent = { print(Date().formatted(date: .omitted, time: .standard), $0) } }
kb.start()
let limit = Date().addingTimeInterval(2)
while kb.kind == nil, Date() < limit { usleep(20_000) }
guard let kind = kb.kind else { print("No keyboard found"); exit(1) }

// Two of the same can show up one after the other.
usleep(300_000)
var model = KeyboardModel.scopeII96, board = Board.scopeII96
switch try? kb.identify() {
case .known(let m, let iso)?: model = m; board = m.board(iso: iso ?? false); print("\(m.name), \(iso.map { $0 ? "European" : "American" } ?? "unknown") shape")
case .unknown(let n)?: print("paired with unknown:", n.map { String($0, radix: 16) }); exit(1)
case .silent?, nil: print("didn't say which model it is")
}
kb.use(model, board: board)

func status() throws {
    let i = try kb.info(); let p = try? kb.power()
    if i?.asleep == true { print("asleep"); return }
    print("via \(kind.rawValue)  firmware \(i?.firmware ?? "?")  effect \(i.map { String($0.effect, radix: 16) } ?? "?")  profile \((i?.profile).map { "\($0 + 1)" } ?? "?")  battery \(p.map { "\($0.percent)%" } ?? "?") charging \(p?.charging ?? false) sleep \(p?.sleep ?? 0)  wheel \(try kb.wheelMode())")
}
do {
    switch args.first ?? "status" {
    case "status": try status()
    case "listen": print("listening via \(kind.rawValue)"); sleep(UInt32(args.dropFirst().first ?? "") ?? 60)
    case "raw": // Reads only.
        for (n, c) in [("info", Command.readInfo), ("power", .readPower), ("wheel", .readWheelMode), ("own lighting", .readOwnLighting), ("layout", .readLayout)] {
            print(n, try kb.exchange(c).prefix(20).map { String(format: "%02x", $0) }.joined(separator: " "))
        }
    case "lamps": // Reads only.
        let all = try kb.readLamps(), map = Lamps.assign(all, to: board)
        print(all.count, "lamps,", map.map { "\($0.count) of \(board.keys.count) keys" } ?? "which don't fit this layout")
        if model.id == "scope2-96", !board.isISO { print(map == ScopeII96.lampsByID ? "the same as the measured table" : "NOT the same as the measured table") }
    case "colors", "direct":
        // The way every other model is painted, tried on this one.
        if args.first == "direct" { model.lighting = .direct; kb.use(model, board: board) }
        var c: [String: RGB] = [:]
        for k in board.keys { c[k.id] = k.x > 300 && k.y > 30 ? RGB(0, 200, 220) : RGB(255, 255, 255) }
        for id in ["W", "A", "S", "D", "Up", "Down", "Left", "Right"] { c[id] = RGB(255, 90, 0) }
        for k in board.keys where k.w > 1.1 && k.id != "Space" { c[k.id] = RGB(0, 60, 255) }
        let t = Date(); try kb.show(c, brightness: 100)
        print(String(format: "full repaint %.0f ms", Date().timeIntervalSince(t) * 1000)); try status()
    case "release": if args.dropFirst().first == "direct" { model.lighting = .direct; kb.use(model, board: board) }; try kb.stopDrawing(); try status()
    case "effect":
        guard let n = UInt8(args.dropFirst().first ?? ""), let e = Effect(rawValue: n) else { print("effect 0-9"); exit(1) }
        try kb.send(model.commands(for: e, brightness: 100, color: RGB(255, 90, 0))); try status()
    case "profile":
        guard let n = UInt8(args.dropFirst().first ?? ""), n < 6 else { print("profile 0-5"); exit(1) }
        try kb.exchange(.selectProfile(n)); try status()
    case "sleep":
        guard let n = UInt8(args.dropFirst().first ?? ""), n <= 4 || n == 255 else { print("sleep 0-4 (1, 2, 3, 5, 10 min) or 255 (never)"); exit(1) }
        try kb.exchange(.sleepAfter(n)); try status()
    case "combo-test": // Saves, since a combo does nothing until saved.
        try kb.send(Combo.commands(on: 0x4B, keys: [0x3B, 0x30])); try kb.exchange(.save, timeout: 2)
        print("Insert is Copy, saved"); try status()
    case "combo-undo": try kb.exchange(.remap(from: 0x4B, to: 0x4B)); try kb.exchange(.save, timeout: 2); print("Insert is normal, saved"); try status()
    case "check":
        // Waits for the keyboard to wake, tries each message without saving, then puts things back.
        let give = Date().addingTimeInterval(3000)
        while (try? kb.info())??.asleep ?? true { if Date() > give { print("still asleep"); exit(2) }; sleep(2) }
        let before = try kb.info()!
        try status()
        func attempt(_ name: String, _ work: () throws -> Void) {
            do { try work(); print("ok      ", name, (try? kb.info())?.map { "effect \(String($0.effect, radix: 16))" } ?? "") } catch { print("FAILED  ", name, error.localizedDescription) }
        }
        attempt("per-key colors") { let t = Date(); try kb.show(["W": RGB(255, 90, 0), "A": RGB(255, 90, 0), "S": RGB(255, 90, 0), "D": RGB(255, 90, 0)], brightness: 100); print(String(format: "         repaint %.0f ms", Date().timeIntervalSince(t) * 1000)) }
        for e in Effect.allCases { attempt("effect \(e)") { try kb.send(model.commands(for: e, brightness: 80, color: RGB(255, 90, 0))) } }
        attempt("combo on Insert") { try kb.send(Combo.commands(on: 0x4B, keys: [0x2C, 0x1F])) }
        attempt("media key on Insert") { try kb.exchange(.remap(from: 0x4B, to: 0xB8)) }
        attempt("mouse on Insert") { try kb.exchange(.remap(from: 0x4B, to: 0x01F2)) }
        attempt("Insert back to normal") { try kb.exchange(.remap(from: 0x4B, to: 0x4B)) }
        attempt("sleep timer, same value") { if let p = try kb.power() { print("         was", p.sleep); try kb.exchange(.sleepAfter(p.sleep)) } }
        attempt("reselect profile") { try kb.exchange(.selectProfile(UInt8(before.profile ?? 0))) }
        if let e = Effect(rawValue: before.effect), try kb.info()?.effect != before.effect { attempt("restore effect") { try kb.send(model.commands(for: e, brightness: 100, color: RGB(255, 255, 255))) } }
        try status()
    default: print("unknown command"); exit(1)
    }
} catch { print("error:", error.localizedDescription); exit(1) }
