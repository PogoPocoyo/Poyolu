import XCTest
#if canImport(CoreGraphics)
import CoreGraphics
#endif
@testable import PoyoluCore

final class TabDragSlotsTests: XCTestCase {
    func testFixedGridSlotsIgnoreAnimatedOrderAndGaps() {
        let slots = TabDragSlots(anchor: CGRect(x: 130, y: 220, width: 100, height: 140),
                                 anchorIndex: 3, columns: 2, count: 5, gapX: 14, gapY: 16)
        XCTAssertEqual(slots.frame(for: 0), CGRect(x: 16, y: 64, width: 100, height: 140))
        let target = CGPoint(x: 170, y: 260)
        XCTAssertEqual(slots.index(at: target), 3)
        XCTAssertEqual(TabDragSlots.previewIndex(of: 3, lifting: 0, targeting: 3), 2)
        XCTAssertEqual(slots.index(at: target), 3, "A stationary finger must not retarget after the preview shifts")
        XCTAssertNil(slots.index(at: CGPoint(x: 123, y: 260)), "Column gap")
        XCTAssertNil(slots.index(at: CGPoint(x: 170, y: 470)), "Unoccupied final slot")
        XCTAssertNil(slots.index(at: CGPoint(x: 12, y: 260)), "Outside the grid")
    }

    func testListSlotsAndBothMoveDirections() {
        let slots = TabDragSlots(anchor: CGRect(x: 16, y: 250, width: 300, height: 68),
                                 anchorIndex: 2, columns: 1, count: 4, gapX: 14, gapY: 16)
        XCTAssertEqual(slots.index(at: CGPoint(x: 250, y: 130)), 0)
        XCTAssertEqual(slots.index(at: CGPoint(x: 250, y: 367)), 3)
        XCTAssertEqual((0..<4).map { TabDragSlots.previewIndex(of: $0, lifting: 0, targeting: 2) }, [2, 0, 1, 3])
        XCTAssertEqual((0..<4).map { TabDragSlots.previewIndex(of: $0, lifting: 3, targeting: 1) }, [0, 2, 3, 1])
        XCTAssertEqual(TabDragSlots.insertionAnchor(lifting: 0, targeting: 2, count: 4), 3)
        XCTAssertEqual(TabDragSlots.insertionAnchor(lifting: 3, targeting: 1, count: 4), 1)
        XCTAssertNil(TabDragSlots.insertionAnchor(lifting: 0, targeting: 3, count: 4))
    }
}
