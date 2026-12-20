import XCTest
@testable import PoyoluCore

final class PageClearanceTests: XCTestCase {
    private func portrait(y: CGFloat, height: CGFloat = 48, onTop: Bool = false,
                          keyboard: CGFloat = 0) -> PageClearance {
        PageClearance(height: 932, safeTop: 59, safeBottom: 34,
                      toolbar: CGRect(x: 16, y: y, width: 398, height: height),
                      onTop: onTop, keyboard: keyboard)
    }

    func testProMaxBottomControls() {
        let normal = portrait(y: 850)
        XCTAssertEqual(normal.top, 59)
        XCTAssertEqual(normal.bottom, 82)
        XCTAssertEqual(portrait(y: 796, height: 102).bottom, 136)
        XCTAssertEqual(portrait(y: 868, height: 30).bottom, 64)
    }

    func testTopControlsAndHomeIndicator() {
        let normal = portrait(y: 66, onTop: true)
        XCTAssertEqual(normal.top, 114)
        XCTAssertEqual(normal.bottom, 34)
        XCTAssertEqual(portrait(y: 66, height: 100, onTop: true).top, 166)
        XCTAssertEqual(portrait(y: 62, height: 30, onTop: true).top, 92)
        XCTAssertEqual(portrait(y: 905, height: 12).bottom, 34)
    }

    func testKeyboardOverlapsBar() {
        XCTAssertEqual(portrait(y: 850, keyboard: 346).bottom, 346)
        XCTAssertEqual(portrait(y: 850, keyboard: 30).bottom, 82)
        XCTAssertEqual(portrait(y: 66, onTop: true, keyboard: 346).bottom, 346)
    }

    func testLandscapeAndTransientRotation() {
        let bar = CGRect(x: 16, y: 361, width: 900, height: 48)
        let landscape = PageClearance(height: 430, safeTop: 0, safeBottom: 21,
                                      toolbar: bar, onTop: false, keyboard: 0)
        XCTAssertEqual(landscape.top, 0)
        XCTAssertEqual(landscape.bottom, 69)
        let rotation = PageClearance(height: 430, safeTop: 0, safeBottom: 21,
                                     toolbar: bar, onTop: false, keyboard: 700)
        XCTAssertLessThan(rotation.top + rotation.bottom, 430)
    }
}
