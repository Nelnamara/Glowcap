import Foundation
import IOKit.hid

public enum KeyboardError: Error, Equatable, LocalizedError {
    case notConnected, rejected, noReply, system(Int32)
    public var errorDescription: String? {
        switch self {
        case .notConnected: "The keyboard isn't connected."
        case .rejected: "The keyboard refused that setting."
        case .noReply: "The keyboard didn't answer. It may be asleep: press a key and try again."
        case .system(let c): "macOS couldn't reach the keyboard (error \(String(UInt32(bitPattern: c), radix: 16)))."
        }
    }
}

/// Something the keyboard announces by itself.
public enum KeyboardEvent: Equatable, Sendable {
    case wheel(up: Bool), wheelMode(Int), awake, asleep, other

    /// `r` starts after the report ID.
    init?(report r: [UInt8]) {
        guard r.count > 3, r[0] != 0x71 else { return nil }
        switch (r[0], r[1]) {
        case (0x72, 1): self = .wheel(up: true)
        case (0x72, 4): self = .wheel(up: false)
        case (0x91, _) where r[3] <= 3: self = .wheelMode(Int(r[3]))
        case (0x81, 3): self = r[3] == 1 ? .awake : .asleep
        case (0x70, _): self = .other
        default: return nil
        }
    }
}

public enum ConnectionKind: String, Sendable {
    case receiver, cable
}

/// Finds the keyboard's settings interface and exchanges messages with it, one at a time.
/// It never opens the interface that carries typing. The channel that announces wheel turns also
/// lists which keys are down; those reports are thrown away here, before anything looks at them.
public final class KeyboardConnection: @unchecked Sendable {
    private struct Match {
        let kind: ConnectionKind, product: Int, page: Int, reportID: UInt8
        /// nil for the Omni receiver, which can carry any of several keyboards.
        let model: KeyboardModel?
    }
    static let vendor = 0x0B05
    static let omni = 0x1ACE
    private static let matches = [Match(kind: .receiver, product: omni, page: 0xFF02, reportID: 2, model: nil)] + KeyboardModel.all.flatMap { m in
        m.cable.map { Match(kind: .cable, product: $0, page: 0xFF00, reportID: 0, model: m) } + m.dongle.map { Match(kind: .receiver, product: $0, page: 0xFF00, reportID: 0, model: m) }
    }
    private static let reportSize = 64
    /// The standard "lamp array" interface, where per-key colors go.
    private static let lampPage = 0x59
    /// Where the keyboard announces things, on reports 3 and up. Reports 1 and 2 are ordinary media keys.
    private static let eventPage = 0x0C

    private final class Port {
        let device: IOHIDDevice, match: Match
        init(_ d: IOHIDDevice, _ m: Match) { device = d; match = m }
    }

    private let sendQueue = DispatchQueue(label: "keyboard.send")
    private let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
    private let lock = NSLock()
    private var ports: [Port] = []
    private var lampPorts: [Port] = []
    private var eventPorts: [IOHIDDevice] = []
    private var drawing = false
    /// The built-in effect the keyboard last said it had, to go back to after painting.
    private var ownEffect: Effect?
    /// Set once the keyboard has said that a computer is painting it. Not every model does.
    private var tellsPainting = false
    private var lastFrame = Date.distantPast
    private var model = KeyboardModel.scopeII96
    private var board = Board.scopeII96
    /// Some keyboards show several interfaces that look alike. This is the one that answered.
    private var answering: IOHIDDevice?
    /// What the keyboard said about its own lights, and which device said so.
    private var lamps: (list: [Lamp], model: String, device: IOHIDDevice)?
    private var lampMap: [String: [UInt8]]?
    private var replies: [[UInt8]] = []
    private let replyArrived = DispatchSemaphore(value: 0)

    /// Called on a background queue whenever the keyboard or its receiver appears or goes away.
    public var onChange: (@Sendable (ConnectionKind?) -> Void)?
    /// Called on a background queue.
    public var onEvent: (@Sendable (KeyboardEvent) -> Void)?

    /// Every report as it arrives, for the hardware check tool.
    public var onRaw: (@Sendable ([UInt8]) -> Void)?

    public init() {}

    public var kind: ConnectionKind? { lock.withLock { current?.match.kind } }
    /// The USB number of what is plugged in: the keyboard on its cable, or its receiver.
    public var product: Int? { lock.withLock { current?.match.product } }
    private var current: Port? {
        let cable = ports.filter { $0.match.kind == .cable }, all = cable.isEmpty ? ports : cable
        return all.first { $0.device == answering } ?? all.first
    }

    public func start() {
        // Only the family these were seen on. Another model may keep its typing on the same interface, and that must stay closed.
        let extra = Self.matches.filter { $0.model?.hasWheel ?? true }.flatMap { m in [Self.lampPage, Self.eventPage].map { (m.product, $0) } }
        let filters = (Self.matches.map { ($0.product, $0.page) } + extra).map {
            [kIOHIDVendorIDKey: Self.vendor, kIOHIDProductIDKey: $0.0, kIOHIDPrimaryUsagePageKey: $0.1] as [String: Any]
        }
        IOHIDManagerSetDeviceMatchingMultiple(manager, filters as CFArray)
        let me = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(manager, { ctx, _, _, device in
            Unmanaged<KeyboardConnection>.fromOpaque(ctx!).takeUnretainedValue().added(device)
        }, me)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, { ctx, _, _, device in
            Unmanaged<KeyboardConnection>.fromOpaque(ctx!).takeUnretainedValue().removed(device)
        }, me)
        IOHIDManagerRegisterInputReportCallback(manager, { ctx, _, sender, _, id, bytes, count in
            let me = Unmanaged<KeyboardConnection>.fromOpaque(ctx!).takeUnretainedValue(), id = UInt8(truncatingIfNeeded: id)
            if let sender, me.isEventPort(Unmanaged<IOHIDDevice>.fromOpaque(sender).takeUnretainedValue()) {
                guard id >= 3, count > 4, bytes[1] != 0x71 else { return }
                if let event = KeyboardEvent(report: Array(UnsafeBufferPointer(start: bytes + 1, count: count - 1))) { me.onEvent?(event) }
                return
            }
            me.received(id: id, Array(UnsafeBufferPointer(start: bytes, count: count)))
        }, me)
        // A run loop thread, not a dispatch queue: IOHIDManager asserts when a device
        // shows up after a queue-based manager has been activated.
        let thread = Thread { [manager] in
            IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetCurrent(), CFRunLoopMode.defaultMode.rawValue)
            let r = IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
            if r != kIOReturnSuccess { NSLog("Glowcap: could not open HID manager: %x", r) }
            CFRunLoopRun()
        }
        thread.name = "keyboard.hid"
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    private func added(_ device: IOHIDDevice) {
        let product = IOHIDDeviceGetProperty(device, kIOHIDProductIDKey as CFString) as? Int
        guard let match = Self.matches.first(where: { $0.product == product }) else { return }
        let page = IOHIDDeviceGetProperty(device, kIOHIDPrimaryUsagePageKey as CFString) as? Int
        if page == Self.eventPage { lock.withLock { eventPorts.append(device) }; return }
        if page == Self.lampPage {
            lock.withLock { lampPorts.append(Port(device, match)) }
            return
        }
        lock.withLock { ports.append(Port(device, match)) }
        onChange?(kind)
    }

    private func removed(_ device: IOHIDDevice) {
        lock.withLock { ports.removeAll { $0.device == device }; lampPorts.removeAll { $0.device == device }; eventPorts.removeAll { $0 == device }; if answering == device { answering = nil }; drawing = false }
        onChange?(kind)
    }

    private func isEventPort(_ device: IOHIDDevice) -> Bool { lock.withLock { eventPorts.contains(device) } }

    private func received(id: UInt8, _ data: [UInt8]) {
        // With a numbered report the ID is the first byte.
        let body = id != 0 && data.first == id ? Array(data.dropFirst()) : data
        onRaw?(body)
        guard body.count > 2 else { return }
        if body[0] == 0x70 { onEvent?(.other); return }
        lock.withLock { replies.append(body) }
        replyArrived.signal()
    }

    /// Sends one message and returns the keyboard's answer. Blocks; call it off the main thread.
    /// The keyboard turns a message away when it is busy (just awake, or another program is
    /// talking to it), so a refusal only counts after a few tries.
    @discardableResult
    public func exchange(_ command: Command, timeout: TimeInterval = 0.8) throws -> [UInt8] {
        for pause in [0.05, 0.15] {
            do { return try exchangeOnce(command, timeout: timeout) } catch KeyboardError.rejected { Thread.sleep(forTimeInterval: pause) }
        }
        return try exchangeOnce(command, timeout: timeout)
    }

    private func exchangeOnce(_ command: Command, timeout: TimeInterval, on chosen: Port? = nil) throws -> [UInt8] {
        try exchangeOnce(command.bytes, timeout: timeout, on: chosen, isAnswer: command.isAnswered)
    }

    private func exchangeOnce(_ body: [UInt8], reportID: UInt8? = nil, timeout: TimeInterval, on chosen: Port?, isAnswer: ([UInt8]) -> Bool) throws -> [UInt8] {
        try sendQueue.sync {
            guard let port = lock.withLock({ chosen ?? current }) else { throw KeyboardError.notConnected }
            lock.withLock { replies.removeAll() }
            while replyArrived.wait(timeout: .now()) == .success {}

            var packet = [UInt8](repeating: 0, count: Self.reportSize)
            let id = reportID ?? port.match.reportID, offset = id == 0 ? 0 : 1
            if offset == 1 { packet[0] = id }
            packet.replaceSubrange(offset..<offset + body.count, with: body)
            let r = IOHIDDeviceSetReport(port.device, kIOHIDReportTypeOutput, CFIndex(id), packet, packet.count)
            guard r == kIOReturnSuccess else { throw KeyboardError.system(r) }

            let deadline = DispatchTime.now() + timeout
            while replyArrived.wait(timeout: deadline) == .success {
                let reply: [UInt8]? = lock.withLock { replies.isEmpty ? nil : replies.removeFirst() }
                guard let reply else { continue }
                if reply[0] == 0xFF, reply[1] == 0xAA { throw KeyboardError.rejected }
                if isAnswer(reply) { return reply }
            }
            throw KeyboardError.noReply
        }
    }

    public func send(_ commands: [Command]) throws { for c in commands { try exchange(c) } }

    // MARK: Which keyboard is it

    public enum Identity: Sendable {
        /// `iso` is nil when it didn't say, for example because it's asleep.
        case known(KeyboardModel, iso: Bool?)
        /// The receiver listed only devices Glowcap doesn't know.
        case unknown([Int])
        /// The receiver gave no list, or an empty one.
        case silent
    }

    /// Asks once what is connected. After `use(_:board:)` everything else is sent in that model's way.
    public func identify() throws -> Identity {
        let (port, twins): (Port?, [Port]) = lock.withLock { let c = current; return (c, ports.filter { $0.match.product == c?.match.product }) }
        guard var port else { throw KeyboardError.notConnected }
        if twins.count > 1, let real = twins.first(where: { (try? exchangeOnce(.readInfo, timeout: 0.4, on: $0)).map { $0[4] != 0xFA } ?? false }) {
            port = real
            lock.withLock { answering = real.device }
        }
        var model = port.match.model
        if model == nil {
            // Report 1 is the receiver's own channel. This question only lists what is paired.
            guard let r = try? exchangeOnce([0xA0, 0, 0], reportID: 1, timeout: 0.8, on: port, isAnswer: { $0[0] == 0xA0 }) else { return .silent }
            let paired = Self.paired(r).filter { !Self.mice.contains($0) }
            guard !paired.isEmpty else { return .silent }
            model = paired.lazy.compactMap { n in KeyboardModel.all.first { $0.omni == n } }.first
            if model == nil { return .unknown(paired) }
        }
        let iso = (try? exchangeOnce(.readLayout, timeout: 0.8, on: port)).flatMap(Self.isISO)
        // Asleep it may not describe its lights, so this is tried again when it wakes.
        if model!.canPaint, !model!.usesLampArray(iso: iso ?? false), let lampPort = lock.withLock({ currentLampPort }),
           lock.withLock({ lamps?.device != lampPort.device || lamps?.model != model!.id }), let list = try? readLamps(), !list.isEmpty {
            lock.withLock { lamps = (list, model!.id, lampPort.device) }
        }
        return .known(model!, iso: iso)
    }

    private var currentLampPort: Port? { lampPorts.first { $0.match.product == current?.match.product } }

    /// Asks the keyboard to describe each of its lights. Changes nothing on it.
    public func readLamps() throws -> [Lamp] {
        guard let port = lock.withLock({ currentLampPort }) else { throw KeyboardError.notConnected }
        func get(_ id: Int, _ size: Int) throws -> [UInt8] {
            var b = [UInt8](repeating: 0, count: size), n = CFIndex(size)
            let r = IOHIDDeviceGetReport(port.device, kIOHIDReportTypeFeature, id, &b, &n)
            guard r == kIOReturnSuccess else { throw KeyboardError.system(r) }
            return Array(b.prefix(n))
        }
        let about = try get(1, 23)
        guard about.count == 23, about[2] == 0 else { return [] }
        // Start at the first; each answer moves on to the next.
        let first: [UInt8] = [2, 0, 0], r = IOHIDDeviceSetReport(port.device, kIOHIDReportTypeFeature, 2, first, first.count)
        guard r == kIOReturnSuccess else { throw KeyboardError.system(r) }
        return try (0..<Int(about[1])).compactMap { _ in Lamp(report: try get(3, 29)) }
    }

    /// ASUS mice that share the same receiver.
    private static let mice: Set<Int> = [0x1B65, 0x1C0E, 0x1D4E, 0x1A94, 0x1AD7, 0x1A72, 0x1A68, 0x1A6A, 0x1B1A, 0x1B18, 0x1B68, 0x1B69]

    /// Four bytes per device: its product number, low byte first, and two more. A zero ends the list.
    static func paired(_ r: [UInt8]) -> [Int] {
        stride(from: 4, to: r.count - 1, by: 4).lazy.map { Int(r[$0]) | Int(r[$0 + 1]) << 8 }.prefix { $0 != 0 }.map { $0 }
    }

    private static let europe: Set<UInt8> = [3, 4, 5, 7, 8, 11, 12, 15, 18, 19, 20, 23, 25]
    static func isISO(_ r: [UInt8]) -> Bool? { r.count > 5 && r[5] != 0 ? europe.contains(r[5]) : nil }

    public func use(_ model: KeyboardModel, board: Board) { lock.withLock { if model.id != self.model.id || board.id != self.board.id { drawing = false; ownEffect = nil; tellsPainting = false }
        self.model = model; self.board = board
        lampMap = lamps.flatMap { $0.model == model.id ? Lamps.assign($0.list, to: board) : nil }
    } }
    private var now: (model: KeyboardModel, board: Board) { lock.withLock { (model, board) } }
    /// The lamp numbers under each key when the lights go through the lamp array, nil when they go by light number.
    private var lampIDs: [String: [UInt8]]? {
        lock.withLock {
            if model.usesLampArray(iso: board.isISO) { return ScopeII96.lampsByID }
            guard model.lighting != .zones, let lamps, currentLampPort?.device == lamps.device else { return nil }
            return lampMap
        }
    }

    // MARK: Readable helpers

    public func info() throws -> KeyboardInfo? {
        let r = try exchange(.readInfo), match = lock.withLock { current?.match }
        let info = KeyboardInfo(reply: r, over: match?.kind ?? .receiver, omni: match?.model == nil, style: now.model.version)
        if let info, !info.asleep, let e = Effect(rawValue: info.effect) { lock.withLock { ownEffect = e } }
        return info
    }
    /// The Omni receiver answers this by itself, also while the keyboard is on the cable.
    public func receiverVersion() throws -> String? {
        guard let port = lock.withLock({ ports.first { $0.match.model == nil } }) else { return nil }
        return KeyboardInfo(reply: try exchangeOnce(.readInfo, timeout: 0.8, on: port), over: .receiver)?.receiver
    }
    /// nil for models without a battery, which are not asked.
    public func power() throws -> PowerInfo? { try now.model.battery.flatMap { PowerInfo(reply: try exchange(.readPower), percentAt: $0) } }
    public func wheelMode() throws -> Int { guard now.model.hasWheel else { return 0 }; let r = try exchange(.readWheelMode); return r.count > 4 ? Int(r[4]) : 0 }

    // MARK: Lights drawn by the computer

    private func writeLamps(_ report: [UInt8]) throws {
        guard let port = lock.withLock({ currentLampPort }) else { throw KeyboardError.notConnected }
        let r = IOHIDDeviceSetReport(port.device, kIOHIDReportTypeFeature, CFIndex(report[0]), report, report.count)
        guard r == kIOReturnSuccess else { throw KeyboardError.system(r) }
    }

    /// Whether painting goes through the lamp array. Handing that back brings the keyboard's saved lighting back too.
    public var usesLamps: Bool { lampIDs != nil }

    /// True while a computer is drawing the lights. Asks the keyboard, so it also notices a sleep or a crash.
    public func checkDrawing() throws -> Bool {
        let model = now.model, on: Bool
        if lampIDs != nil {
            let reply = try exchange(.readOwnLighting)
            on = reply.count > 4 && reply[4] == 0
        } else {
            guard model.canPaint, let info = try info() else { return false }
            let (was, tells) = lock.withLock { () -> (Bool, Bool) in
                if info.effect == Self.computerDraws { tellsPainting = true }
                return (drawing, tellsPainting)
            }
            on = Self.isPainted(info, tells: tells, was: was)
        }
        lock.withLock { drawing = on }
        return on
    }

    /// A Scope II 96 on the cable goes on naming its own effect while it is painted, so then only what was sent counts.
    static func isPainted(_ info: KeyboardInfo, tells: Bool, was: Bool) -> Bool {
        !info.asleep && (tells ? info.effect == computerDraws : was)
    }

    /// What some keyboards say their effect is while a computer paints them.
    private static let computerDraws: UInt8 = 0xF1

    /// True when the keyboard took its lights back without being asked, so what was sent isn't showing.
    public func lostLights() throws -> Bool { try lock.withLock({ drawing }) && !checkDrawing() }

    /// Paints the given keys, or every key when `only` is nil. Other lights keep their color.
    public func show(_ colors: [String: RGB], brightness: Int, only: Set<String>? = nil) throws {
        let (model, board) = now
        guard model.canPaint else { return }
        guard let ids = lampIDs else { return try paint(colors, brightness: brightness, only: only, board: board) }
        if !lock.withLock({ drawing }) {
            try exchange(.allowComputerLighting(true))
            try writeLamps([6, 0])
            lock.withLock { drawing = true }
        }
        // The keyboard asks for at least 33 ms between frames.
        let wait = 0.033 - Date().timeIntervalSince(lastFrame)
        if wait > 0 { Thread.sleep(forTimeInterval: wait) }
        let lamps = board.keys.filter { only?.contains($0.id) ?? true }.flatMap { key in
            (ids[key.id] ?? []).map { ($0, (colors[key.id] ?? .off).dimmed(brightness)) }
        }
        for start in stride(from: 0, to: lamps.count, by: 8) {
            let part = lamps[start..<min(start + 8, lamps.count)]
            var ids = [UInt8](repeating: 0, count: 16), values = [UInt8](repeating: 0, count: 32)
            for (i, (lamp, c)) in part.enumerated() {
                ids[i * 2] = lamp
                values.replaceSubrange(i * 4..<i * 4 + 4, with: [c.r, c.g, c.b, 255])
            }
            try writeLamps([4, UInt8(part.count), start + 8 >= lamps.count ? 1 : 0] + ids + values)
        }
        lastFrame = Date()
    }

    private func paint(_ colors: [String: RGB], brightness: Int, only: Set<String>?, board: Board) throws {
        // Taking the lights over clears them, so the first picture has to be a whole one.
        let some = lock.withLock { drawing } ? only : nil
        let lights = board.keys.filter { some?.contains($0.id) ?? true }.flatMap { key in
            (board.lights[key.id] ?? []).map { Command.Light(id: $0, color: (colors[key.id] ?? .off).dimmed(brightness)) }
        }
        let wait = 0.033 - Date().timeIntervalSince(lastFrame)
        if wait > 0 { Thread.sleep(forTimeInterval: wait) }
        lastFrame = Date()
        for start in stride(from: 0, to: lights.count, by: Command.maxPaint) { try exchange(.paint(Array(lights[start..<min(start + Command.maxPaint, lights.count)]))) }
        lock.withLock { drawing = true }
    }

    /// Hands the lights back, so the keyboard runs its own effect again, or the one in `commands`.
    /// Brightness and color are for keyboards that have to be given their effect again.
    public func stopDrawing(showing commands: [Command]? = nil, brightness: Int = 100, color: RGB = RGB(255, 138, 31)) throws {
        // Forget it first: if a message below fails, the next frame has to take the lights again.
        lock.withLock { drawing = false }
        let model = now.model
        guard lampIDs != nil else {
            guard model.canPaint else { return }
            // Only an effect ends the painting. Choosing a profile, even another one, leaves the painted colors on.
            if let commands { return try send(commands) }
            _ = try? info()
            let effect = lock.withLock { ownEffect } ?? .wave
            return try send(model.commands(for: effect, brightness: brightness, color: color))
        }
        try writeLamps([6, 1])
        try exchange(.allowComputerLighting(false))
        if let commands { try send(commands) }
    }
}
