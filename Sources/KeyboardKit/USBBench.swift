import Foundation
import IOKit.hid

/// The real devices, for the length of one update.
public final class USBBench: UpdateBench, @unchecked Sendable {
    private final class Link: UpdateLink, @unchecked Sendable {
        let device: IOHIDDevice, product: Int, page: Int
        var reportID: UInt8 = 0
        private let arrived = NSCondition()
        private var waiting: [[UInt8]] = []

        init(_ d: IOHIDDevice, _ product: Int, _ page: Int) { device = d; self.product = product; self.page = page }

        func send(_ message: [UInt8]) throws {
            var packet = [UInt8](repeating: 0, count: 64)
            let offset = reportID == 0 ? 0 : 1
            if offset == 1 { packet[0] = reportID }
            packet.replaceSubrange(offset..<offset + message.count, with: message)
            let r = IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, CFIndex(reportID), packet, packet.count)
            guard r == kIOReturnSuccess else { throw KeyboardError.system(r) }
        }
        func receive(within seconds: TimeInterval) -> [UInt8]? {
            let end = Date().addingTimeInterval(seconds)
            arrived.lock(); defer { arrived.unlock() }
            while waiting.isEmpty { if !arrived.wait(until: end) { return nil } }
            return waiting.removeFirst()
        }
        func clear() { arrived.withLock { waiting = [] } }
        func got(_ data: [UInt8]) { arrived.withLock { waiting.append(data); arrived.signal() } }
    }

    private static let vendor = 0x0B05
    private let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
    private let lock = NSLock()
    private var links: [Link] = []
    private var loop: CFRunLoop?

    /// True when a device is sitting in update mode, which is where an interrupted update leaves it.
    public static func isWaiting(_ target: FirmwareTarget) -> Bool { isPresent(product: target.bootloader) }
    /// True while the device is plugged in and in normal use.
    public static func isPluggedIn(_ target: FirmwareTarget) -> Bool { isPresent(product: target.product) }
    static func isPresent(product: Int) -> Bool {
        let match = IOServiceMatching(kIOHIDDeviceKey) as NSMutableDictionary
        match[kIOHIDVendorIDKey] = vendor; match[kIOHIDProductIDKey] = product
        let s = IOServiceGetMatchingService(kIOMainPortDefault, match)
        if s != 0 { IOObjectRelease(s) }
        return s != 0
    }

    public init(_ target: FirmwareTarget) {
        let filters = [(target.product, target.page), (target.bootloader, 0xFF00)].map {
            [kIOHIDVendorIDKey: Self.vendor, kIOHIDProductIDKey: $0.0, kIOHIDPrimaryUsagePageKey: $0.1] as [String: Any]
        }
        IOHIDManagerSetDeviceMatchingMultiple(manager, filters as CFArray)
        let me = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(manager, { ctx, _, _, d in
            let me = Unmanaged<USBBench>.fromOpaque(ctx!).takeUnretainedValue()
            let number = { (k: String) in IOHIDDeviceGetProperty(d, k as CFString) as? Int ?? 0 }
            let link = Link(d, number(kIOHIDProductIDKey), number(kIOHIDPrimaryUsagePageKey))
            me.lock.withLock { me.links.append(link) }
        }, me)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, { ctx, _, _, d in
            let me = Unmanaged<USBBench>.fromOpaque(ctx!).takeUnretainedValue()
            me.lock.withLock { me.links.removeAll { $0.device == d } }
        }, me)
        IOHIDManagerRegisterInputReportCallback(manager, { ctx, _, sender, _, id, bytes, count in
            guard let sender else { return }
            let me = Unmanaged<USBBench>.fromOpaque(ctx!).takeUnretainedValue(), d = Unmanaged<IOHIDDevice>.fromOpaque(sender).takeUnretainedValue()
            let data = Array(UnsafeBufferPointer(start: bytes, count: count))
            me.lock.withLock { me.links.first { $0.device == d } }?.got(id != 0 && data.first == UInt8(truncatingIfNeeded: id) ? Array(data.dropFirst()) : data)
        }, me)
        let ready = DispatchSemaphore(value: 0)
        let thread = Thread { [self] in
            loop = CFRunLoopGetCurrent()
            IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetCurrent(), CFRunLoopMode.defaultMode.rawValue)
            IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
            ready.signal()
            CFRunLoopRun()
        }
        thread.name = "firmware.hid"
        thread.qualityOfService = .userInitiated
        thread.start()
        ready.wait()
        // Devices already plugged in are announced a moment after opening.
        Thread.sleep(forTimeInterval: 0.3)
    }

    /// Must be called when done; the callbacks point at this object.
    public func close() {
        guard let loop else { return }
        let done = DispatchSemaphore(value: 0)
        CFRunLoopPerformBlock(loop, CFRunLoopMode.defaultMode.rawValue) { [self] in
            IOHIDManagerUnscheduleFromRunLoop(manager, loop, CFRunLoopMode.defaultMode.rawValue)
            IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
            CFRunLoopStop(loop)
            done.signal()
        }
        CFRunLoopWakeUp(loop)
        done.wait()
        self.loop = nil
    }

    public func link(product: Int, page: Int, reportID: UInt8, within seconds: TimeInterval) -> UpdateLink? {
        let end = Date().addingTimeInterval(seconds)
        repeat {
            if let l = lock.withLock({ links.last { $0.product == product && $0.page == page } }) { l.reportID = reportID; return l }
            if seconds > 0 { Thread.sleep(forTimeInterval: 0.05) }
        } while Date() < end
        return nil
    }

    public func pause(_ seconds: TimeInterval) { Thread.sleep(forTimeInterval: seconds) }
}
