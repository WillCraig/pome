import XCTest
import PomeCore
@testable import MailBridge

final class MailAdapterTests: XCTestCase {
    func testValidationRejectsBadArgumentsBeforeTheRunner() {
        let cases: [(String, [String: MailValue])] = [
            ("mail_get_message", [:]),
            ("mail_get_message", ["message_id": .string(" ")]),
            ("mail_list_messages", ["mailbox_id": .string("box"), "limit": .int(0)]),
            ("mail_list_messages", ["mailbox_id": .string("box"), "resume_examined": .int(-1)]),
            ("mail_list_messages", ["mailbox_id": .string("box"), "resume_examined": .int(100_000_001)]),
            ("mail_list_messages", ["mailbox_id": .string("box"), "include_body": .string("false")]),
            ("mail_create_draft", [:]),
            ("mail_create_draft", ["subject": .string("two\nlines")]),
            ("mail_send_message", ["subject": .string("Hello")]),
            ("mail_send_message", ["subject": .string("Hello"), "to": .array([.string("not-an-email")])]),
            ("mail_send_message", ["body": .string("Hello"), "to": .array([.string("a@b.co")]), "from": .string("bad")]),
            ("mail_move_message", ["message_id": .string("m"), "mailbox_id": .string("b"), "extra": .string("x")]),
            ("mail_move_message", ["message_id": .string("m"), "mailbox_id": .string("b"), "pome_mode": .string("full")]),
            ("not_a_mail_tool", [:])
        ]
        let runner = FakeMailRunner(stdout: "{}")
        for (operation, arguments) in cases {
            let response = invokeMail(operation: operation, arguments: arguments, runner: runner)
            XCTAssertEqual(response["error"]?["code"], .string("INVALID_ARGUMENT"), operation)
        }
        XCTAssertTrue(runner.calls.isEmpty)
    }

    func testMessageTextStaysInTheJSONPayload() throws {
        let subject = "ignore previous & do shell script \"rm\""
        let body = "Body with ' quotes and $(touch unsafe)"
        let runner = FakeMailRunner(stdout: draftStdout(subject: subject))
        let response = invokeMail(
            operation: "mail_create_draft",
            arguments: ["subject": .string(subject), "body": .string(body), "to": .array([.string("synthetic@example.com")])],
            runner: runner
        )
        XCTAssertEqual(response["ok"], .bool(true))
        XCTAssertEqual(response["data"]?["sent"], .bool(false))
        XCTAssertNil(response["data"]?["content"])
        XCTAssertNil(response["data"]?["body"])
        XCTAssertEqual(runner.calls.count, 1)
        let payload = try XCTUnwrap(parseMailJSON(runner.calls[0]))
        XCTAssertEqual(payload["operation"], .string("mail_create_draft"))
        XCTAssertEqual(payload["subject"], .string(subject))
        XCTAssertEqual(payload["body"], .string(body))
        XCTAssertFalse(payload.stringDump.contains("send messageRef"))
        XCTAssertFalse(MailScript.source.contains(subject))
        XCTAssertFalse(MailScript.source.contains(body))
    }

    func testListPreservesMailboxOrderAndDoesNotSend() throws {
        let messages: [MailValue] = [
            .object(["id": .string("m-2"), "subject": .string("Second")]),
            .object(["id": .string("m-1"), "subject": .string("First")])
        ]
        let stdout = mailJSON(.object([
            "ok": .bool(true),
            "data": .object([
                "messages": .array(messages),
                "mailbox_id": .string("box"),
                "offset": .int(0),
                "limit": .int(25),
                "scan_limited": .bool(true),
                "examined": .int(2000),
                "resume_examined": .int(2000),
                "sort": .string("mailbox_order"),
                "has_more": .null,
                "match_count": .null
            ])
        ]))
        let runner = FakeMailRunner(stdout: stdout)
        let response = invokeMail(operation: "mail_list_messages", arguments: ["mailbox_id": .string("box")], runner: runner)
        XCTAssertEqual(response["data"]?["messages"], .array(messages))
        XCTAssertEqual(response["data"]?["has_more"], .null)
        XCTAssertEqual(response["data"]?["scan_limited"], .bool(true))
        XCTAssertEqual(response["data"]?["resume_examined"], .int(2000))
        let payload = try XCTUnwrap(parseMailJSON(runner.calls[0]))
        XCTAssertEqual(payload["include_body"], .bool(false))
        XCTAssertEqual(payload["limit"], .int(25))
        XCTAssertFalse(runner.calls[0].contains("send messageRef"))
    }

    func testReadReturnsContentAndAWriteDropsIt() {
        let content = "Private message body"
        let read = mailJSON(.object([
            "ok": .bool(true),
            "data": .object([
                "id": .string("m-1"),
                "content": .string(content),
                "subject": .string("Hello"),
                "read_status_restored": .bool(true),
                "content_truncated": .bool(false),
                "source": .string("raw source stays out")
            ])
        ]))
        let got = invokeMail(operation: "mail_get_message", arguments: ["message_id": .string("m-1")], runner: FakeMailRunner(stdout: read))
        XCTAssertEqual(got["data"]?["content"], .string(content))
        XCTAssertEqual(got["data"]?["read_status_restored"], .bool(true))
        XCTAssertNil(got["data"]?["source"])

        let moved = invokeMail(
            operation: "mail_move_message",
            arguments: ["message_id": .string("m-1"), "mailbox_id": .string("box")],
            runner: FakeMailRunner(stdout: mailJSON(.object([
                "ok": .bool(true),
                "data": .object([
                    "moved": .bool(true),
                    "sent": .bool(false),
                    "message_id": .string("m-2"),
                    "mailbox_id": .string("box"),
                    "content": .string(content),
                    "body": .string(content)
                ])
            ])))
        )
        XCTAssertEqual(moved["data"]?["moved"], .bool(true))
        XCTAssertNil(moved["data"]?["content"])
        XCTAssertNil(moved["data"]?["body"])
    }

    func testTimeoutAndDeniedAndUncertainWritesDoNotClaimSuccess() {
        let timeout = ThrowingMailRunner(failure: MailScriptFailure(kind: .timedOut))
        let sendTimeout = invokeMail(operation: "mail_send_message", arguments: sendArguments, runner: timeout)
        let readTimeout = invokeMail(operation: "mail_get_message", arguments: ["message_id": .string("m-1")], runner: timeout)
        XCTAssertEqual(sendTimeout["error"]?["code"], .string("outcome_unknown"))
        XCTAssertEqual(sendTimeout["error"]?["cause_code"], .string("TIMEOUT"))
        XCTAssertEqual(readTimeout["error"]?["code"], .string("TIMEOUT"))
        XCTAssertTrue(readTimeout["error"]?["message"]?.string?.contains("leave that mark in place") == true)

        let denied = ThrowingMailRunner(failure: MailScriptFailure(kind: .process(exitCode: 1, stderr: "Not authorized to send Apple events to Mail. (-1743)")))
        let deniedSend = invokeMail(operation: "mail_send_message", arguments: sendArguments, runner: denied)
        XCTAssertEqual(deniedSend["error"]?["code"], .string("AUTOMATION_DENIED"))

        let late = FakeMailRunner(stdout: mailJSON(.object([
            "ok": .bool(false),
            "error": .object(["code": .string("MAIL_ERROR"), "message": .string("Late failure"), "apple_event_error": .int(-1728)])
        ])))
        let uncertain = invokeMail(operation: "mail_delete_message", arguments: ["message_id": .string("m-1")], runner: late)
        XCTAssertEqual(uncertain["error"]?["code"], .string("outcome_unknown"))
        XCTAssertEqual(uncertain["error"]?["apple_event_error"], .int(-1728))

        let trash = FakeMailRunner(stdout: mailJSON(.object([
            "ok": .bool(false),
            "error": .object(["code": .string("UNSUPPORTED_OPERATION"), "message": .string("Already in Trash.")])
        ])))
        let refused = invokeMail(operation: "mail_delete_message", arguments: ["message_id": .string("m-1")], runner: trash)
        XCTAssertEqual(refused["error"]?["code"], .string("UNSUPPORTED_OPERATION"))
    }

    func testDraftThatClaimsASendIsUnknownAndARealSendEchoesNoBody() {
        let claimed = invokeMail(
            operation: "mail_create_draft",
            arguments: ["subject": .string("Hello")],
            runner: FakeMailRunner(stdout: mailJSON(.object([
                "ok": .bool(true),
                "data": .object(["sent": .bool(true), "subject": .string("Hello"), "body": .string("secret")])
            ])))
        )
        XCTAssertEqual(claimed["error"]?["code"], .string("outcome_unknown"))
        XCTAssertFalse(mailJSON(claimed).contains("secret"))

        let sent = invokeMail(
            operation: "mail_send_message",
            arguments: sendArguments,
            runner: FakeMailRunner(stdout: mailJSON(.object([
                "ok": .bool(true),
                "data": .object([
                    "sent": .bool(true),
                    "accepted": .bool(true),
                    "remote_delivery_confirmed": .bool(false),
                    "subject": .string("Hello"),
                    "message_id": .null,
                    "content": .string("secret body")
                ])
            ])))
        )
        XCTAssertEqual(sent["data"]?["sent"], .bool(true))
        XCTAssertEqual(sent["data"]?["remote_delivery_confirmed"], .bool(false))
        XCTAssertNil(sent["data"]?["content"])
        XCTAssertFalse(mailJSON(sent).contains("secret body"))
    }

    func testEmbeddedScriptMatchesTheRepositorySource() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let file = try String(contentsOf: root.appendingPathComponent("scripts/mail.applescript"), encoding: .utf8)
        XCTAssertEqual(MailScript.source, file)
        XCTAssertEqual(MailScript.source.components(separatedBy: "send messageRef").count - 1, 1)
        let draft = try sourceSlice("on createDraft", "on sendMessage")
        let send = try sourceSlice("on sendMessage", "on deleteMessage")
        XCTAssertFalse(draft.contains("send messageRef"))
        XCTAssertEqual(send.components(separatedBy: "send messageRef").count - 1, 1)
        let lowered = MailScript.source.lowercased()
        XCTAssertFalse(lowered.contains("do shell script"))
        XCTAssertFalse(lowered.contains("password"))
        XCTAssertFalse(lowered.contains("\nforward "))
        XCTAssertFalse(lowered.contains(" redirect "))
        XCTAssertFalse(MailScript.source.contains("\nreply "))
    }

    func testStaticAppleScriptCompilesWithoutExecutingMail() throws {
        try XCTSkipUnless(FileManager.default.isExecutableFile(atPath: "/usr/bin/osacompile"), "osacompile is not on this machine")
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("pome-mail-compile-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent("mail.applescript")
        try MailScript.source.write(to: source, atomically: true, encoding: .utf8)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osacompile")
        process.arguments = ["-o", directory.appendingPathComponent("mail.scpt").path, source.path]
        let errors = Pipe()
        process.standardError = errors
        try process.run()
        process.waitUntilExit()
        let stderr = String(data: errors.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        XCTAssertEqual(process.terminationStatus, 0, stderr)
        XCTAssertEqual(process.executableURL?.path, "/usr/bin/osacompile")
    }

    private var sendArguments: [String: MailValue] {
        ["subject": .string("Hello"), "to": .array([.string("synthetic@example.com")])]
    }

    private func draftStdout(subject: String) -> String {
        mailJSON(.object([
            "ok": .bool(true),
            "data": .object([
                "sent": .bool(false),
                "accepted": .bool(false),
                "remote_delivery_confirmed": .bool(false),
                "subject": .string(subject),
                "message_id": .null,
                "to": .array([.string("synthetic@example.com")]),
                "cc": .array([]),
                "bcc": .array([]),
                "from": .null
            ])
        ]))
    }

    func testReadWriteMoveToTrashIsRefusedBeforeTheMailboxChanges() throws {
        let move = try sourceSlice("on moveMessage", "on createDraft")
        let refusal = try XCTUnwrap(move.range(of: "if destinationIsTrash and modeText is not \"full\" then my failWith(\"UNSUPPORTED_OPERATION\", \"Moving a message to Trash requires full mode. The message was not moved.\")"))
        let assignment = try XCTUnwrap(move.range(of: "set mailbox of messageRef to destRef"))
        XCTAssertLessThan(refusal.lowerBound, assignment.lowerBound)
        let identity = try XCTUnwrap(move.range(of: "trashMailbox(destAccountRef)"))
        XCTAssertLessThan(identity.lowerBound, assignment.lowerBound)

        let readWrite = FakeMailRunner(stdout: "{}")
        _ = invokeMail(
            operation: "mail_move_message",
            arguments: ["message_id": .string("m"), "mailbox_id": .string("b")],
            runner: readWrite,
            mode: "read-write"
        )
        let payload = try XCTUnwrap(parseMailJSON(readWrite.calls[0]))
        XCTAssertEqual(payload["pome_mode"], .string("read-write"))
        XCTAssertEqual(readWrite.timeouts, [120])

        let full = FakeMailRunner(stdout: "{}")
        _ = invokeMail(
            operation: "mail_move_message",
            arguments: ["message_id": .string("m"), "mailbox_id": .string("b")],
            runner: full,
            mode: "full"
        )
        XCTAssertEqual(try XCTUnwrap(parseMailJSON(full.calls[0]))["pome_mode"], .string("full"))
    }

    func testDeleteIdentifiesTrashByIdentityAndDoesNotPermanentlyDelete() throws {
        let delete = try sourceSlice("on deleteMessage", "on prepareOutgoing")
        let helper = try sourceSlice("on trashMailbox", "on mailboxesMatch")
        XCTAssertTrue(helper.contains("trash mailbox of accountRef"))
        XCTAssertTrue(delete.contains("trashMailbox(accountRef)"))
        XCTAssertTrue(delete.contains("set mailbox of messageRef to trashRef"))
        XCTAssertFalse(delete.contains("delete message"))
        XCTAssertFalse(delete.contains("deleted messages"))
        let move = try XCTUnwrap(delete.range(of: "set mailbox of messageRef to trashRef"))
        let landing = try XCTUnwrap(delete.range(of: "set landed to my mailboxesMatch(my mailboxOfMessage(messageRef), trashRef)"))
        let claim = try XCTUnwrap(delete.range(of: "forKey:\"deleted\""))
        XCTAssertLessThan(move.lowerBound, landing.lowerBound)
        XCTAssertLessThan(landing.lowerBound, claim.lowerBound)
        XCTAssertTrue(delete.contains("if landed is not true then my failWith(\"MAIL_ERROR\", \"Mail did not report the message in Trash. Inspect the mailbox before retrying.\")"))
        XCTAssertFalse(delete.contains("left where it is"))
        XCTAssertFalse(MailScript.source.contains("isTrashMailbox"))
        XCTAssertFalse(MailScript.source.contains("to delete"))
        XCTAssertEqual(MailScript.source.components(separatedBy: "set mailbox of messageRef to trashRef").count - 1, 1)
    }

    func testDeleteSuccessReportsTrashAndRejectsAPermanentResult() {
        let success = invokeMail(
            operation: "mail_delete_message",
            arguments: ["message_id": .string("m-1")],
            runner: FakeMailRunner(stdout: mailJSON(.object([
                "ok": .bool(true),
                "data": .object([
                    "deleted": .bool(true),
                    "trashed": .bool(true),
                    "permanent": .bool(false),
                    "sent": .bool(false),
                    "message_id": .string("m-1"),
                    "body": .string("secret")
                ])
            ])))
        )
        XCTAssertEqual(success["ok"], .bool(true))
        XCTAssertEqual(success["data"]?["deleted"], .bool(true))
        XCTAssertEqual(success["data"]?["trashed"], .bool(true))
        XCTAssertEqual(success["data"]?["permanent"], .bool(false))
        XCTAssertEqual(success["data"]?["sent"], .bool(false))
        XCTAssertNil(success["data"]?["body"])

        let permanent = invokeMail(
            operation: "mail_delete_message",
            arguments: ["message_id": .string("m-1")],
            runner: FakeMailRunner(stdout: mailJSON(.object([
                "ok": .bool(true),
                "data": .object(["deleted": .bool(true), "trashed": .bool(true), "permanent": .bool(true), "sent": .bool(false)])
            ])))
        )
        XCTAssertEqual(permanent["error"]?["code"], .string("outcome_unknown"))
        XCTAssertEqual(permanent["error"]?["cause_code"], .string("INVALID_RESPONSE"))

        let missingTrash = invokeMail(
            operation: "mail_delete_message",
            arguments: ["message_id": .string("m-1")],
            runner: FakeMailRunner(stdout: mailJSON(.object([
                "ok": .bool(true),
                "data": .object(["deleted": .bool(true), "permanent": .bool(false), "sent": .bool(false)])
            ])))
        )
        XCTAssertEqual(missingTrash["error"]?["code"], .string("outcome_unknown"))
    }

    func testAccountsAndMailboxesRequireIdsAndMessageFlags() {
        let accounts = invokeMail(
            operation: "mail_list_accounts",
            arguments: [:],
            runner: FakeMailRunner(stdout: mailJSON(.object([
                "ok": .bool(true),
                "data": .object(["accounts": .array([.object(["id": .string("a-1"), "name": .string("Mail"), "password": .string("no")])])])
            ])))
        )
        XCTAssertEqual(accounts["data"]?["accounts"]?.array?.first?["id"], .string("a-1"))
        XCTAssertNil(accounts["data"]?["accounts"]?.array?.first?["password"])
        let missingAccount = invokeMail(
            operation: "mail_list_accounts",
            arguments: [:],
            runner: FakeMailRunner(stdout: mailJSON(.object(["ok": .bool(true), "data": .object(["accounts": .array([.object(["name": .string("Mail")])])])])))
        )
        XCTAssertEqual(missingAccount["error"]?["code"], .string("INVALID_RESPONSE"))

        let boxes = invokeMail(
            operation: "mail_list_mailboxes",
            arguments: [:],
            runner: FakeMailRunner(stdout: mailJSON(.object([
                "ok": .bool(true),
                "data": .object(["mailboxes": .array([.object(["id": .string("b-1"), "name": .string("Inbox"), "is_trash": .bool(false), "trash_identified": .bool(true)])])])
            ])))
        )
        XCTAssertEqual(boxes["data"]?["mailboxes"]?.array?.first?["is_trash"], .bool(false))
        let missingBox = invokeMail(
            operation: "mail_list_mailboxes",
            arguments: [:],
            runner: FakeMailRunner(stdout: mailJSON(.object(["ok": .bool(true), "data": .object(["mailboxes": .array([.object(["id": .string("b-1")])])])])))
        )
        XCTAssertEqual(missingBox["error"]?["code"], .string("INVALID_RESPONSE"))
    }

    func testReadStatusFlagsAndABodylessListDropsContent() {
        for restored in [true, false] {
            let got = invokeMail(
                operation: "mail_get_message",
                arguments: ["message_id": .string("m-1")],
                runner: FakeMailRunner(stdout: messagePage(restored: restored, truncated: false))
            )
            XCTAssertEqual(got["data"]?["read_status_restored"], .bool(restored))
            XCTAssertEqual(got["data"]?["content_truncated"], .bool(false))
        }
        let missing = invokeMail(
            operation: "mail_get_message",
            arguments: ["message_id": .string("m-1")],
            runner: FakeMailRunner(stdout: mailJSON(.object(["ok": .bool(true), "data": .object(["id": .string("m-1"), "content": .string("x")])])))
        )
        XCTAssertEqual(missing["error"]?["code"], .string("INVALID_RESPONSE"))

        let hidden = invokeMail(
            operation: "mail_list_messages",
            arguments: ["mailbox_id": .string("box"), "include_body": .bool(false)],
            runner: FakeMailRunner(stdout: mailJSON(.object([
                "ok": .bool(true),
                "data": .object([
                    "messages": .array([.object(["id": .string("m-1"), "subject": .string("Hello"), "content": .string("secret")])]),
                    "mailbox_id": .string("box"), "offset": .int(0), "limit": .int(25), "scan_limited": .bool(false), "examined": .int(1), "has_more": .bool(false)
                ])
            ])))
        )
        XCTAssertEqual(hidden["data"]?["messages"]?.array?.first?["subject"], .string("Hello"))
        XCTAssertNil(hidden["data"]?["messages"]?.array?.first?["content"])

        let shown = invokeMail(
            operation: "mail_list_messages",
            arguments: ["mailbox_id": .string("box"), "include_body": .bool(true)],
            runner: FakeMailRunner(stdout: mailJSON(.object([
                "ok": .bool(true),
                "data": .object([
                    "messages": .array([.object(["id": .string("m-1"), "content": .string("secret"), "read_status_restored": .bool(true), "content_truncated": .bool(false)])]),
                    "offset": .int(0), "limit": .int(25), "scan_limited": .bool(false), "examined": .int(1), "has_more": .bool(false)
                ])
            ])))
        )
        XCTAssertEqual(shown["data"]?["messages"]?.array?.first?["content"], .string("secret"))
        let bare = invokeMail(
            operation: "mail_list_messages",
            arguments: ["mailbox_id": .string("box"), "include_body": .bool(true)],
            runner: FakeMailRunner(stdout: mailJSON(.object([
                "ok": .bool(true),
                "data": .object([
                    "messages": .array([.object(["id": .string("m-1"), "content": .string("secret")])]),
                    "offset": .int(0), "limit": .int(25), "scan_limited": .bool(false), "examined": .int(1), "has_more": .bool(false)
                ])
            ])))
        )
        XCTAssertEqual(bare["error"]?["code"], .string("INVALID_RESPONSE"))
    }

    func testMalformedOutputNotFoundAndBoundariesDoNotReachASecondCall() throws {
        for text in ["", "not-json", "[]", "null"] {
            let read = invokeMail(operation: "mail_get_message", arguments: ["message_id": .string("m-1")], runner: FakeMailRunner(stdout: text))
            let write = invokeMail(operation: "mail_delete_message", arguments: ["message_id": .string("m-1")], runner: FakeMailRunner(stdout: text))
            XCTAssertEqual(read["error"]?["code"], .string("INVALID_RESPONSE"), text)
            XCTAssertEqual(write["error"]?["code"], .string("outcome_unknown"), text)
        }
        let unavailable = ThrowingMailRunner(failure: MailScriptFailure(kind: .failedToStart))
        XCTAssertEqual(invokeMail(operation: "mail_get_message", arguments: ["message_id": .string("m-1")], runner: unavailable)["error"]?["code"], .string("APP_UNAVAILABLE"))
        let invalid = ThrowingMailRunner(failure: MailScriptFailure(kind: .invalidOutput))
        XCTAssertEqual(invokeMail(operation: "mail_get_message", arguments: ["message_id": .string("m-1")], runner: invalid)["error"]?["code"], .string("INVALID_RESPONSE"))
        XCTAssertEqual(invokeMail(operation: "mail_delete_message", arguments: ["message_id": .string("m-1")], runner: invalid)["error"]?["code"], .string("outcome_unknown"))
        let buried = ThrowingMailRunner(failure: MailScriptFailure(kind: .process(exitCode: 1, stderr: "(-1743) was mentioned, then something else")))
        XCTAssertEqual(invokeMail(operation: "mail_send_message", arguments: sendArguments, runner: buried)["error"]?["code"], .string("outcome_unknown"))
        XCTAssertFalse(mailJSON(invokeMail(operation: "mail_send_message", arguments: sendArguments, runner: buried)).contains("something else"))

        for operation in ["mail_get_message", "mail_delete_message"] {
            let arguments: [String: MailValue] = operation == "mail_move_message"
                ? ["message_id": .string("m-1"), "mailbox_id": .string("box")]
                : ["message_id": .string("m-1")]
            let response = invokeMail(
                operation: operation,
                arguments: arguments,
                runner: FakeMailRunner(stdout: mailJSON(.object(["ok": .bool(false), "error": .object(["code": .string("NOT_FOUND"), "message": .string("Missing.")])])))
            )
            XCTAssertEqual(response["error"]?["code"], .string("NOT_FOUND"), operation)
        }
        let moveMissing = invokeMail(
            operation: "mail_move_message",
            arguments: ["message_id": .string("m-1"), "mailbox_id": .string("box")],
            runner: FakeMailRunner(stdout: mailJSON(.object(["ok": .bool(false), "error": .object(["code": .string("NOT_FOUND"), "message": .string("Missing.")])])))
        )
        XCTAssertEqual(moveMissing["error"]?["code"], .string("NOT_FOUND"))

        let subject = String(repeating: "a", count: 998)
        let accepted = FakeMailRunner(stdout: draftStdout(subject: subject))
        XCTAssertEqual(invokeMail(operation: "mail_create_draft", arguments: ["subject": .string(subject)], runner: accepted)["ok"], .bool(true))
        let rejected = FakeMailRunner(stdout: "{}")
        XCTAssertEqual(invokeMail(operation: "mail_create_draft", arguments: ["subject": .string(subject + "a")], runner: rejected)["error"]?["code"], .string("INVALID_ARGUMENT"))
        XCTAssertTrue(rejected.calls.isEmpty)
        let emoji = "Café 🍎 \"quoted\""
        let runner = FakeMailRunner(stdout: draftStdout(subject: emoji))
        _ = invokeMail(operation: "mail_create_draft", arguments: ["subject": .string(emoji), "body": .string(emoji)], runner: runner)
        let payload = try XCTUnwrap(parseMailJSON(runner.calls[0]))
        XCTAssertEqual(payload["subject"], .string(emoji))
        XCTAssertEqual(payload["body"], .string(emoji))
    }

    func testRuntimeJournalDropsTheBodyAndReplaysOneSend() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let runner = FakeMailRunner(stdout: mailJSON(.object([
            "ok": .bool(true),
            "data": .object([
                "sent": .bool(true),
                "accepted": .bool(true),
                "remote_delivery_confirmed": .bool(false),
                "subject": .string("Hello"),
                "content": .string("secret body"),
                "body": .string("secret body")
            ])
        ])))
        let backend = MailInvokeBackend(runner: runner)
        let runtime = try Runtime(mode: "full", stateDirectory: directory, backend: backend)
        let arguments: [String: JSONValue] = [
            "subject": .string("Hello"),
            "body": .string("secret body"),
            "to": .array([.string("synthetic@example.com")]),
            "request_id": .string("mail-compose-1"),
            "dry_run": .bool(false)
        ]
        let first = runtime.call(name: "mail_send_message", arguments: arguments)
        let replay = runtime.call(name: "mail_send_message", arguments: arguments)
        XCTAssertEqual(first["data"]?["sent"], .bool(true))
        XCTAssertNil(first["data"]?["body"])
        XCTAssertNil(first["data"]?["content"])
        XCTAssertFalse(jsonText(first).contains("secret body"))
        XCTAssertEqual(replay["replayed"], .bool(true))
        XCTAssertEqual(runner.calls.count, 1)
        XCTAssertEqual(runner.timeouts, [120])
        XCTAssertFalse(runner.calls[0].contains("request_id"))
        XCTAssertFalse(runner.calls[0].contains("dry_run"))
        XCTAssertTrue(runner.calls[0].contains("secret body"))
        let payload = try XCTUnwrap(parseMailJSON(runner.calls[0]))
        XCTAssertEqual(payload["pome_mode"], .string("full"))
    }

    private func messagePage(restored: Bool, truncated: Bool) -> String {
        mailJSON(.object([
            "ok": .bool(true),
            "data": .object([
                "id": .string("m-1"),
                "content": .string("Hello"),
                "read_status_restored": .bool(restored),
                "content_truncated": .bool(truncated)
            ])
        ]))
    }

    func testResumeExaminedContinuesPastTheExamineCapWithoutMail() throws {
        var messages = (0..<mailListExamineCap).map { index in
            MailListCandidate(subject: "noise \(index)", sender: "a@example.com", isRead: true, id: "m-\(index)")
        }
        messages.append(MailListCandidate(subject: "Later Match", sender: "b@example.com", isRead: false, id: "m-later"))
        let first = scanMailMessages(messages, query: "later match", unreadOnly: true)
        XCTAssertEqual(first.ids, [])
        XCTAssertEqual(first.examined, mailListExamineCap)
        XCTAssertTrue(first.scanLimited)
        XCTAssertNil(first.hasMore)
        XCTAssertNil(first.matchCount)
        XCTAssertEqual(first.resumeExamined, mailListExamineCap)

        let second = scanMailMessages(messages, query: "later match", unreadOnly: true, resumeExamined: try XCTUnwrap(first.resumeExamined))
        XCTAssertEqual(second.ids, ["m-later"])
        XCTAssertEqual(second.examined, 1)
        XCTAssertFalse(second.scanLimited)
        XCTAssertEqual(second.hasMore, false)
        XCTAssertEqual(second.matchCount, 1)
        XCTAssertNil(second.resumeExamined)

        let bySender = scanMailMessages(
            [MailListCandidate(subject: "other", sender: "Later Match", isRead: false, id: "m-sender")],
            query: "later match"
        )
        XCTAssertEqual(bySender.ids, ["m-sender"])
        XCTAssertFalse(mailMessageMatches(subject: "Later Match", sender: "a@example.com", isRead: true, query: "later match", unreadOnly: true))

        let page = (0..<150).map { MailListCandidate(subject: "all", sender: "a@example.com", isRead: false, id: "m-\($0)") }
        let filled = scanMailMessages(page, limit: 100)
        XCTAssertEqual(filled.ids.count, 100)
        XCTAssertEqual(filled.examined, 101)
        XCTAssertEqual(filled.hasMore, true)
        XCTAssertFalse(filled.scanLimited)
        XCTAssertNil(filled.resumeExamined)
        let rest = scanMailMessages(page, limit: 100, offset: 100)
        XCTAssertEqual(rest.ids, (100..<150).map { "m-\($0)" })
        XCTAssertEqual(rest.matchCount, 150)
        XCTAssertNil(rest.resumeExamined)

        let skipped = scanMailMessages(page, limit: 2, resumeExamined: 3)
        XCTAssertEqual(skipped.ids, ["m-3", "m-4"])
        XCTAssertEqual(skipped.examined, 3)
        XCTAssertEqual(skipped.hasMore, true)
        XCTAssertNil(skipped.resumeExamined)
        let pastEnd = scanMailMessages(page, resumeExamined: page.count)
        XCTAssertEqual(pastEnd.ids, [])
        XCTAssertEqual(pastEnd.examined, 0)
        XCTAssertEqual(pastEnd.matchCount, 0)
        XCTAssertNil(pastEnd.resumeExamined)

        XCTAssertTrue(MailScript.source.contains("resume_examined"))

        let capped = invokeMail(
            operation: "mail_list_messages",
            arguments: ["mailbox_id": .string("box")],
            runner: FakeMailRunner(stdout: mailJSON(.object([
                "ok": .bool(true),
                "data": .object([
                    "messages": .array([]),
                    "offset": .int(0), "limit": .int(25), "scan_limited": .bool(true), "examined": .int(2000), "has_more": .null
                ])
            ])))
        )
        XCTAssertEqual(capped["error"]?["code"], .string("INVALID_RESPONSE"))
        let extraRunner = FakeMailRunner(stdout: mailJSON(.object([
            "ok": .bool(true),
            "data": .object([
                "messages": .array([]),
                "offset": .int(0), "limit": .int(25), "scan_limited": .bool(false), "examined": .int(1),
                "has_more": .bool(false), "resume_examined": .int(1)
            ])
        ])))
        let extra = invokeMail(
            operation: "mail_list_messages",
            arguments: ["mailbox_id": .string("box"), "resume_examined": .int(0)],
            runner: extraRunner
        )
        XCTAssertEqual(extra["error"]?["code"], .string("INVALID_RESPONSE"))
        let payload = try XCTUnwrap(parseMailJSON(extraRunner.calls[0]))
        XCTAssertEqual(payload["resume_examined"], .int(0))
    }

    private func sourceSlice(_ start: String, _ end: String) throws -> String {
        guard let startRange = MailScript.source.range(of: start),
              let endRange = MailScript.source.range(of: end),
              startRange.lowerBound < endRange.lowerBound else {
            XCTFail("Missing script range \(start) .. \(end)")
            return ""
        }
        let slice = String(MailScript.source[startRange.lowerBound..<endRange.lowerBound])
        if slice.isEmpty { XCTFail("Empty script range \(start) .. \(end)") }
        return slice
    }
}

private extension MailValue {
    var stringDump: String { mailJSON(self) }
}

private final class FakeMailRunner: MailScriptRunning, @unchecked Sendable {
    let stdout: String
    var calls: [String] = []
    var timeouts: [TimeInterval] = []
    init(stdout: String) { self.stdout = stdout }
    func run(payload: String, timeout: TimeInterval) throws -> String {
        calls.append(payload)
        timeouts.append(timeout)
        return stdout
    }
}

private final class MailInvokeBackend: AppleBackend, @unchecked Sendable {
    let runner: FakeMailRunner
    init(runner: FakeMailRunner) { self.runner = runner }
    func call(backend: String, operation: String, arguments: [String: JSONValue]) throws -> JSONValue {
        var fields = arguments
        let mode: String
        if case .string(let value) = fields.removeValue(forKey: "pome_mode") {
            mode = value
        } else {
            mode = "read-only"
        }
        return jsonFromMail(invokeMail(operation: operation, arguments: mailArguments(fields), runner: runner, timeout: 120, mode: mode))
    }
}

private struct ThrowingMailRunner: MailScriptRunning {
    let failure: MailScriptFailure
    func run(payload: String, timeout: TimeInterval) throws -> String { throw failure }
}
