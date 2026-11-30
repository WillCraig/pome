import Foundation
import PomeCore

public enum MailValue: Equatable, Sendable {
    case null
    case bool(Bool)
    case int(Int64)
    case double(Double)
    case string(String)
    case array([MailValue])
    case object([String: MailValue])

    var object: [String: MailValue]? { if case .object(let value) = self { return value }; return nil }
    var string: String? { if case .string(let value) = self { return value }; return nil }
    var int: Int64? { if case .int(let value) = self { return value }; return nil }
    var bool: Bool? { if case .bool(let value) = self { return value }; return nil }
    var array: [MailValue]? { if case .array(let value) = self { return value }; return nil }
    subscript(key: String) -> MailValue? { object?[key] }
}

public struct MailScriptFailure: Error, Equatable {
    public enum Kind: Equatable {
        case timedOut
        case failedToStart
        case process(exitCode: Int32, stderr: String)
        case invalidOutput
    }
    public let kind: Kind
    public init(kind: Kind) { self.kind = kind }
}

public protocol MailScriptRunning: Sendable {
    func run(payload: String, timeout: TimeInterval) throws -> String
}

private let operations: [String: Set<String>] = [
    "mail_list_accounts": [],
    "mail_list_mailboxes": ["account_id"],
    "mail_list_messages": ["mailbox_id", "query", "unread_only", "include_body", "limit", "offset", "resume_examined"],
    "mail_get_message": ["message_id"],
    "mail_move_message": ["message_id", "mailbox_id"],
    "mail_create_draft": ["subject", "body", "to", "cc", "bcc", "from"],
    "mail_send_message": ["subject", "body", "to", "cc", "bcc", "from"],
    "mail_delete_message": ["message_id"]
]
private let requiredKeys: [String: Set<String>] = [
    "mail_list_messages": ["mailbox_id"],
    "mail_get_message": ["message_id"],
    "mail_move_message": ["message_id", "mailbox_id"],
    "mail_delete_message": ["message_id"]
]
private let readOperations: Set<String> = [
    "mail_list_accounts", "mail_list_mailboxes", "mail_list_messages", "mail_get_message"
]
private let addressKeys = ["to", "cc", "bcc"]
private let addressPattern = #"^[^\s@<>",]+@[^\s@<>",]+\.[^\s@<>",]+$"#

public func invokeMail(operation: String, arguments: [String: MailValue], runner: any MailScriptRunning, timeout: TimeInterval = 120, mode: String = "read-only") -> MailValue {
    var request: [String: MailValue]
    do { request = try validateMailRequest(operation: operation, arguments: arguments) }
    catch let error as MailInput { return argumentError(error.description) }
    catch { return argumentError(error.localizedDescription) }
    guard mode == "read-only" || mode == "read-write" || mode == "full" else {
        return argumentError("Mode must be one of read-only, read-write, full.")
    }
    request["pome_mode"] = .string(mode)
    let payload = mailJSON(.object(request))
    if payload.lengthOfBytes(using: .utf8) > 1_500_000 {
        return argumentError("Request exceeds the 1.5 MB Mail body limit.")
    }
    let stdout: String
    do { stdout = try runner.run(payload: payload, timeout: timeout) }
    catch let failure as MailScriptFailure {
        switch failure.kind {
        case .timedOut:
            return uncertain(operation, "TIMEOUT", timeoutMessage(operation: operation, request: request))
        case .failedToStart:
            return error("APP_UNAVAILABLE", "Unable to start osascript.")
        case .process(let code, let stderr):
            if automationDenied(stderr) {
                return error("AUTOMATION_DENIED", "Mail Automation was denied. (-1743)", ["process_exit_code": .int(Int64(code))])
            }
            return uncertain(operation, "MAIL_ERROR", "Mail returned an error. (\(code))", ["process_exit_code": .int(Int64(code))])
        case .invalidOutput:
            return uncertain(operation, "INVALID_RESPONSE", "Mail bridge output was not one JSON object.")
        }
    }
    catch let caught {
        _ = caught
        return error("APP_UNAVAILABLE", "Unable to start osascript.")
    }
    guard let parsed = parseMailJSON(stdout), let response = parsed.object else {
        return uncertain(operation, "INVALID_RESPONSE", "Mail bridge output was not one JSON object.")
    }
    return normalizeMailResponse(operation: operation, response: .object(response), request: request)
}

func validateMailRequest(operation: String, arguments: [String: MailValue]) throws -> [String: MailValue] {
    guard operations[operation] != nil else { throw MailInput("Unknown Mail operation.") }
    let unknown = Set(arguments.keys).subtracting(operations[operation]!)
    if !unknown.isEmpty { throw MailInput("Unexpected arguments: \(unknown.sorted().joined(separator: ", "))") }
    var request: [String: MailValue] = ["operation": .string(operation)]
    for (key, value) in arguments {
        if key == "limit" || key == "offset" || key == "resume_examined" {
            guard let number = value.int else { throw MailInput("\(key) must be an integer.") }
            if key == "limit" && !(1...100).contains(number) { throw MailInput("limit must be an integer from 1 to 100.") }
            if key == "offset" && !(0...100_000).contains(number) { throw MailInput("offset must be an integer from 0 to 100000.") }
            if key == "resume_examined" && !(0...100_000_000).contains(number) { throw MailInput("resume_examined must be an integer from 0 to 100000000.") }
        } else if key == "unread_only" || key == "include_body" {
            guard value.bool != nil else { throw MailInput("\(key) must be a boolean.") }
        } else if addressKeys.contains(key) {
            guard let entries = value.array else { throw MailInput("\(key) must be a list of email addresses.") }
            if entries.count > 50 { throw MailInput("\(key) has too many addresses.") }
            var addresses: [MailValue] = []
            for entry in entries {
                guard let text = entry.string else { throw MailInput("\(key) entries must be text.") }
                try checkAddress(text, key)
                addresses.append(.string(text))
            }
            request[key] = .array(addresses)
            continue
        } else {
            guard let text = value.string else { throw MailInput("\(key) must be text.") }
            if text.utf8.contains(0) { throw MailInput("\(key) cannot contain NUL characters.") }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if ["mailbox_id", "message_id", "account_id", "from"].contains(key) && trimmed.isEmpty {
                throw MailInput("\(key) must be nonempty.")
            }
            if key == "subject" || key == "body" || key == "from" || key == "query" {
                if key == "query" && text.count > 200 { throw MailInput("query must be at most 200 characters.") }
                if key == "subject" {
                    if text.count > 998 { throw MailInput("subject must be at most 998 characters.") }
                    if text.contains("\n") || text.contains("\r") { throw MailInput("subject must fit on one line.") }
                    if trimmed.isEmpty { throw MailInput("subject must be nonempty.") }
                }
                if key == "body" {
                    if text.count > 100_000 { throw MailInput("body must be at most 100000 characters.") }
                    if trimmed.isEmpty { throw MailInput("body must be nonempty.") }
                }
                if key == "from" {
                    try checkAddress(trimmed, "from")
                    request[key] = .string(trimmed)
                    continue
                }
            } else if trimmed.isEmpty {
                throw MailInput("\(key) must be nonempty.")
            }
        }
        request[key] = value
    }
    for key in requiredKeys[operation] ?? [] where request[key] == nil {
        throw MailInput("Missing required argument: \(key)")
    }
    if operation == "mail_list_messages" {
        if request["limit"] == nil { request["limit"] = .int(25) }
        if request["offset"] == nil { request["offset"] = .int(0) }
        if request["include_body"] == nil { request["include_body"] = .bool(false) }
        if request["unread_only"] == nil { request["unread_only"] = .bool(false) }
    }
    if operation == "mail_create_draft" || operation == "mail_send_message" {
        let subject = request["subject"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines)
        let body = request["body"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines)
        if (subject ?? "").isEmpty && (body ?? "").isEmpty {
            throw MailInput("subject or body is required.")
        }
        let recipients = request["to"]?.array ?? []
        if operation == "mail_send_message" && recipients.isEmpty {
            throw MailInput("Sending mail requires at least one to address.")
        }
    }
    return request
}

func normalizeMailResponse(operation: String, response: MailValue, request: [String: MailValue] = [:]) -> MailValue {
    guard response["ok"] == .bool(true) else {
        if response["ok"] == .bool(false), let detail = response["error"]?.object, let code = detail["code"]?.string, let message = detail["message"]?.string {
            if ["MAIL_ERROR", "TIMEOUT", "INVALID_RESPONSE"].contains(code) {
                var extra = detail
                extra.removeValue(forKey: "code")
                extra.removeValue(forKey: "message")
                return uncertain(operation, code, message, extra)
            }
            return response
        }
        return uncertain(operation, "INVALID_RESPONSE", "Mail bridge returned a malformed error response.")
    }
    guard var data = response["data"]?.object else {
        return uncertain(operation, "INVALID_RESPONSE", "Mail bridge returned malformed data.")
    }
    data.removeValue(forKey: "body")
    data.removeValue(forKey: "content")
    if operation == "mail_get_message" {
        guard let original = response["data"]?.object else {
            return uncertain(operation, "INVALID_RESPONSE", "Mail bridge returned a malformed message.")
        }
        guard original["id"]?.string != nil, original["content"]?.string != nil, original["read_status_restored"]?.bool != nil, original["content_truncated"]?.bool != nil else {
            return uncertain(operation, "INVALID_RESPONSE", "Mail bridge returned a malformed message.")
        }
        return .object(["ok": .bool(true), "data": .object(projected(original, keys: messageDetailKeys))])
    }
    if let key = ["mail_list_accounts": "accounts", "mail_list_mailboxes": "mailboxes", "mail_list_messages": "messages"][operation] {
        guard let entries = data[key]?.array else {
            return uncertain(operation, "INVALID_RESPONSE", "Mail bridge returned malformed \(key).")
        }
        let includeBody = request["include_body"] == .bool(true)
        var cleaned: [MailValue] = []
        for entry in entries {
            guard let object = entry.object, object["id"]?.string != nil else {
                return uncertain(operation, "INVALID_RESPONSE", "Mail bridge returned malformed \(key).")
            }
            if operation == "mail_list_mailboxes" {
                guard object["is_trash"]?.bool != nil, object["trash_identified"]?.bool != nil else {
                    return uncertain(operation, "INVALID_RESPONSE", "Mail bridge returned malformed \(key).")
                }
                cleaned.append(.object(projected(object, keys: mailboxKeys)))
            } else if operation == "mail_list_messages" {
                if includeBody {
                    guard object["content"]?.string != nil, object["read_status_restored"]?.bool != nil, object["content_truncated"]?.bool != nil else {
                        return uncertain(operation, "INVALID_RESPONSE", "Mail bridge returned a malformed message page.")
                    }
                    cleaned.append(.object(projected(object, keys: messageDetailKeys)))
                } else {
                    cleaned.append(.object(projected(object, keys: messageSummaryKeys)))
                }
            } else {
                cleaned.append(.object(projected(object, keys: accountKeys)))
            }
        }
        data[key] = .array(cleaned)
        if operation == "mail_list_messages" {
            guard data["scan_limited"]?.bool != nil, data["limit"]?.int != nil, data["offset"]?.int != nil, data["examined"]?.int != nil else {
                return uncertain(operation, "INVALID_RESPONSE", "Mail bridge returned a malformed message page.")
            }
            if data["scan_limited"] == .bool(true) {
                guard data["resume_examined"]?.int != nil else {
                    return uncertain(operation, "INVALID_RESPONSE", "Mail bridge returned a malformed message page.")
                }
            } else if data["resume_examined"] != nil {
                return uncertain(operation, "INVALID_RESPONSE", "Mail bridge returned a malformed message page.")
            }
            switch data["has_more"] {
            case .bool, .null:
                break
            default:
                return uncertain(operation, "INVALID_RESPONSE", "Mail bridge returned a malformed message page.")
            }
        }
        return .object(["ok": .bool(true), "data": .object(data)])
    }
    switch operation {
    case "mail_create_draft":
        if data["sent"] == .bool(true) {
            return uncertain(operation, "MAIL_ERROR", "Draft result claimed a send.")
        }
        guard data["sent"] == .bool(false), data["remote_delivery_confirmed"] == .bool(false), data["subject"]?.string != nil else {
            return uncertain(operation, "INVALID_RESPONSE", "Mail bridge returned a malformed draft.")
        }
    case "mail_send_message":
        guard data["sent"] == .bool(true), data["accepted"] == .bool(true), data["remote_delivery_confirmed"] == .bool(false), data["subject"]?.string != nil else {
            return uncertain(operation, "INVALID_RESPONSE", "Mail bridge returned a malformed send result.")
        }
    case "mail_move_message":
        guard data["moved"] == .bool(true), data["sent"] == .bool(false), data["message_id"]?.string != nil, data["mailbox_id"]?.string != nil else {
            return uncertain(operation, "INVALID_RESPONSE", "Mail bridge returned a malformed move result.")
        }
    case "mail_delete_message":
        guard data["deleted"] == .bool(true), data["trashed"] == .bool(true), data["permanent"] == .bool(false), data["sent"] == .bool(false) else {
            return uncertain(operation, "INVALID_RESPONSE", "Mail bridge returned a malformed delete result.")
        }
    default:
        return uncertain(operation, "INVALID_RESPONSE", "Mail bridge returned malformed data.")
    }
    var cleaned = data
    cleaned.removeValue(forKey: "body")
    cleaned.removeValue(forKey: "content")
    return .object(["ok": .bool(true), "data": .object(cleaned)])
}

public func mailArguments(_ arguments: [String: JSONValue]) -> [String: MailValue] {
    var result: [String: MailValue] = [:]
    for (key, value) in arguments { result[key] = mailValue(from: value) }
    return result
}

public func jsonFromMail(_ value: MailValue) -> JSONValue {
    switch value {
    case .null: return .null
    case .bool(let bool): return .bool(bool)
    case .int(let int): return .int(int)
    case .double(let double): return .double(double)
    case .string(let string): return .string(string)
    case .array(let array): return .array(array.map(jsonFromMail))
    case .object(let object):
        var result: [String: JSONValue] = [:]
        for (key, item) in object { result[key] = jsonFromMail(item) }
        return .object(result)
    }
}

private func mailValue(from value: JSONValue) -> MailValue {
    switch value {
    case .null: return .null
    case .bool(let bool): return .bool(bool)
    case .int(let int): return .int(int)
    case .double(let double): return .double(double)
    case .string(let string): return .string(string)
    case .array(let array): return .array(array.map(mailValue(from:)))
    case .object(let object):
        var result: [String: MailValue] = [:]
        for (key, item) in object { result[key] = mailValue(from: item) }
        return .object(result)
    }
}

private func checkAddress(_ value: String, _ key: String) throws {
    if value.utf8.contains(0) || value.contains("\n") || value.contains("\r") {
        throw MailInput("\(key) cannot contain control characters.")
    }
    guard value.range(of: addressPattern, options: .regularExpression) != nil else {
        throw MailInput("\(key) must be an email address.")
    }
}

private let accountKeys = ["id", "name", "enabled", "email_addresses"]
private let mailboxKeys = ["id", "account_id", "account_name", "name", "unread_count", "is_trash", "trash_identified"]
private let messageSummaryKeys = ["id", "mailbox_id", "subject", "sender", "date_received", "date_sent", "read", "flagged", "rfc822_message_id"]
private let messageDetailKeys = ["id", "mailbox_id", "subject", "sender", "date_received", "date_sent", "read", "flagged", "rfc822_message_id", "content", "content_truncated", "read_status_restored", "message_size", "to", "cc", "bcc", "attachments"]

private func projected(_ object: [String: MailValue], keys: [String]) -> [String: MailValue] {
    var result: [String: MailValue] = [:]
    for key in keys {
        if let value = object[key] { result[key] = value }
    }
    return result
}

private func timeoutMessage(operation: String, request: [String: MailValue]) -> String {
    var message = "Mail did not finish within the timeout."
    let readsContent = operation == "mail_get_message" || (operation == "mail_list_messages" && request["include_body"] == .bool(true))
    if readsContent {
        message += " Reading content can mark a message read, and a timeout can leave that mark in place."
    }
    return message
}

private func automationDenied(_ stderr: String) -> Bool {
    let trimmed = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.range(of: #"\(-1743\)\s*$"#, options: .regularExpression) != nil
}

private func uncertain(_ operation: String, _ code: String, _ message: String, _ extra: [String: MailValue] = [:]) -> MailValue {
    if !readOperations.contains(operation) {
        var details = extra
        details["cause_code"] = .string(code)
        let tail: String
        switch operation {
        case "mail_send_message":
            tail = " A message may have been sent; inspect Sent and Drafts before retrying."
        case "mail_delete_message":
            tail = " The message may have moved to Trash; inspect Mail before retrying."
        default:
            tail = " A Mail change may have completed; inspect Mail before retrying."
        }
        return error("outcome_unknown", message + tail, details)
    }
    return error(code, message, extra)
}

private func error(_ code: String, _ message: String, _ extra: [String: MailValue] = [:]) -> MailValue {
    var fields: [String: MailValue] = ["code": .string(code), "message": .string(message)]
    for (key, value) in extra { fields[key] = value }
    return .object(["ok": .bool(false), "error": .object(fields)])
}

private func argumentError(_ message: String) -> MailValue { error("INVALID_ARGUMENT", message) }

private struct MailInput: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

/// One message the listing walk can see. Body text is not a field: the query matches subject or sender only.
public struct MailListCandidate: Equatable, Sendable {
    public var subject: String
    public var sender: String
    public var isRead: Bool
    public var id: String

    public init(subject: String, sender: String, isRead: Bool, id: String) {
        self.subject = subject
        self.sender = sender
        self.isRead = isRead
        self.id = id
    }
}

/// Result of one bounded listing walk. `hasMore` and `matchCount` are nil when the walk stopped early. `resumeExamined` is set only when the examine cap stopped the walk.
public struct MailListScan: Equatable, Sendable {
    public var ids: [String]
    public var examined: Int
    public var scanLimited: Bool
    public var hasMore: Bool?
    public var matchCount: Int?
    public var resumeExamined: Int?
}

/// Keep this in step with `maxMessagesExamined` in `scripts/mail.applescript`.
public let mailListExamineCap = 2000

/// Skip `resumeExamined` messages, then apply the same cap, limit, offset, and subject-or-sender query as `listMessages`. Does not talk to Mail.
public func scanMailMessages(
    _ messages: [MailListCandidate],
    query: String? = nil,
    unreadOnly: Bool = false,
    limit: Int = 25,
    offset: Int = 0,
    resumeExamined: Int = 0,
    cap: Int = mailListExamineCap
) -> MailListScan {
    var examined = 0
    var matched = 0
    var ids: [String] = []
    var hasMore = false
    var scanLimited = false
    var finished = true
    var index = max(0, resumeExamined)
    while index < messages.count {
        if examined >= cap {
            scanLimited = true
            finished = false
            break
        }
        let message = messages[index]
        index += 1
        examined += 1
        if mailMessageMatches(subject: message.subject, sender: message.sender, isRead: message.isRead, query: query, unreadOnly: unreadOnly) {
            matched += 1
            if matched > offset {
                if ids.count < limit {
                    ids.append(message.id)
                } else {
                    hasMore = true
                    finished = false
                    break
                }
            }
        }
    }
    if finished {
        return MailListScan(ids: ids, examined: examined, scanLimited: false, hasMore: hasMore, matchCount: matched, resumeExamined: nil)
    }
    return MailListScan(
        ids: ids,
        examined: examined,
        scanLimited: scanLimited,
        hasMore: scanLimited ? nil : hasMore,
        matchCount: nil,
        resumeExamined: scanLimited ? resumeExamined + examined : nil
    )
}

func mailMessageMatches(subject: String, sender: String, isRead: Bool, query: String?, unreadOnly: Bool) -> Bool {
    if unreadOnly && isRead { return false }
    guard let query, !query.isEmpty else { return true }
    if subject.localizedCaseInsensitiveContains(query) { return true }
    if sender.localizedCaseInsensitiveContains(query) { return true }
    return false
}

func mailJSON(_ value: MailValue) -> String {
    var output = ""
    writeMail(value, into: &output)
    return output
}

func parseMailJSON(_ text: String) -> MailValue? {
    guard let value = jsonValue(parsing: Data(text.utf8)) else { return nil }
    return mailValue(from: value)
}

private func writeMail(_ value: MailValue, into output: inout String) {
    switch value {
    case .null: output += "null"
    case .bool(let bool): output += bool ? "true" : "false"
    case .int(let int): output += String(int)
    case .double(let double): output += String(double)
    case .string(let string):
        var encoded = "\""
        for scalar in string.unicodeScalars {
            switch scalar.value {
            case 0x22: encoded += "\\\""
            case 0x5C: encoded += "\\\\"
            case 0x0A: encoded += "\\n"
            case 0x0D: encoded += "\\r"
            case 0x09: encoded += "\\t"
            case 0x00..<0x20: encoded += String(format: "\\u%04x", scalar.value)
            default: encoded.unicodeScalars.append(scalar)
            }
        }
        encoded += "\""
        output += encoded
    case .array(let array):
        output += "["
        for (index, item) in array.enumerated() {
            if index > 0 { output += "," }
            writeMail(item, into: &output)
        }
        output += "]"
    case .object(let object):
        output += "{"
        for (index, key) in object.keys.sorted().enumerated() {
            if index > 0 { output += "," }
            writeMail(.string(key), into: &output)
            output += ":"
            writeMail(object[key]!, into: &output)
        }
        output += "}"
    }
}
