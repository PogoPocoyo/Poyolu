import Foundation
import XCTest
@testable import PoyoluCore

final class DownloadPlacementTests: XCTestCase {
    func testQueueRetainsReverseOrderForTiesAndSkipsActiveRecords() {
        func queued(_ priority: Int?) -> DownloadRecord {
            var record = DownloadRecord(filename: "file", sourceURL: nil, startedAt: Date())
            record.transfer = .queued
            record.priority = priority
            return record
        }
        let records = [queued(0), queued(nil), queued(1), queued(-1)]
        let active = [records[3].id: "busy.example"]
        XCTAssertEqual(DownloadPolicy.next(records, active: active, limit: 3) { _ in "a" }, records[1].id)
        XCTAssertEqual(DownloadPolicy.next(records, active: [:], limit: 3) { _ in "a" }, records[3].id)
    }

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

extension DownloadPlacementTests {
    func testValidatedRangeResponses() {
        let tag = "\"version-2\""
        func check(_ status: Int, _ range: String?, _ value: String?) -> DownloadPolicy.Response {
            DownloadPolicy.response(status: status, offset: 100, previous: tag, current: value,
                                    range: range, length: 50, total: 150)
        }
        XCTAssertEqual(check(206, "bytes 100-149/150", tag), .append(150))
        XCTAssertEqual(check(206, "bytes 100-149/150", "\"version-3\""), .reject)
        XCTAssertEqual(check(206, "bytes 100-149/150", "W/" + tag), .reject)
        XCTAssertEqual(check(206, "bytes 99-149/150", tag), .reject)
        XCTAssertEqual(check(206, "bytes 100-149/160", tag), .reject)
        XCTAssertEqual(check(206, nil, tag), .reject)
        XCTAssertEqual(check(200, nil, nil), .replace)
        XCTAssertEqual(check(416, nil, nil), .restart)
        XCTAssertEqual(check(403, nil, nil), .reject)
    }

    func testQueueRetryAndSecrecy() throws {
        let publicURL = try XCTUnwrap(URL(string: "https://example.org/file.zip"))
        for raw in ["https://example.org/file?signature=secret", "https://a:b@example.org/file", "blob:test", "http://example.org/file"] {
            XCTAssertNil(DownloadPolicy.durableURL(URL(string: raw)))
        }
        XCTAssertEqual(DownloadPolicy.durableURL(publicURL), publicURL)
        XCTAssertNil(DownloadPolicy.delay(attempt: 3, status: 503, networkCode: nil))
        XCTAssertNil(DownloadPolicy.delay(attempt: 0, status: 403, networkCode: -1005))
        XCTAssertEqual(DownloadPolicy.delay(attempt: 0, status: 429, networkCode: nil, retryAfter: "90"), 90)
        XCTAssertEqual(DownloadPolicy.delay(attempt: 2, status: nil, networkCode: -1005), 15)
        var record = DownloadRecord(filename: "file.zip", sourceURL: publicURL, startedAt: Date())
        var list = DownloadList()
        list.add(record, mode: .private)
        XCTAssertTrue(list.records.isEmpty)
        let legacy = try JSONDecoder().decode(DownloadRecord.self, from: JSONEncoder().encode(record))
        XCTAssertNil(legacy.transfer)
        record.engine = .direct
        record.transfer = .queued
        let active = [UUID(): "example.org", UUID(): "example.org"]
        XCTAssertNil(DownloadPolicy.next([record], active: active, limit: 3) { _ in "example.org" })
        XCTAssertNil(DownloadPolicy.next([record], active: active, limit: 2) { _ in "other.org" })
        XCTAssertEqual(DownloadPolicy.next([record], active: active, limit: 3) { _ in "other.org" }, record.id)
        record.transfer = .running
        list.add(record, mode: .normal)
        list.markInterrupted()
        list.clearFinished()
        XCTAssertEqual(list.records.first?.transfer, .paused)
    }
}

#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
private final class FileFixture: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "download.invalid" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let url = request.url!
        let range = request.value(forHTTPHeaderField: "Range")
        let tag = request.value(forHTTPHeaderField: "If-Range")
        XCTAssertNil(request.value(forHTTPHeaderField: "Cookie"))
        XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
        if url.path == "/restart-fails" {
            XCTAssertNil(range)
            XCTAssertNil(tag)
            client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost))
            return
        }
        XCTAssertEqual(range, "bytes=3-")
        XCTAssertEqual(tag, "\"v1\"")
        let replace = url.path == "/replace"
        let payload = Data((replace ? "fresh" : "def").utf8)
        let headers = ["ETag": url.path == "/valid" ? "\"v1\"" : "\"v2\"",
                       "Content-Range": "bytes 3-5/6", "Content-Type": "application/octet-stream",
                       "Content-Length": String(payload.count)]
        let response = HTTPURLResponse(url: url, statusCode: replace ? 200 : 206,
                                       httpVersion: "HTTP/1.1", headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: payload)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

extension DownloadPlacementTests {
    func testRealPartialFileHandlingWithOfflineTransport() async throws {
        for (name, expected) in [("valid", "abcdef"), ("replace", "fresh"), ("mismatch", "abc"), ("restart-fails", "abc")] {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let path = folder.appendingPathComponent("partial")
            try Data("abc".utf8).write(to: path)
            let version = PublicTransfer.Version(tag: "\"v1\"", size: 6)
            try JSONEncoder().encode(version).write(to: folder.appendingPathComponent("version.json"))
            let completed = expectation(description: name)
            let recovery = expectation(description: "recovery " + name)
            let recoverable = name == "valid" || name == "replace"
            recovery.isInverted = !recoverable
            let transfer = PublicTransfer(url: URL(string: "https://download.invalid/\(name)")!,
                                          folder: folder, transport: FileFixture.self, recovery: { result in
                XCTAssertEqual(result, name == "valid" ? .resumed : .restarted)
                recovery.fulfill()
            }, progress: { _, _ in }) { result in
                switch result {
                case .complete: XCTAssertTrue(recoverable)
                case .failed: XCTAssertFalse(recoverable)
                case .restart: XCTFail("Unexpected restart")
                }
                completed.fulfill()
            }
            transfer.start(reset: name == "restart-fails")
            await fulfillment(of: [completed], timeout: 8)
            await fulfillment(of: [recovery], timeout: recoverable ? 2 : 0.1)
            XCTAssertEqual(try Data(contentsOf: path), Data(expected.utf8))
        }
    }
}

extension DownloadPlacementTests {
    func testClearCompletedKeepsRecoverableAndInterruptedRows() throws {
        var paused = DownloadRecord(filename: "partial", sourceURL: URL(string: "https://example.org/file"), startedAt: .now)
        paused.engine = .direct
        paused.receivedBytes = 128
        paused.expectedBytes = 256
        paused.transfer = .pausing
        paused.recovery = .resumed
        let failed = DownloadRecord(filename: "lost", sourceURL: nil, startedAt: .now, state: .failed)
        let complete = DownloadRecord(filename: "done", sourceURL: nil, startedAt: .now, state: .finished)
        let before = DownloadList(records: [complete, paused, failed])
        var restored = try JSONDecoder().decode(DownloadList.self, from: JSONEncoder().encode(before))
        restored.markInterrupted()
        restored.clearFinished()
        XCTAssertEqual(restored.records.map(\.section), [.paused, .failed])
        XCTAssertNil(restored.records.first?.recovery)
        XCTAssertEqual(restored.records.first?.receivedBytes, 128)
        XCTAssertEqual(restored.records.first?.expectedBytes, 256)
    }
}
