import XCTest
@testable import KeyboardKit

/// Behaves like the bootloader inside ASUS's firmware files, as read from its code.
private final class FakeDevice: UpdateBench, UpdateLink {
    let target: FirmwareTarget
    var flash: [UInt8]
    var inBootloader = false
    var plugged = true
    /// Things that can go wrong.
    var ignoresEnter = false, staysLocked = false, refusesErase = false, checksAsNeither = false
    var unplugAfterWrites: Int?, corruptWrites = 0, neverStarts = false
    private(set) var log: [[UInt8]] = [], writes = 0, touched = Set<Int>()

    private var status: UInt8 = 0, error: UInt8 = 0, address = 0, length = 0, buffer = [UInt8](repeating: 0xFF, count: 4096), answers: [[UInt8]] = []

    init(_ t: FirmwareTarget, old: [UInt8]) { target = t; flash = [UInt8](repeating: 0xB0, count: t.start) + old + [UInt8](repeating: 0xB1, count: 8192) }
    var program: [UInt8] { Array(flash[target.start..<target.start + target.size]) }
    var programIsGood: Bool { FirmwareImage.word(program, 0) != 0xFFFF_FFFF && FirmwareImage.sum(program) == FirmwareImage.word(program, program.count - 4) }
    var outsideUntouched: Bool { flash[..<target.start].allSatisfy { $0 == 0xB0 } && flash[(target.start + target.size)...].allSatisfy { $0 == 0xB1 } }

    func powerCycle() { plugged = true; status = 0; error = 0; answers = []; inBootloader = !programIsGood }

    func link(product: Int, page: Int, reportID: UInt8, within seconds: TimeInterval) -> UpdateLink? {
        guard plugged, !(neverStarts && !inBootloader && writes > 0) else { return nil }
        return product == (inBootloader ? target.bootloader : target.product) && page == (inBootloader ? 0xFF00 : target.page) && reportID == (inBootloader ? 0 : target.reportID) ? self : nil
    }
    func pause(_ seconds: TimeInterval) {}
    func clear() { answers = [] }
    func receive(within seconds: TimeInterval) -> [UInt8]? { answers.isEmpty ? nil : answers.removeFirst() }

    func send(_ m: [UInt8]) throws {
        guard plugged else { throw KeyboardError.system(-1) }
        XCTAssertLessThanOrEqual(m.count, 64)
        log.append(m)
        func answer(_ b: UInt8...) { answers.append([m[0] & 0x7F] + b + [UInt8](repeating: 0, count: 63 - b.count)) }
        guard inBootloader else {
            XCTAssertEqual(m, [0x7B, 0xAA, 0x41, 0x53, 0x55, 0x53, 0xAA], "nothing else may go to a device in normal use")
            if !ignoresEnter { inBootloader = true }
            return
        }
        let allowed = (target.start..<target.start + target.size).contains(address)
        switch m[0] {
        case 0x82: answer(1, 0, 1)
        case 0x10: if m == [0x10] + Array("ASUSHIDFWU".utf8), !staysLocked { status |= 0x80 }
        case 0x8F: answer(status, error)
        case 0x20: address = Int(m[1]) | Int(m[2]) << 8 | Int(m[3]) << 16 | Int(m[4]) << 24
        case 0x21: length = Int(m[1]) | Int(m[2]) << 8
        case 0x22:
            let n = Int(m[1]), at = Int(m[2]) | Int(m[3]) << 8
            XCTAssertLessThanOrEqual(n, 60); XCTAssertLessThanOrEqual(at + n, 4096)
            buffer.replaceSubrange(at..<at + n, with: m[4..<4 + n])
        case 0x1F:
            guard status & 0x80 != 0 else { error = 2; return }
            guard allowed, !(m[1] == 1 && refusesErase) else { error = 1; return }
            error = 0
            touched.insert(address)
            if m[1] == 1 { flash.replaceSubrange(address..<address + 4096, with: [UInt8](repeating: 0xFF, count: 4096)); return }
            guard m[1] == 0x51, (1...4096).contains(length) else { error = 3; return }
            writes += 1
            // Flash can only be cleared bit by bit, so writing over something old goes wrong.
            for i in 0..<length { flash[address + i] &= buffer[i] }
            if corruptWrites > 0 { corruptWrites -= 1; flash[address + 100] = 0; flash[address + 104] = 0 }
            if writes == unplugAfterWrites { plugged = false }
        case 0x8E: answer(checksAsNeither ? 0 : programIsGood ? 0xFA : 0xFE)
        case 0x11: status = 0; inBootloader = !programIsGood
        default: XCTFail("unexpected message \(m)")
        }
    }
}

final class FirmwareUpdateTests: XCTestCase {
    /// A made-up program with everything the checks look for.
    private func program(_ t: FirmwareTarget, minor: UInt8, major: UInt8, product: Int? = nil) -> [UInt8] {
        var p = (0..<t.size).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ Int(minor) &+ $0 >> 8) }
        func put(_ v: UInt32, at i: Int) { for b in 0..<4 { p[i + b] = UInt8(v >> (8 * b) & 255) } }
        put(0x2000_5FB0, at: 0); put(UInt32(t.start + 0x4DD), at: 4)
        let id = product ?? t.product
        p.replaceSubrange(0x3000..<0x300E, with: [0x12, 1, 0, 2, 0, 0, 0, 64, 0x05, 0x0B, UInt8(id & 255), UInt8(id >> 8), minor, major])
        put(FirmwareImage.sum(p), at: p.count - 4)
        return p
    }
    private func file(_ t: FirmwareTarget, _ p: [UInt8]) -> [UInt8] { [UInt8](repeating: 1, count: t.start) + p + [UInt8](repeating: 2, count: 4096) }
    private func setUp(_ t: FirmwareTarget) throws -> (FakeDevice, FirmwareUpdater, [UInt8]) {
        let new = program(t, minor: 8, major: 7), d = FakeDevice(t, old: program(t, minor: 0x25, major: 6))
        return (d, FirmwareUpdater(image: try FirmwareImage(file: file(t, new), for: t, version: "7.00.08"), bench: d), new)
    }
    private func failure(_ u: FirmwareUpdater) -> UpdateFailure? { do { try u.run { _ in }; return nil } catch { return error as? UpdateFailure } }

    func testReplacesOnlyTheProgram() throws {
        for t in [FirmwareTarget.receiver, .keyboard] {
            let (d, u, new) = try setUp(t)
            var steps: [UpdateStep] = []
            try u.run { steps.append($0) }
            XCTAssertEqual(d.program, new); XCTAssertFalse(d.inBootloader); XCTAssertTrue(d.outsideUntouched)
            XCTAssertEqual(d.touched, Set(stride(from: t.start, to: t.start + t.size, by: 4096)))
            XCTAssertEqual(steps.first, .starting); XCTAssertEqual(steps.suffix(2), [.checking, .restarting])
        }
    }

    func testStopsBeforeErasingWhenItIsNotWelcome() throws {
        for fault in [\FakeDevice.ignoresEnter, \.staysLocked, \.refusesErase] {
            let (d, u, _) = try setUp(.receiver), old = d.program
            d[keyPath: fault] = true
            XCTAssertEqual(failure(u), .nothingChanged)
            XCTAssertEqual(d.program, old); XCTAssertFalse(d.inBootloader, "back in normal use"); XCTAssertTrue(d.touched.isEmpty)
        }
    }

    func testInterruptedUpdateCanBeTriedAgain() throws {
        for after in [1, 7, 15] {
            let (d, u, new) = try setUp(.receiver)
            d.unplugAfterWrites = after
            XCTAssertEqual(failure(u), .unfinished)
            d.powerCycle(); XCTAssertTrue(d.inBootloader, "it must not start half a program")
            d.unplugAfterWrites = nil
            XCTAssertNil(failure(u)); XCTAssertEqual(d.program, new); XCTAssertFalse(d.inBootloader)
        }
    }

    func testBadWritesAreDoneAgain() throws {
        let (d, u, new) = try setUp(.keyboard)
        d.corruptWrites = 1
        XCTAssertNil(failure(u)); XCTAssertEqual(d.program, new); XCTAssertEqual(d.writes, 100)
        let (d2, u2, _) = try setUp(.receiver)
        d2.corruptWrites = .max
        XCTAssertEqual(failure(u2), .unfinished); XCTAssertTrue(d2.inBootloader)
    }

    func testDevicesThatCannotCheckOrDoNotReturn() throws {
        let (d, u, new) = try setUp(.receiver)
        d.checksAsNeither = true
        XCTAssertNil(failure(u)); XCTAssertEqual(d.program, new)
        let (d2, u2, _) = try setUp(.receiver)
        d2.neverStarts = true
        XCTAssertEqual(failure(u2), .didNotReturn)
    }

    func testRefusesWrongFiles() throws {
        let t = FirmwareTarget.receiver, good = program(t, minor: 8, major: 7)
        func problem(_ f: [UInt8], _ target: FirmwareTarget = .receiver, _ v: String = "7.00.08") -> FirmwareImage.Problem? {
            do { _ = try FirmwareImage(file: f, for: target, version: v); return nil } catch { return error as? FirmwareImage.Problem }
        }
        XCTAssertNil(problem(file(t, good)))
        var bad = file(t, good); bad[t.start + 5000] ^= 1
        XCTAssertEqual(problem(bad), .damaged)
        XCTAssertEqual(problem(Array(file(t, good).prefix(t.start + 100))), .tooShort)
        XCTAssertEqual(problem([UInt8](repeating: 0, count: 200_000)), .damaged)
        XCTAssertEqual(problem(file(t, good), .receiver, "7.00.09"), .wrongVersion)
        XCTAssertEqual(problem(file(t, program(t, minor: 8, major: 7, product: 0x1B1A))), .wrongDevice)
        XCTAssertNotNil(problem(file(t, good) + [UInt8](repeating: 0, count: 400_000), .keyboard))
    }

    /// Only asks the plugged-in receiver for its version. Run with KEYBOARD=1.
    func testFindsTheRealReceiver() throws {
        guard ProcessInfo.processInfo.environment["KEYBOARD"] != nil else { throw XCTSkip("needs the receiver") }
        let bench = USBBench(.receiver); defer { bench.close() }
        XCTAssertNil(bench.link(product: 0x1ACF, page: 0xFF00, reportID: 0, within: 0)); XCTAssertFalse(USBBench.isWaiting(.receiver))
        // The same search has to find a device that is there, or "not waiting" would mean nothing.
        XCTAssertTrue(USBBench.isPresent(product: 0x1ACE))
        let l = try XCTUnwrap(bench.link(product: 0x1ACE, page: 0xFF02, reportID: 2, within: 2))
        l.clear(); try l.send([0x12, 0x00])
        var reply: [UInt8]?
        while let r = l.receive(within: 1) { if r[0] == 0x12, r[1] == 0 { reply = r; break } }
        print("receiver", KeyboardInfo(reply: try XCTUnwrap(reply))?.receiver ?? "?")
    }

    /// Normal messages must never double as firmware messages.
    func testOrdinaryCommandsStayApart() {
        let firmware: Set<UInt8> = [0x7B, 0xFB, 0x7C, 0x82, 0x10, 0x8F, 0x20, 0x1F, 0x21, 0x8E, 0x11, 0x7F]
        for c: Command in [.readInfo, .readPower, .readLayout, .readOwnLighting, .allowComputerLighting(true), .selectProfile(1), .remap(from: 1, to: 2), .beginCombo(key: 1), .sleepAfter(1), .save] {
            XCTAssertFalse(firmware.contains(c.bytes[0]))
        }
    }
}
