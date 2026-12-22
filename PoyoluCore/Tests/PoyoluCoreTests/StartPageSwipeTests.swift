import Foundation
import XCTest
@testable import PoyoluCore

final class StartPageSwipeTests: XCTestCase {
    private let first = UUID()
    private let second = UUID()

    func testSingleSpaceSwipesToPrivateAndBack() {
        XCTAssertEqual(StartPageSwipe.target(from: .space(first), spaces: [first], horizontal: 90, vertical: 0), .privateTabs)
        XCTAssertEqual(StartPageSwipe.target(from: .privateTabs, spaces: [first], horizontal: -90, vertical: 0), .space(first))
    }

    func testPreservesSpaceOrderAndDoesNotWrap() {
        let spaces = [first, second]
        XCTAssertEqual(StartPageSwipe.target(from: .space(second), spaces: spaces, horizontal: 90, vertical: 0), .space(first))
        XCTAssertEqual(StartPageSwipe.target(from: .space(first), spaces: spaces, horizontal: -90, vertical: 0), .space(second))
        XCTAssertNil(StartPageSwipe.target(from: .space(second), spaces: spaces, horizontal: -90, vertical: 0))
        XCTAssertNil(StartPageSwipe.target(from: .privateTabs, spaces: spaces, horizontal: 90, vertical: 0))
    }

    func testTapsShortSwipesAndVerticalDragsDoNotSwitchMode() {
        for (dx, dy): (CGFloat, CGFloat) in [(0, 0), (60, 0), (65, 50), (10, 100), (90, 60)] {
            XCTAssertNil(StartPageSwipe.target(from: .space(first), spaces: [first], horizontal: dx, vertical: dy))
        }
    }

    func testStaleOrEmptySpacesDoNotSwitchMode() {
        XCTAssertNil(StartPageSwipe.target(from: .space(second), spaces: [first], horizontal: 90, vertical: 0))
        XCTAssertNil(StartPageSwipe.target(from: .privateTabs, spaces: [], horizontal: -90, vertical: 0))
    }
}
