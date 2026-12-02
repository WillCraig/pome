import XCTest
@testable import PomeCore

final class MailRuntimeTests: XCTestCase {
    var directory: URL!
    var calls: [(String, String, [String: JSONValue])] = []

    override func setUp() {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        calls = []
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
    }

    func testMailModesGateReadsDraftsSendsAndDeletes() throws {
        let readOnly = try makeRuntime(mode: "read-only") { _, _, _ in
            .object(["ok": .bool(true), "data": .object(["accounts": .array([])])])
        }
        XCTAssertEqual(readOnly.call(name: "mail_list_accounts", arguments: [:])["ok"], .bool(true))
        XCTAssertEqual(readOnly.call(name: "mail_move_message", arguments: ids)["error"]?["code"], .string("read_only"))
        XCTAssertEqual(readOnly.call(name: "mail_create_draft", arguments: ["subject": .string("Synthetic")])["error"]?["code"], .string("read_only"))
        XCTAssertEqual(readOnly.call(name: "mail_send_message", arguments: sendArguments)["error"]?["code"], .string("send_disabled"))
        XCTAssertEqual(readOnly.call(name: "mail_delete_message", arguments: ["message_id": .string("m-1")])["error"]?["code"], .string("delete_disabled"))

        let readWrite = try makeRuntime(mode: "read-write") { _, _, _ in .object(["ok": .bool(true)]) }
        XCTAssertEqual(readWrite.call(name: "mail_create_draft", arguments: ["subject": .string("Synthetic")])["ok"], .bool(true))
        XCTAssertEqual(readWrite.call(name: "mail_move_message", arguments: ids)["ok"], .bool(true))
        let blockedSend = sendArguments.merging(["dry_run": .bool(true)]) { _, new in new }
        XCTAssertEqual(readWrite.call(name: "mail_send_message", arguments: blockedSend)["error"]?["code"], .string("send_disabled"))
        XCTAssertEqual(readWrite.call(name: "mail_delete_message", arguments: ["message_id": .string("m-1")])["error"]?["code"], .string("delete_disabled"))

        let full = try makeRuntime(mode: "full") { _, _, _ in .object(["ok": .bool(true), "sent": .bool(true)]) }
        let preview = sendArguments.merging(["dry_run": .bool(true), "request_id": .string("mail-send-preview")]) { _, new in new }
        XCTAssertEqual(full.call(name: "mail_send_message", arguments: preview)["dry_run"], .bool(true))
        XCTAssertEqual(full.call(name: "mail_delete_message", arguments: ["message_id": .string("m-1"), "dry_run": .bool(true)])["dry_run"], .bool(true))
        XCTAssertTrue(calls.filter { $0.1 == "mail_send_message" || $0.1 == "mail_delete_message" }.isEmpty)
        XCTAssertEqual(full.call(name: "mail_send_message", arguments: sendArguments)["ok"], .bool(true))
        XCTAssertEqual(calls.filter { $0.1 == "mail_send_message" }.count, 1)
        XCTAssertTrue(calls.allSatisfy { $0.0 == "mail" })
    }

    func testMailValidationRejectsBadArgumentsBeforeTheBackend() throws {
        let runtime = try makeRuntime(mode: "full") { _, _, _ in .object(["ok": .bool(true)]) }
        let samples: [(String, [String: JSONValue])] = [
            ("mail_list_messages", ["limit": .int(1)]),
            ("mail_list_messages", ["mailbox_id": .string("box"), "limit": .int(101)]),
            ("mail_list_messages", ["mailbox_id": .string("box"), "resume_examined": .int(-1)]),
            ("mail_list_messages", ["mailbox_id": .string("box"), "resume_examined": .int(100_000_001)]),
            ("mail_get_message", [:]),
            ("mail_get_message", ["message_id": .string(" ")]),
            ("mail_create_draft", [:]),
            ("mail_create_draft", ["subject": .string("two\nlines")]),
            ("mail_create_draft", ["body": .string("a\u{0}b")]),
            ("mail_send_message", ["subject": .string("Hello")]),
            ("mail_send_message", ["subject": .string("Hello"), "to": .array([.string("not-an-email")])]),
            ("mail_send_message", ["body": .string("Hello"), "to": .array([])]),
            ("mail_delete_message", ["message_id": .string("m-1"), "confirm": .bool(true)]),
            ("pome_request_access", ["domain": .string("mail")])
        ]
        for (name, arguments) in samples {
            XCTAssertEqual(runtime.call(name: name, arguments: arguments)["error"]?["code"], .string("invalid_argument"), name)
        }
        XCTAssertTrue(calls.isEmpty)
    }

    func testResumeExaminedReachesTheMailBackend() throws {
        let runtime = try makeRuntime(mode: "read-only") { _, _, _ in .object(["ok": .bool(true)]) }
        let arguments: [String: JSONValue] = ["mailbox_id": .string("box"), "resume_examined": .int(2000)]
        XCTAssertEqual(runtime.call(name: "mail_list_messages", arguments: arguments)["ok"], .bool(true))
        XCTAssertEqual(calls.first?.2["resume_examined"], .int(2000))
    }

    func testMailDryRunAndRequestIDReplayDoNotRepeatTheDraft() throws {
        let runtime = try makeRuntime(mode: "read-write") { _, _, _ in
            .object(["ok": .bool(true), "data": .object(["sent": .bool(false), "subject": .string("Synthetic")])])
        }
        let preview: [String: JSONValue] = ["subject": .string("Synthetic"), "dry_run": .bool(true), "request_id": .string("mail-preview")]
        XCTAssertEqual(runtime.call(name: "mail_create_draft", arguments: preview)["dry_run"], .bool(true))
        XCTAssertTrue(calls.isEmpty)

        let arguments: [String: JSONValue] = ["subject": .string("Synthetic"), "request_id": .string("mail-draft-1")]
        let first = runtime.call(name: "mail_create_draft", arguments: arguments)
        let replay = runtime.call(name: "mail_create_draft", arguments: arguments)
        XCTAssertEqual(first["data"]?["sent"], .bool(false))
        XCTAssertEqual(replay["data"]?["subject"], .string("Synthetic"))
        XCTAssertEqual(replay["replayed"], .bool(true))
        XCTAssertEqual(calls.count, 1)
        XCTAssertNil(calls[0].2["body"])

        let conflict = runtime.call(name: "mail_create_draft", arguments: ["subject": .string("Different"), "request_id": .string("mail-draft-1")])
        XCTAssertEqual(conflict["error"]?["code"], .string("request_id_conflict"))
    }

    func testHealthReportsMailWithoutReadingOrSendingIt() throws {
        let runtime = try makeRuntime(mode: "read-only") { backend, operation, _ in
            XCTAssertFalse(operation.hasPrefix("mail_"))
            if backend == "contacts" {
                return .object(["ok": .bool(true), "permissions": .object(["contacts": .object(["status": .string("not_determined"), "full_access": .bool(false)])])])
            }
            return .object(["ok": .bool(true), "permissions": .object([:])])
        }
        let health = runtime.call(name: "pome_health", arguments: [:])
        XCTAssertEqual(health["tool_count"], .int(52))
        XCTAssertEqual(health["mail_script_present"], .bool(true))
        XCTAssertEqual(health["mail_automation"], .string("not_tested"))
        guard case .array(let limitations) = health["limitations"] else {
            return XCTFail("health is missing limitations")
        }
        XCTAssertTrue(limitations.contains { value in
            if case .string(let text) = value { return text.contains("does not read or send mail") }
            return false
        })
        XCTAssertFalse(calls.contains { $0.1.hasPrefix("mail_") })
    }

    func testAppleEventsUsageStringNamesNotesAndMail() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let plist = try String(contentsOf: root.appendingPathComponent("native/Info.plist"), encoding: .utf8)
        XCTAssertTrue(plist.contains("Let Pome manage Apple Notes and Mail through those apps on this Mac. Mail access is used to find, read, and file messages, to save drafts, and to send a message or move one to Trash only when you ask in full mode."))
    }

    func testReadWriteMoveCarriesAModeThatCannotTrashAndFullDeleteRunsOnce() throws {
        let readWrite = try makeRuntime(mode: "read-write") { _, _, _ in .object(["ok": .bool(true)]) }
        let preview = readWrite.call(name: "mail_move_message", arguments: ids.merging(["dry_run": .bool(true)]) { _, new in new })
        XCTAssertEqual(preview["dry_run"], .bool(true))
        XCTAssertNil(preview["arguments"]?["pome_mode"])
        XCTAssertTrue(calls.isEmpty)
        XCTAssertEqual(readWrite.call(name: "mail_move_message", arguments: ids)["ok"], .bool(true))
        XCTAssertEqual(calls.last?.2["pome_mode"], .string("read-write"))

        let full = try makeRuntime(mode: "full") { _, operation, arguments in
            XCTAssertEqual(operation, "mail_delete_message")
            XCTAssertEqual(arguments["pome_mode"], .string("full"))
            XCTAssertNil(arguments["request_id"])
            return .object(["ok": .bool(true), "data": .object([
                "deleted": .bool(true), "trashed": .bool(true), "permanent": .bool(false), "sent": .bool(false)
            ])])
        }
        let deleted = full.call(name: "mail_delete_message", arguments: ["message_id": .string("m-1")])
        XCTAssertEqual(deleted["data"]?["trashed"], .bool(true))
        XCTAssertEqual(deleted["data"]?["permanent"], .bool(false))
        XCTAssertEqual(calls.filter { $0.1 == "mail_delete_message" }.count, 1)
    }

    func testSendAndDeleteReplayAndAPendingSendDoesNotRunTwice() throws {
        let runtime = try makeRuntime(mode: "full") { _, operation, _ in
            if operation == "mail_delete_message" {
                return .object(["ok": .bool(true), "data": .object([
                    "deleted": .bool(true), "trashed": .bool(true), "permanent": .bool(false), "sent": .bool(false), "message_id": .string("m-1")
                ])])
            }
            return .object(["ok": .bool(true), "data": .object([
                "sent": .bool(true), "accepted": .bool(true), "remote_delivery_confirmed": .bool(false), "subject": .string("Synthetic")
            ])])
        }
        let send = sendArguments.merging(["request_id": .string("mail-send-1")]) { _, new in new }
        XCTAssertEqual(runtime.call(name: "mail_send_message", arguments: send)["ok"], .bool(true))
        XCTAssertEqual(runtime.call(name: "mail_send_message", arguments: send)["replayed"], .bool(true))
        let conflict = send.merging(["subject": .string("Other")]) { _, new in new }
        XCTAssertEqual(runtime.call(name: "mail_send_message", arguments: conflict)["error"]?["code"], .string("request_id_conflict"))
        XCTAssertEqual(calls.filter { $0.1 == "mail_send_message" }.count, 1)

        let delete: [String: JSONValue] = ["message_id": .string("m-1"), "request_id": .string("mail-delete-1")]
        XCTAssertEqual(runtime.call(name: "mail_delete_message", arguments: delete)["data"]?["trashed"], .bool(true))
        XCTAssertEqual(runtime.call(name: "mail_delete_message", arguments: delete)["replayed"], .bool(true))
        let changed = runtime.call(name: "mail_delete_message", arguments: ["message_id": .string("gone"), "request_id": .string("mail-delete-1")])
        XCTAssertEqual(changed["error"]?["code"], .string("request_id_conflict"))
        XCTAssertEqual(calls.filter { $0.1 == "mail_delete_message" }.count, 1)

        let notFoundRuntime = try makeRuntime(mode: "full") { _, _, _ in
            .object(["ok": .bool(false), "error": .object(["code": .string("NOT_FOUND"), "message": .string("Missing.")])])
        }
        let notFound: [String: JSONValue] = ["message_id": .string("m-9"), "request_id": .string("mail-delete-missing-real")]
        XCTAssertEqual(notFoundRuntime.call(name: "mail_delete_message", arguments: notFound)["error"]?["code"], .string("NOT_FOUND"))
        XCTAssertEqual(notFoundRuntime.call(name: "mail_delete_message", arguments: notFound)["error"]?["code"], .string("NOT_FOUND"))
        XCTAssertEqual(calls.filter { $0.1 == "mail_delete_message" && $0.2["message_id"] == .string("m-9") }.count, 2)

        let before = calls.filter { $0.1 == "mail_send_message" }.count
        let pending = try makeRuntime(mode: "full") { _, _, _ in
            .object(["ok": .bool(false), "error": .object(["code": .string("outcome_unknown"), "message": .string("uncertain")])])
        }
        let again = sendArguments.merging(["request_id": .string("mail-send-unknown")]) { _, new in new }
        XCTAssertEqual(pending.call(name: "mail_send_message", arguments: again)["error"]?["code"], .string("outcome_unknown"))
        XCTAssertEqual(pending.call(name: "mail_send_message", arguments: again)["error"]?["code"], .string("outcome_unknown"))
        XCTAssertEqual(calls.filter { $0.1 == "mail_send_message" }.count, before + 1)
    }

    private var ids: [String: JSONValue] { ["message_id": .string("m-1"), "mailbox_id": .string("box")] }
    private var sendArguments: [String: JSONValue] {
        ["subject": .string("Synthetic"), "to": .array([.string("synthetic@example.com")])]
    }

    private func makeRuntime(mode: String, handler: @escaping (String, String, [String: JSONValue]) throws -> JSONValue) throws -> Runtime {
        let box = MailCallBox()
        box.record = { self.calls.append(($0, $1, $2)) }
        box.handler = handler
        return try Runtime(mode: mode, stateDirectory: directory, backend: box)
    }
}

private final class MailCallBox: AppleBackend, @unchecked Sendable {
    var record: ((String, String, [String: JSONValue]) -> Void)?
    var handler: ((String, String, [String: JSONValue]) throws -> JSONValue)?

    func call(backend: String, operation: String, arguments: [String: JSONValue]) throws -> JSONValue {
        record?(backend, operation, arguments)
        return try handler!(backend, operation, arguments)
    }
}
