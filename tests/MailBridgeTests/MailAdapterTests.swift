import XCTest
@testable import MailBridge

final class MailAdapterTests: XCTestCase {
    func testValidationRejectsBadArgumentsBeforeTheRunner() {
        let cases: [(String, [String: MailValue])] = [
            ("mail_get_message", [:]),
            ("mail_get_message", ["message_id": .string(" ")]),
            ("mail_list_messages", ["mailbox_id": .string("box"), "limit": .int(0)]),
            ("mail_list_messages", ["mailbox_id": .string("box"), "include_body": .string("false")]),
            ("mail_create_draft", [:]),
            ("mail_create_draft", ["subject": .string("two\nlines")]),
            ("mail_send_message", ["subject": .string("Hello")]),
            ("mail_send_message", ["subject": .string("Hello"), "to": .array([.string("not-an-email")])]),
            ("mail_send_message", ["body": .string("Hello"), "to": .array([.string("a@b.co")]), "from": .string("bad")]),
            ("mail_move_message", ["message_id": .string("m"), "mailbox_id": .string("b"), "extra": .string("x")]),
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
        let payload = try XCTUnwrap(parseMailJSON(runner.calls[0]))
        XCTAssertEqual(payload["include_body"], .bool(false))
        XCTAssertEqual(payload["limit"], .int(25))
        XCTAssertFalse(runner.calls[0].contains("send messageRef"))
    }

    func testReadReturnsContentAndAWriteDropsIt() {
        let content = "Private message body"
        let read = mailJSON(.object([
            "ok": .bool(true),
            "data": .object(["id": .string("m-1"), "content": .string(content), "subject": .string("Hello")])
        ]))
        let got = invokeMail(operation: "mail_get_message", arguments: ["message_id": .string("m-1")], runner: FakeMailRunner(stdout: read))
        XCTAssertEqual(got["data"]?["content"], .string(content))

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
        let draft = sourceSlice("on createDraft", "on sendMessage")
        let send = sourceSlice("on sendMessage", "on deleteMessage")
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

    private func sourceSlice(_ start: String, _ end: String) -> String {
        guard let startRange = MailScript.source.range(of: start), let endRange = MailScript.source.range(of: end) else {
            return ""
        }
        return String(MailScript.source[startRange.lowerBound..<endRange.lowerBound])
    }
}

private extension MailValue {
    var stringDump: String { mailJSON(self) }
}

private final class FakeMailRunner: MailScriptRunning, @unchecked Sendable {
    let stdout: String
    var calls: [String] = []
    init(stdout: String) { self.stdout = stdout }
    func run(payload: String, timeout: TimeInterval) throws -> String {
        calls.append(payload)
        return stdout
    }
}

private struct ThrowingMailRunner: MailScriptRunning {
    let failure: MailScriptFailure
    func run(payload: String, timeout: TimeInterval) throws -> String { throw failure }
}
