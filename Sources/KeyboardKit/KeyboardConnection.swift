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
    private struct Match { let kind: ConnectionKind; let product: Int; let page: Int; let reportID: UInt8 }
    private static let vendor = 0x0B05
    private static let matches = [
        Match(kind: .cable, product: 0x1AAE, page: 0xFF00, reportID: 0),
        Match(kind: .receiver, product: 0x1ACE, page: 0xFF02, reportID: 2),
    ]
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
    private var lastFrame = Date.distantPast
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
    private var current: Port? { ports.first { $0.match.kind == .cable } ?? ports.first }

    public func start() {
        let pages = Self.matches + [Self.lampPage, Self.eventPage].flatMap { page in Self.matches.map { Match(kind: $0.kind, product: $0.product, page: page, reportID: 0) } }
        let filters = pages.map {
            [kIOHIDVendorIDKey: Self.vendor, kIOHIDProductIDKey: $0.product, kIOHIDPrimaryUsagePageKey: $0.page] as [String: Any]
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
            if r != kIOReturnSuccess { NSLog("PaintDeck: could not open HID manager: %x", r) }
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
        lock.withLock { ports.removeAll { $0.device == device }; lampPorts.removeAll { $0.device == device }; eventPorts.removeAll { $0 == device }; drawing = false }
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

    private func exchangeOnce(_ command: Command, timeout: TimeInterval, over kind: ConnectionKind? = nil) throws -> [UInt8] {
        try sendQueue.sync {
            guard let port = lock.withLock({ kind == nil ? current : ports.first { $0.match.kind == kind } }) else { throw KeyboardError.notConnected }
            lock.withLock { replies.removeAll() }
            while replyArrived.wait(timeout: .now()) == .success {}

            let body = command.bytes
            var packet = [UInt8](repeating: 0, count: Self.reportSize)
            let offset = port.match.reportID == 0 ? 0 : 1
            if offset == 1 { packet[0] = port.match.reportID }
            packet.replaceSubrange(offset..<offset + body.count, with: body)
            let r = IOHIDDeviceSetReport(port.device, kIOHIDReportTypeOutput, CFIndex(port.match.reportID), packet, packet.count)
            guard r == kIOReturnSuccess else { throw KeyboardError.system(r) }

            let deadline = DispatchTime.now() + timeout
            while replyArrived.wait(timeout: deadline) == .success {
                let reply: [UInt8]? = lock.withLock { replies.isEmpty ? nil : replies.removeFirst() }
                guard let reply else { continue }
                if reply[0] == 0xFF, reply[1] == 0xAA { throw KeyboardError.rejected }
                if reply[0] == body[0], reply[1] == body[1] { return reply }
            }
            throw KeyboardError.noReply
        }
    }

    public func send(_ commands: [Command]) throws { for c in commands { try exchange(c) } }

    // MARK: Readable helpers

    public func info() throws -> KeyboardInfo? { KeyboardInfo(reply: try exchange(.readInfo), over: kind ?? .receiver) }
    /// The receiver answers this by itself, also while the keyboard is on the cable.
    public func receiverVersion() throws -> String? { KeyboardInfo(reply: try exchangeOnce(.readInfo, timeout: 0.8, over: .receiver), over: .receiver)?.receiver }
    public func power() throws -> PowerInfo? { PowerInfo(reply: try exchange(.readPower)) }
    public func wheelMode() throws -> Int { let r = try exchange(.readWheelMode); return r.count > 4 ? Int(r[4]) : 0 }

    // MARK: Lights drawn by the computer

    private func writeLamps(_ report: [UInt8]) throws {
        guard let port = lock.withLock({ lampPorts.first { $0.match.kind == current?.match.kind } }) else { throw KeyboardError.notConnected }
        let r = IOHIDDeviceSetReport(port.device, kIOHIDReportTypeFeature, CFIndex(report[0]), report, report.count)
        guard r == kIOReturnSuccess else { throw KeyboardError.system(r) }
    }

    /// True while a computer is drawing the lights. Asks the keyboard, so it also notices a sleep or a crash.
    public func checkDrawing() throws -> Bool {
        let reply = try exchange(.readOwnLighting)
        let on = reply.count > 4 && reply[4] == 0
        lock.withLock { drawing = on }
        return on
    }

    /// True when the keyboard took its lights back without being asked, so what was sent isn't showing.
    public func lostLights() throws -> Bool { try lock.withLock({ drawing }) && !checkDrawing() }

    /// Paints the given keys, or every key when `only` is nil. Other lights keep their color.
    public func show(_ colors: [String: RGB], brightness: Int, only: Set<String>? = nil) throws {
        if !lock.withLock({ drawing }) {
            try exchange(.allowComputerLighting(true))
            try writeLamps([6, 0])
            lock.withLock { drawing = true }
        }
        // The keyboard asks for at least 33 ms between frames.
        let wait = 0.033 - Date().timeIntervalSince(lastFrame)
        if wait > 0 { Thread.sleep(forTimeInterval: wait) }
        let lamps = ScopeII96.keys.filter { only?.contains($0.id) ?? true }.flatMap { key in
            (ScopeII96.lampsByID[key.id] ?? []).map { ($0, (colors[key.id] ?? .off).dimmed(brightness)) }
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

    /// Hands the lights back, so the keyboard runs its own effect again.
    public func stopDrawing() throws {
        // Forget it first: if a message below fails, the next frame has to take the lights again.
        lock.withLock { drawing = false }
        try writeLamps([6, 1])
        try exchange(.allowComputerLighting(false))
    }
}
