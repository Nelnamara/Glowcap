import Foundation

/// A device that updates can be exchanged with. Messages carry no report ID.
public protocol UpdateLink: AnyObject {
    func send(_ message: [UInt8]) throws
    /// The next message from the device, or nil when none comes in time.
    func receive(within seconds: TimeInterval) -> [UInt8]?
    /// Throws away anything that arrived earlier.
    func clear()
}

/// Finds devices by product number. The real one is USB; tests use a simulated keyboard.
public protocol UpdateBench: AnyObject {
    func link(product: Int, page: Int, reportID: UInt8, within seconds: TimeInterval) -> UpdateLink?
    func pause(_ seconds: TimeInterval)
}

public enum UpdateStep: Equatable, Sendable { case starting, erasing(Double), writing(Double), checking, restarting }

public enum UpdateFailure: Error, Equatable {
    /// It stopped before anything was erased. The device still has its old firmware.
    case nothingChanged
    /// It stopped halfway. The device waits in update mode and can be tried again.
    case unfinished
    /// Everything was written and checked, but the device hasn't come back.
    case didNotReturn
}

/// Replaces a device's firmware in the same order, with the same messages, as ASUS's updater.
public struct FirmwareUpdater {
    /// Every message the updater can send. Kept apart from `Command`, so nothing else in the app can reach these.
    enum Message: Equatable {
        case enter, readVersion, unlock, readStatus, address(Int), erase, length(Int), data(offset: Int, [UInt8]), write, check, restart

        static let mostData = 60
        var bytes: [UInt8] {
            switch self {
            case .enter: [0x7B, 0xAA] + Array("ASUS".utf8) + [0xAA]
            case .readVersion: [0x82]
            case .unlock: [0x10] + Array("ASUSHIDFWU".utf8)
            case .readStatus: [0x8F]
            case .address(let a): [0x20, UInt8(a & 255), UInt8(a >> 8 & 255), UInt8(a >> 16 & 255), UInt8(a >> 24 & 255)]
            case .erase: [0x1F, 0x01]
            case .length(let n): [0x21, UInt8(n & 255), UInt8(n >> 8)]
            case .data(let offset, let d): [0x22, UInt8(d.count), UInt8(offset & 255), UInt8(offset >> 8)] + d
            case .write: [0x1F, 0x51]
            case .check: [0x8E]
            case .restart: [0x11, 0xFF]
            }
        }
    }

    private enum Trouble: Error { case noAnswer, busy, refused(UInt8), badSum }

    let image: FirmwareImage
    let bench: UpdateBench
    private var target: FirmwareTarget { image.target }

    public init(image: FirmwareImage, bench: UpdateBench) { self.image = image; self.bench = bench }

    /// Blocks until the device is back. Call it off the main thread.
    public func run(progress: (UpdateStep) -> Void) throws {
        progress(.starting)
        let interrupted = bootloader(within: 0)
        guard let link = interrupted ?? enter() else { throw UpdateFailure.nothingChanged }
        do {
            try unlock(link)
            try erase(link, page: 0)
        } catch {
            // Nothing of the program is gone if the very first step was refused or never answered to.
            try? link.send(Message.restart.bytes)
            throw interrupted == nil && bench.link(product: target.product, page: target.page, reportID: target.reportID, within: 15) != nil ? UpdateFailure.nothingChanged : .unfinished
        }
        // From here on the old program is gone, so keep trying before giving up. ASUS makes three attempts too.
        for attempt in 1...3 {
            do { try replace(link, progress); break } catch {
                if attempt == 3 { throw UpdateFailure.unfinished }
                bench.pause(0.5)
            }
        }
        progress(.restarting)
        // It leaves at once, so this message may report an error even when it worked.
        try? link.send(Message.restart.bytes)
        bench.pause(1)
        guard bench.link(product: target.product, page: target.page, reportID: target.reportID, within: 30) != nil else {
            throw bootloader(within: 0) == nil ? UpdateFailure.didNotReturn : .unfinished
        }
    }

    private func bootloader(within seconds: TimeInterval) -> UpdateLink? { bench.link(product: target.bootloader, page: 0xFF00, reportID: 0, within: seconds) }

    private func enter() -> UpdateLink? {
        for _ in 0..<3 {
            guard let app = bench.link(product: target.product, page: target.page, reportID: target.reportID, within: 2) else { return bootloader(within: 5) }
            try? app.send(Message.enter.bytes)
            if let b = bootloader(within: 10) { bench.pause(0.5); return b }
        }
        return nil
    }

    private func ask(_ link: UpdateLink, _ m: Message) throws -> [UInt8] {
        for _ in 0..<3 {
            link.clear()
            try link.send(m.bytes)
            // It answers a question 8x with 0x.
            while let r = link.receive(within: 1) { if r.count > 3, r[0] & 0x7F == m.bytes[0] & 0x7F { return r } }
        }
        throw Trouble.noAnswer
    }

    private func unlock(_ link: UpdateLink) throws {
        _ = try ask(link, .readVersion)
        for _ in 0..<10 {
            try link.send(Message.unlock.bytes)
            bench.pause(0.05)
            if try ask(link, .readStatus)[1] & 0x80 != 0 { return }
        }
        throw Trouble.refused(0)
    }

    private func waitUntilIdle(_ link: UpdateLink) throws {
        for _ in 0..<250 {
            let r = try ask(link, .readStatus)
            if r[1] & 1 == 0 {
                guard r[2] == 0 else { throw Trouble.refused(r[2]) }
                return
            }
            bench.pause(0.02)
        }
        throw Trouble.busy
    }

    private func erase(_ link: UpdateLink, page: Int) throws {
        try link.send(Message.address(target.start + page * FirmwareTarget.pageSize).bytes)
        bench.pause(0.002)
        try link.send(Message.erase.bytes)
        bench.pause(0.05)
        try waitUntilIdle(link)
    }

    private func write(_ link: UpdateLink, page: Int) throws {
        let from = page * FirmwareTarget.pageSize, data = image.program[from..<from + FirmwareTarget.pageSize]
        try link.send(Message.address(target.start + from).bytes)
        bench.pause(0.002)
        try link.send(Message.length(data.count).bytes)
        bench.pause(0.002)
        for offset in stride(from: 0, to: data.count, by: Message.mostData) {
            try link.send(Message.data(offset: offset, Array(data.dropFirst(offset).prefix(Message.mostData))).bytes)
            bench.pause(0.001)
        }
        try link.send(Message.write.bytes)
        bench.pause(0.005)
        try waitUntilIdle(link)
    }

    private func replace(_ link: UpdateLink, _ progress: (UpdateStep) -> Void) throws {
        try unlock(link)
        let pages = target.size / FirmwareTarget.pageSize
        for p in 0..<pages { progress(.erasing(Double(p) / Double(pages))); try erase(link, page: p) }
        for p in 0..<pages { progress(.writing(Double(p) / Double(pages))); try write(link, page: p) }
        progress(.checking)
        // FA is good and FE is bad. ASUS's tool goes on when it's neither, because some devices can't check;
        // those check for themselves when they start.
        if try ask(link, .check)[1] == 0xFE { throw Trouble.badSum }
    }
}
