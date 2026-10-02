import XCTest
import Foundation
@testable import MacpcCore

final class JSONValueTests: XCTestCase {
    func testJSONNumberKinds() {
        let samples: [(String, JSONValue?)] = [
            (#"{"n":1.5}"#, .object(["n": .double(1.5)])),
            (#"{"n":1}"#, .object(["n": .int(1)])),
            (#"{"n":1.0}"#, .object(["n": .double(1.0)])),
            (#"{"n":true}"#, .object(["n": .bool(true)])),
            (#"{"n":9223372036854775807}"#, .object(["n": .int(Int64.max)])),
            (#"{"n":9223372036854775808}"#, nil),
            (#"{"n":18446744073709551615}"#, nil)
        ]
        for (json, expected) in samples {
            XCTAssertEqual(jsonValue(parsing: Data(json.utf8)), expected, json)
        }
    }

    func testNSNumberBoundaries() {
        XCTAssertEqual(jsonValue(from: NSNumber(value: 1.5)), .double(1.5))
        XCTAssertNil(jsonValue(from: NSNumber(value: UInt64.max)))
    }
}
