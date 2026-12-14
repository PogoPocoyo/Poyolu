import Foundation
import XCTest
@testable import PoyoluCore

final class SyncEditRevisionsTests: XCTestCase {
    func testSameBookmarkEditedAgainIsNotAcknowledgedByEarlierUpload() {
        let earlier = UUID(), later = UUID()
        XCTAssertEqual(SyncEditRevisions.remaining(["again", "unchanged", "new", "restored"],
                                                   sent: ["again", "unchanged", "restored"],
                                                   current: ["again": later, "unchanged": earlier, "new": later],
                                                   captured: ["again": earlier, "unchanged": earlier]),
                       ["again", "new"])
    }

    func testAnItemRemovedFromPendingIsNotResurrected() {
        XCTAssertTrue(SyncEditRevisions.remaining([], sent: ["already-handled"], current: [:], captured: [:]).isEmpty)
    }
}
