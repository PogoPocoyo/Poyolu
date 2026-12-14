import Foundation
import XCTest
@testable import PoyoluCore

final class LegacyAccountDataTests: XCTestCase {
    func testMigrationRemovesOnlyAccountDataAndCanBeRetried() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let state = base.appendingPathComponent("Poyolu", isDirectory: true)
        let logins = base.appendingPathComponent("ZenPasswords", isDirectory: true)
        try FileManager.default.createDirectory(at: state, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: logins, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let local = ["session.json", "essentials.json", "bookmarks.json", "spaces.json", "settings.json", "custom-backup.json"]
        let retired = ["zen-sync.json", "zen-backup-bookmarks.json", "zen-backup-essentials.json"]
        let data = Data("keep me".utf8)
        for name in local + retired { try data.write(to: state.appendingPathComponent(name)) }
        try data.write(to: logins.appendingPathComponent("sync-state"))

        try LegacyAccountData.removeFiles(in: base)
        try LegacyAccountData.removeFiles(in: base)
        XCTAssertFalse(FileManager.default.fileExists(atPath: logins.path))
        for name in retired { XCTAssertFalse(FileManager.default.fileExists(atPath: state.appendingPathComponent(name).path)) }
        for name in local { XCTAssertEqual(try Data(contentsOf: state.appendingPathComponent(name)), data) }
        XCTAssertNotEqual(LegacyAccountData.shareTargetKey, "pendingSharedURLs")
    }
}
