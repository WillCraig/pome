import XCTest
@testable import MacpcCore

final class MCPFramingTests: XCTestCase {
    func testLinesAtOrUnderTheLimitAreAccepted() {
        let limit = 8
        XCTAssertEqual(mcpLineDisposition(Data(), limit: limit), .accept)
        XCTAssertEqual(mcpLineDisposition(Data([0x0A]), limit: limit), .accept)
        XCTAssertEqual(mcpLineDisposition(Data(repeating: 0x61, count: limit), limit: limit), .accept)
        var endingInNewline = Data(repeating: 0x61, count: limit - 1)
        endingInNewline.append(0x0A)
        XCTAssertEqual(endingInNewline.count, limit)
        XCTAssertEqual(mcpLineDisposition(endingInNewline, limit: limit), .accept)
        XCTAssertEqual(mcpLineDisposition(Data(repeating: 0x61, count: 3), limit: limit), .accept)
    }

    func testOversizedLineThatAlreadyIncludesTheNewlineDoesNotDrain() {
        let limit = 8
        var line = Data(repeating: 0x61, count: limit)
        line.append(0x0A)
        XCTAssertEqual(line.count, limit + 1)
        XCTAssertEqual(mcpLineDisposition(line, limit: limit), .reject(drainRemainder: false))
    }

    func testOversizedLineWithoutANewlineStillNeedsADrain() {
        let limit = 8
        var line = Data(repeating: 0x61, count: limit)
        line.append(0x62)
        XCTAssertEqual(line.count, limit + 1)
        XCTAssertEqual(mcpLineDisposition(line, limit: limit), .reject(drainRemainder: true))
    }
}
