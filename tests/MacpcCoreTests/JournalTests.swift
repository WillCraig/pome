import XCTest
import Foundation
@testable import MacpcCore

final class JournalTests: XCTestCase {
    var directory: URL!

    override func setUp() {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
    }

    func testReplayPreservesFractionalResult() throws {
        let journal = try Journal(directory: directory)
        XCTAssertNil(try journal.reserve(requestID: "req-1", fingerprint: "fp"))
        try journal.finish(requestID: "req-1", result: .object(["n": .double(1.5)]), retryable: false)
        let replay = try Journal(directory: directory).reserve(requestID: "req-1", fingerprint: "fp")
        XCTAssertEqual(replay?["n"], .double(1.5))
        XCTAssertEqual(replay?["replayed"], .bool(true))
    }

    func testCreateDoesNotTruncateExistingBytes() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("existing")
        let payload = Data("keep-me".utf8)
        try payload.write(to: url)
        try createNonTruncatingFile(at: url.path)
        XCTAssertEqual(try Data(contentsOf: url), payload)
    }

    func testJournalFileModeIsOwnerReadWrite() throws {
        _ = try Journal(directory: directory)
        let path = directory.appendingPathComponent("requests.sqlite3").path
        let permissions = try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(permissions?.intValue, 0o600)
    }
}
