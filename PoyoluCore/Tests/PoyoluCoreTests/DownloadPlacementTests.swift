import Foundation
import XCTest
@testable import PoyoluCore

final class DownloadPlacementTests: XCTestCase {
    func testLongUnicodeNamesAndExtensionsFitARealDestination() throws {
        let sourceNames = [String(repeating: "📄", count: 64) + ".pdf",
                           "report." + String(repeating: "x", count: 270)]
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for input in sourceNames {
            let safe = DownloadNaming.sanitize(input, fallbackURL: nil)
            XCTAssertLessThanOrEqual(safe.utf8.count, 220)
            let duplicate = DownloadNaming.unique(safe, existing: [safe])
            XCTAssertNotEqual(safe, duplicate)
            XCTAssertLessThanOrEqual(duplicate.utf8.count, 255)
            for name in [safe, duplicate] {
                let url = folder.appendingPathComponent(name)
                try Data([0]).write(to: url)
                XCTAssertEqual(try Data(contentsOf: url), Data([0]))
            }
        }
        XCTAssertTrue(DownloadNaming.sanitize(sourceNames[0], fallbackURL: nil).hasSuffix(".pdf"))
    }


    func testPreferredFolderDoesNotOverwriteAndLookupUsesFinalName() throws {
        try withFolders { staging, local, preferred in
            let conflict = preferred.appendingPathComponent("clip.mp4")
            try Data("previous file".utf8).write(to: conflict)
            let source = staging.appendingPathComponent("clip.mp4")
            try Data("new file".utf8).write(to: source)
            let result = try DownloadPlacement.move(source, named: "clip.mp4", localFolder: local, preferredFolder: preferred)
            XCTAssertTrue(result.usedPreferredFolder)
            XCTAssertEqual(result.url.lastPathComponent, "clip (2).mp4")
            XCTAssertEqual(try Data(contentsOf: result.url), Data("new file".utf8))
            XCTAssertEqual(try Data(contentsOf: conflict), Data("previous file".utf8))
        }
    }

    func testMissingPreferredFolderFallsBackToLocalWithoutDroppingFile() throws {
        try withFolders { staging, local, _ in
            let source = staging.appendingPathComponent("file.pdf")
            let data = Data("content".utf8)
            try data.write(to: source)
            let result = try DownloadPlacement.move(source, named: "file.pdf", localFolder: local,
                                                    preferredFolder: staging.appendingPathComponent("missing"))
            XCTAssertFalse(result.usedPreferredFolder)
            XCTAssertEqual(result.url.path, local.appendingPathComponent("file.pdf").path)
            XCTAssertEqual(try Data(contentsOf: result.url), data)
        }
    }

    func testOldRecordDecodesWithoutExternalBookmarkAndRemoveOnlyChangesList() throws {
        let record = DownloadRecord(filename: "video.mp4", sourceURL: nil, relativePath: "video.mp4",
                                    startedAt: .now, state: .finished)
        var json = try XCTUnwrap(try JSONSerialization.jsonObject(with: JSONEncoder().encode(record)) as? [String: Any])
        json["savedToFolder"] = "Old folder"
        let restored = try JSONDecoder().decode(DownloadRecord.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertNil(restored.externalFolderBookmark)
        try withFolders { _, local, _ in
            let file = local.appendingPathComponent("video.mp4")
            try Data([1]).write(to: file)
            var list = DownloadList(records: [restored])
            list.remove(restored.id)
            XCTAssertTrue(list.records.isEmpty)
            XCTAssertEqual(try Data(contentsOf: file), Data([1]))
        }
    }

    private func withFolders(_ run: (URL, URL, URL) throws -> Void) throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? fm.removeItem(at: base) }
        let dirs = ["staging", "local", "preferred"].map { base.appendingPathComponent($0, isDirectory: true) }
        for directory in dirs { try fm.createDirectory(at: directory, withIntermediateDirectories: true) }
        try run(dirs[0], dirs[1], dirs[2])
    }
}
