import AppKit
@preconcurrency import ApplicationServices
import os

/// Every profile on the keyboard remembers its own wheel mode, and the Mac can't change it. So when the wheel
/// itself has switched profiles, PaintDeck keeps treating it as custom until the button beside it is pressed.
struct WheelState: Equatable {
    var keyboard = 0
    var held = false
    var isCustom: Bool { keyboard == 3 || held }
    /// 0 volume, 1 media, 2 brightness, 3 custom
    var mode: Int { isCustom ? 3 : keyboard }
    mutating func buttonPressed(_ mode: Int) { keyboard = mode; held = false }
}

/// In its custom mode the wheel also sends an ordinary scroll, and the keyboard can't be told not to.
/// This drops the scrolls that arrive together with a wheel report, and lets every other scroll through.
/// After switching profiles the same goes for the volume and track keys it sends there.
/// It sees scrolls and media keys only, never typing. macOS allows it once PaintDeck is on the list named by `setting`.
final class WheelFilter: @unchecked Sendable {
    /// macOS 27 renamed the Accessibility list; "Accessibility" there now holds only assistive apps.
    static var setting: String { if #available(macOS 27, *) { "System & App Protection Override" } else { "Accessibility" } }
    static var allowed: Bool { AXIsProcessTrusted() }
    /// macOS's own request puts PaintDeck on the list, but can open behind other windows, so the list is opened too.
    @MainActor static func ask() {
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }

    private let turned = NSCondition()
    private var turnedAt = -Double.infinity
    private var tap: CFMachPort?
    private var loop: CFRunLoop?
    private(set) var running = false
    /// For finding out why a scroll got through: steps blocked, steps let through.
    private(set) var blocked = 0, passed = 0

    /// macOS's event type for volume, track and similar keys.
    static let mediaKeys: UInt32 = 14
    /// Volume up and down, next and previous track (and their fast forward and rewind forms).
    static func isWheelKey(_ data1: Int) -> Bool { [0, 1, 17, 18, 19, 20].contains((data1 >> 16) & 0xFFFF) }
    private let log = Logger(subsystem: "com.nelnamara.paintdeck", category: "wheel")

    /// How long after a turn its scroll may come, and how long to wait for a turn that is reported late.
    static let after = 0.06, late = 0.015

    /// The keyboard reported a turn. Called from any thread.
    func wheelTurned() { turned.withLock { turnedAt = ProcessInfo.processInfo.systemUptime; turned.broadcast() } }

    /// Whether a scroll arriving now came from the keyboard's wheel.
    func isOurs() -> Bool {
        turned.withLock {
            let now = ProcessInfo.processInfo.systemUptime, end = Date().addingTimeInterval(Self.late)
            if now - turnedAt <= Self.after { return true }
            while turnedAt < now { if !turned.wait(until: end) { return turnedAt >= now } }
            return true
        }
    }

    private func countOurs() -> Bool { let ours = isOurs(); if ours { blocked += 1 } else { passed += 1 }; return ours }

    /// Returns false when macOS doesn't allow it.
    @MainActor @discardableResult func set(_ on: Bool) -> Bool {
        guard on != running else { return true }
        if !on {
            if let tap { CGEvent.tapEnable(tap: tap, enable: false); CFMachPortInvalidate(tap) }
            if let loop { CFRunLoopStop(loop) }
            log.notice("filter off, blocked \(self.blocked, privacy: .public), passed \(self.passed, privacy: .public)")
            tap = nil; loop = nil; running = false
            return true
        }
        let callback: CGEventTapCallBack = { _, type, event, me in
            let filter = Unmanaged<WheelFilter>.fromOpaque(me!).takeUnretainedValue()
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                if let tap = filter.tap { CGEvent.tapEnable(tap: tap, enable: true) }
                return Unmanaged.passUnretained(event)
            }
            // Trackpads scroll continuously; the wheel moves in steps.
            if type.rawValue == WheelFilter.mediaKeys {
                guard let e = NSEvent(cgEvent: event), e.subtype.rawValue == 8, WheelFilter.isWheelKey(e.data1), filter.countOurs() else { return Unmanaged.passUnretained(event) }
                return nil
            }
            guard type == .scrollWheel, event.getIntegerValueField(.scrollWheelEventIsContinuous) == 0, filter.countOurs() else { return Unmanaged.passUnretained(event) }
            return nil
        }
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                           eventsOfInterest: CGEventMask(1) << CGEventType.scrollWheel.rawValue | CGEventMask(1) << Self.mediaKeys, callback: callback,
                                           userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return false }
        log.notice("filter on")
        tap = port; running = true
        let ready = DispatchSemaphore(value: 0)
        let thread = Thread { [self] in
            loop = CFRunLoopGetCurrent()
            CFRunLoopAddSource(loop, CFMachPortCreateRunLoopSource(nil, port, 0), .commonModes)
            ready.signal()
            CFRunLoopRun()
        }
        thread.name = "wheel.filter"; thread.qualityOfService = .userInteractive
        thread.start(); ready.wait()
        return true
    }
}
