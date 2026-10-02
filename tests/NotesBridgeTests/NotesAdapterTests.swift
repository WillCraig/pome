import XCTest
@testable import NotesBridge

final class NotesAdapterTests: XCTestCase {
    func testJSONNumbersPreserveFractionsBooleansAndExactIntegers() {
        let cases: [(String, NotesValue)] = [
            ("0.5", .double(0.5)),
            ("-1.5", .double(-1.5)),
            ("1.0", .double(1.0)),
            ("1e100", .double(1e100)),
            ("true", .bool(true)),
            ("false", .bool(false)),
            ("0", .int(0)),
            ("1", .int(1)),
            ("9007199254740993", .int(9_007_199_254_740_993)),
            ("9223372036854775807", .int(Int64.max)),
            ("-9223372036854775808", .int(Int64.min))
        ]
        for (json, expected) in cases {
            XCTAssertEqual(parseNotesJSON(json), expected, json)
        }
        XCTAssertEqual(parseNotesJSON(#"{"values":[1.5,true,9007199254740993]}"#),
                       .object(["values": .array([.double(1.5), .bool(true), .int(9_007_199_254_740_993)])]))
    }

    func testOutOfRangeNumbersInvalidateTheEntireResponse() {
        let cases = [
            "9223372036854775808",
            "18446744073709551615",
            "1e400",
            #"{"values":[1,9223372036854775808]}"#
        ]
        for json in cases { XCTAssertNil(parseNotesJSON(json), json) }
        let runner = FakeRunner(stdout: #"{"ok":true,"data":{"id":"note-1","invalid_number":9223372036854775808}}"#)
        let response = invokeNotes(operation: "notes_create_note", arguments: ["folder_id": .string("folder-1"), "title": .string("Title")], runner: runner)
        XCTAssertEqual(response["error"]?["code"], .string("outcome_unknown"))
        XCTAssertEqual(response["error"]?["cause_code"], .string("INVALID_RESPONSE"))
    }

    func testBodyTextIsDataAndNotScriptSource() throws {
        let text = "Quotes \" and ' © $HOME $(touch unsafe) <script>alert(1)</script>\n\nTab:\tend"
        let runner = FakeRunner(stdout: #"{"ok":true,"data":{"id":"note-1"}}"#)
        let response = invokeNotes(operation: "notes_create_note", arguments: ["folder_id": .string("folder-1"), "title": .string("Title"), "body_text": .string(text)], runner: runner)
        XCTAssertEqual(response["ok"], .bool(true))
        XCTAssertEqual(runner.calls.count, 1)
        XCTAssertFalse(runner.calls[0].contains(text))
        let request = try XCTUnwrap(parseNotesJSON(runner.calls[0])?.object)
        XCTAssertNil(request["body_text"])
        let html = try XCTUnwrap(request["body_html"]?.string)
        XCTAssertTrue(html.contains("&lt;script&gt;"))
        XCTAssertTrue(html.contains("$(touch unsafe)"))
        XCTAssertTrue(html.contains("<div><br></div>"))
        XCTAssertTrue(html.contains("&#9;"))
        XCTAssertFalse(NotesScript.source.contains(text))
    }

    func testStrictValidationHappensBeforeTheRunner() {
        let cases: [(String, [String: NotesValue])] = [
            ("notes_get_note", [:]),
            ("notes_get_note", ["note_id": .string("")]),
            ("notes_get_note", ["note_id": .string("x"), "arbitrary": .int(1)]),
            ("notes_list_notes", ["include_body": .string("false")]),
            ("notes_list_notes", ["limit": .bool(true)]),
            ("notes_list_notes", ["offset": .int(-1)]),
            ("notes_create_note", ["folder_id": .string("x"), "title": .string("two\nlines")]),
            ("notes_update_note", ["note_id": .string("x")]),
            ("notes_append_note", ["note_id": .string("x")]),
            ("notes_append_note", ["note_id": .string("x"), "body_text": .string("a"), "body_html": .string("b")]),
            ("notes_update_note", ["note_id": .string("x"), "title": .string("a"), "expected_modified": .string("2026-10-01T10:00:00")]),
            ("notes_export_note", ["note_id": .string("x"), "format": .string("pdf")]),
            ("arbitrary_operation", [:])
        ]
        let runner = FakeRunner(stdout: "{}")
        for (operation, arguments) in cases {
            let response = invokeNotes(operation: operation, arguments: arguments, runner: runner)
            XCTAssertEqual(response["error"]?["code"], .string("INVALID_ARGUMENT"), operation)
        }
        XCTAssertTrue(runner.calls.isEmpty)
    }

    func testTimezoneIsNormalizedToExactModifiedFormat() throws {
        let request = try validateRequest(operation: "notes_update_note", arguments: ["note_id": .string("x"), "title": .string("New"), "expected_modified": .string("2026-10-01T10:20:30-04:00")])
        XCTAssertEqual(request["expected_modified"], .string("2026-10-01T14:20:30Z"))
    }

    func testMalformedExpectedModifiedIsRejected() {
        let cases = [
            "2026-02-30T00:00:00Z",
            "2026-04-31T00:00:00Z",
            "2026-10-01T10:20:30Zjunk",
            "2026-10-01T10:20:30+99:00",
            "2026-10-01T10:00:00"
        ]
        let runner = FakeRunner(stdout: "{}")
        for value in cases {
            let response = invokeNotes(operation: "notes_update_note", arguments: ["note_id": .string("x"), "title": .string("a"), "expected_modified": .string(value)], runner: runner)
            XCTAssertEqual(response["error"]?["code"], .string("INVALID_ARGUMENT"), value)
            XCTAssertEqual(response["error"]?["message"], .string("expected_modified must be an ISO-8601 timestamp with a timezone."), value)
        }
        XCTAssertTrue(runner.calls.isEmpty)
    }

    func testZuluAndPositiveOffsetNormalizeToUTC() throws {
        let cases = [
            ("2026-10-01T10:20:30Z", "2026-10-01T10:20:30Z"),
            ("2026-10-01T10:20:30+05:30", "2026-10-01T04:50:30Z")
        ]
        for (input, expected) in cases {
            let request = try validateRequest(operation: "notes_update_note", arguments: ["note_id": .string("x"), "title": .string("New"), "expected_modified": .string(input)])
            XCTAssertEqual(request["expected_modified"], .string(expected), input)
        }
    }

    func testListingPaginatesDeterministically() throws {
        let notes: [NotesValue] = [
            .object(["id": .string("c"), "created": .string("2026-10-02T00:00:00Z")]),
            .object(["id": .string("b"), "created": .string("2026-10-01T00:00:00Z")]),
            .object(["id": .string("a"), "created": .string("2026-10-01T00:00:00Z")]),
            .object(["id": .string("b"), "created": .string("2026-10-01T00:00:00Z")])
        ]
        let runner = FakeRunner(stdout: notesJSON(.object(["ok": .bool(true), "data": .object(["notes": .array(notes)])])))
        let response = invokeNotes(operation: "notes_list_notes", arguments: ["limit": .int(1), "offset": .int(1)], runner: runner)
        XCTAssertEqual(response["data"]?["notes"], .array([.object(["id": .string("b"), "created": .string("2026-10-01T00:00:00Z")])]))
        XCTAssertEqual(response["data"]?["total"], .int(3))
        XCTAssertEqual(response["data"]?["next_offset"], .int(2))
        let request = try XCTUnwrap(parseNotesJSON(runner.calls[0]))
        XCTAssertEqual(request["include_body"], .bool(false))
        XCTAssertNil(request["limit"])
        XCTAssertNil(request["offset"])
    }

    func testLastPageAndOffsetPastEnd() throws {
        let request = try validateRequest(operation: "notes_list_notes", arguments: ["limit": .int(2), "offset": .int(5)])
        let response = normalizeResponse(operation: "notes_list_notes", request: request, response: .object(["ok": .bool(true), "data": .object(["notes": .array([.object(["id": .string("a")])])])]))
        XCTAssertEqual(response["data"]?["notes"], .array([]))
        XCTAssertEqual(response["data"]?["has_more"], .bool(false))
        XCTAssertEqual(response["data"]?["next_offset"], .null)
    }

    func testTimeoutWriteIsOutcomeUnknownAndReadIsTimeout() {
        let runner = ThrowingRunner(failure: NotesScriptFailure(kind: .timedOut))
        let write = invokeNotes(operation: "notes_delete_note", arguments: ["note_id": .string("x")], runner: runner)
        let read = invokeNotes(operation: "notes_get_note", arguments: ["note_id": .string("x")], runner: runner)
        XCTAssertEqual(write["error"]?["code"], .string("outcome_unknown"))
        XCTAssertEqual(write["error"]?["cause_code"], .string("TIMEOUT"))
        XCTAssertEqual(read["error"]?["code"], .string("TIMEOUT"))
    }

    func testInvalidWriteResponseIsOutcomeUnknown() {
        let response = invokeNotes(operation: "notes_create_folder", arguments: ["account_id": .string("a"), "name": .string("Example")], runner: FakeRunner(stdout: "bad json"))
        XCTAssertEqual(response["error"]?["code"], .string("outcome_unknown"))
    }

    func testAppleEventFailureAfterPossibleWriteIsOutcomeUnknown() {
        let stdout = notesJSON(.object(["ok": .bool(false), "error": .object(["code": .string("NOTES_ERROR"), "message": .string("Late failure"), "apple_event_error": .int(-1728)])]))
        let response = invokeNotes(operation: "notes_update_note", arguments: ["note_id": .string("x"), "title": .string("new")], runner: FakeRunner(stdout: stdout))
        XCTAssertEqual(response["error"]?["code"], .string("outcome_unknown"))
        XCTAssertEqual(response["error"]?["apple_event_error"], .int(-1728))
    }

    func testKnownPreflightConflictIsNotUnknown() {
        let stdout = notesJSON(.object(["ok": .bool(false), "error": .object(["code": .string("CONFLICT"), "message": .string("Changed")])]))
        let response = invokeNotes(operation: "notes_update_note", arguments: ["note_id": .string("x"), "title": .string("new")], runner: FakeRunner(stdout: stdout))
        XCTAssertEqual(response["error"]?["code"], .string("CONFLICT"))
    }

    func testEmbeddedScriptMatchesTheRepositorySource() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let file = try String(contentsOf: root.appendingPathComponent("scripts/notes.applescript"), encoding: .utf8)
        XCTAssertEqual(NotesScript.source, file)
        XCTAssertTrue(NotesScript.source.contains("dispatchRequest"))
    }

    func testStaticAppleScriptCompilesWithoutExecutingNotes() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("pome-notes-compile-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent("notes.applescript")
        try NotesScript.source.write(to: source, atomically: true, encoding: .utf8)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osacompile")
        process.arguments = ["-o", directory.appendingPathComponent("notes.scpt").path, source.path]
        let errors = Pipe()
        process.standardError = errors
        try process.run()
        process.waitUntilExit()
        let stderr = String(data: errors.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        XCTAssertEqual(process.terminationStatus, 0, stderr)
    }
}

private final class FakeRunner: NotesScriptRunning, @unchecked Sendable {
    let stdout: String
    var calls: [String] = []
    init(stdout: String) { self.stdout = stdout }
    func run(payload: String, timeout: TimeInterval) throws -> String {
        calls.append(payload)
        return stdout
    }
}

private struct ThrowingRunner: NotesScriptRunning {
    let failure: NotesScriptFailure
    func run(payload: String, timeout: TimeInterval) throws -> String { throw failure }
}
