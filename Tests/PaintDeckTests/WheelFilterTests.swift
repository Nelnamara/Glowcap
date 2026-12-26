import XCTest
@testable import PaintDeck

final class WheelFilterTests: XCTestCase {
    func testOnlyScrollsThatComeWithATurnAreOurs() {
        let f = WheelFilter()
        XCTAssertFalse(f.isOurs(), "a mouse's scroll must get through")
        f.wheelTurned()
        XCTAssertTrue(f.isOurs())
        Thread.sleep(forTimeInterval: WheelFilter.after + 0.02)
        XCTAssertFalse(f.isOurs(), "an old turn must not swallow a mouse's scroll")
    }

    func testATurnReportedJustAfterItsScroll() {
        let f = WheelFilter()
        DispatchQueue.global(qos: .userInteractive).asyncAfter(deadline: .now() + 0.004) { f.wheelTurned() }
        XCTAssertTrue(f.isOurs())
    }

    func testOnlyVolumeAndTrackKeysCanBeBlocked() {
        func key(_ code: Int) -> Int { code << 16 | 0x0A00 }
        for code in [0, 1, 17, 18] { XCTAssertTrue(WheelFilter.isWheelKey(key(code))) }
        for code in [2, 3, 7, 16] { XCTAssertFalse(WheelFilter.isWheelKey(key(code)), "brightness, mute and play must get through") }
    }

    func testTheWheelStaysCustomAcrossProfilesUntilItsButtonIsPressed() {
        var w = WheelState(keyboard: 3)
        XCTAssertTrue(w.isCustom)
        w.held = true; w.keyboard = 0 // the next profile is on volume
        XCTAssertEqual(w.mode, 3)
        w.buttonPressed(1)
        XCTAssertEqual(w.mode, 1)
    }
}
