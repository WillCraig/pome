import Foundation

public enum NotesValue: Equatable, Sendable {
    case null
    case bool(Bool)
    case int(Int64)
    case double(Double)
    case string(String)
    case array([NotesValue])
    case object([String: NotesValue])

    var object: [String: NotesValue]? { if case .object(let value) = self { return value }; return nil }
    var string: String? { if case .string(let value) = self { return value }; return nil }
    var int: Int64? { if case .int(let value) = self { return value }; return nil }
    var bool: Bool? { if case .bool(let value) = self { return value }; return nil }
    var array: [NotesValue]? { if case .array(let value) = self { return value }; return nil }
    subscript(key: String) -> NotesValue? { object?[key] }
}

public struct NotesScriptFailure: Error, Equatable {
    public enum Kind: Equatable {
        case timedOut
        case failedToStart
        case process(exitCode: Int32, stderr: String)
        case invalidOutput
    }
    public let kind: Kind
    public init(kind: Kind) { self.kind = kind }
}

public protocol NotesScriptRunning: Sendable {
    func run(payload: String, timeout: TimeInterval) throws -> String
}

private let operations: [String: Set<String>] = [
    "notes_list_accounts": [],
    "notes_list_folders": ["account_id", "parent_folder_id"],
    "notes_create_folder": ["account_id", "parent_folder_id", "name"],
    "notes_update_folder": ["folder_id", "name"],
    "notes_delete_folder": ["folder_id"],
    "notes_list_notes": ["account_id", "folder_id", "query", "limit", "offset", "include_body"],
    "notes_get_note": ["note_id"],
    "notes_create_note": ["folder_id", "title", "body_html", "body_text"],
    "notes_update_note": ["note_id", "title", "body_html", "body_text", "expected_modified"],
    "notes_append_note": ["note_id", "body_html", "body_text", "expected_modified"],
    "notes_move_note": ["note_id", "folder_id"],
    "notes_delete_note": ["note_id"],
    "notes_export_note": ["note_id", "format"]
]
private let requiredKeys: [String: Set<String>] = [
    "notes_create_folder": ["account_id", "name"],
    "notes_update_folder": ["folder_id", "name"],
    "notes_delete_folder": ["folder_id"],
    "notes_get_note": ["note_id"],
    "notes_create_note": ["folder_id", "title"],
    "notes_update_note": ["note_id"],
    "notes_append_note": ["note_id"],
    "notes_move_note": ["note_id", "folder_id"],
    "notes_delete_note": ["note_id"],
    "notes_export_note": ["note_id", "format"]
]
private let readOperations: Set<String> = ["notes_list_accounts", "notes_list_folders", "notes_list_notes", "notes_get_note", "notes_export_note"]

public func invokeNotes(operation: String, arguments: [String: NotesValue], runner: any NotesScriptRunning, timeout: TimeInterval = 60) -> NotesValue {
    let request: [String: NotesValue]
    do { request = try validateRequest(operation: operation, arguments: arguments) }
    catch let error as NotesInput { return argumentError(error.description) }
    catch { return argumentError(error.localizedDescription) }
    var backend = request
    backend.removeValue(forKey: "limit")
    backend.removeValue(forKey: "offset")
    let payload = notesJSON(.object(backend))
    if payload.lengthOfBytes(using: .utf8) > 5 * 1024 * 1024 {
        return argumentError("Request exceeds the 5 MiB Notes body limit.")
    }
    let stdout: String
    do { stdout = try runner.run(payload: payload, timeout: timeout) }
    catch let failure as NotesScriptFailure {
        switch failure.kind {
        case .timedOut:
            return uncertain(operation, "TIMEOUT", "Notes did not finish within the timeout.")
        case .failedToStart:
            return error("APP_UNAVAILABLE", "Unable to start osascript.")
        case .process(let code, let stderr):
            let message = stderr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "osascript failed." : stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            if message.contains("(-1743)") {
                return error("AUTOMATION_DENIED", message, ["process_exit_code": .int(Int64(code))])
            }
            return uncertain(operation, "NOTES_ERROR", message, ["process_exit_code": .int(Int64(code))])
        case .invalidOutput:
            return uncertain(operation, "INVALID_RESPONSE", "Notes bridge output was not one JSON object.")
        }
    }
    catch let caught {
        return error("APP_UNAVAILABLE", "Unable to start osascript: \(caught.localizedDescription)")
    }
    guard let parsed = parseNotesJSON(stdout), let response = parsed.object else {
        return uncertain(operation, "INVALID_RESPONSE", "Notes bridge output was not one JSON object.")
    }
    let normalized = normalizeResponse(operation: operation, request: request, response: .object(response))
    if normalized["ok"] == .bool(false), let detail = normalized["error"]?.object, let code = detail["code"]?.string, let message = detail["message"]?.string,
       ["TIMEOUT", "NOTES_ERROR", "INVALID_RESPONSE"].contains(code) {
        var extra = detail
        extra.removeValue(forKey: "code")
        extra.removeValue(forKey: "message")
        return uncertain(operation, code, message, extra)
    }
    return normalized
}

func validateRequest(operation: String, arguments: [String: NotesValue]) throws -> [String: NotesValue] {
    guard operations[operation] != nil else { throw NotesInput("Unknown Notes operation.") }
    let unknown = Set(arguments.keys).subtracting(operations[operation]!)
    if !unknown.isEmpty { throw NotesInput("Unexpected arguments: \(unknown.sorted().joined(separator: ", "))") }
    var request: [String: NotesValue] = ["operation": .string(operation)]
    for (key, value) in arguments {
        if key == "limit" || key == "offset" {
            guard let number = value.int else { throw NotesInput("\(key) must be an integer.") }
            if key == "limit" && !(1...1000).contains(number) { throw NotesInput("limit must be between 1 and 1000.") }
            if key == "offset" && number < 0 { throw NotesInput("offset must be nonnegative.") }
        } else if key == "include_body" {
            guard value.bool != nil else { throw NotesInput("include_body must be a boolean.") }
        } else {
            guard let text = value.string else { throw NotesInput("\(key) must be a string.") }
            if text.contains("\u{0}") { throw NotesInput("\(key) cannot contain NUL characters.") }
            if !["body_html", "body_text", "query"].contains(key) && text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                throw NotesInput("\(key) must be nonempty.")
            }
            if ["title", "name"].contains(key) && (text.contains("\n") || text.contains("\r")) {
                throw NotesInput("\(key) must fit on one line.")
            }
        }
        request[key] = value
    }
    for key in requiredKeys[operation] ?? [] where request[key] == nil {
        throw NotesInput("Missing required argument: \(key)")
    }
    if request["body_html"] != nil && request["body_text"] != nil {
        throw NotesInput("Provide body_html or body_text, not both.")
    }
    if let text = request["body_text"]?.string {
        request["body_html"] = .string(textToHTML(text))
        request.removeValue(forKey: "body_text")
    }
    if operation == "notes_update_note" && request["title"] == nil && request["body_html"] == nil {
        throw NotesInput("Update requires title, body_html, or body_text.")
    }
    if operation == "notes_append_note" && request["body_html"] == nil {
        throw NotesInput("Append requires body_html or body_text.")
    }
    if let modified = request["expected_modified"]?.string {
        request["expected_modified"] = .string(try normalizeExpectedModified(modified))
    }
    if operation == "notes_export_note", let format = request["format"]?.string, format != "html" && format != "text" {
        throw NotesInput("format must be html or text.")
    }
    if operation == "notes_list_notes" {
        if request["limit"] == nil { request["limit"] = .int(100) }
        if request["offset"] == nil { request["offset"] = .int(0) }
        if request["include_body"] == nil { request["include_body"] = .bool(false) }
    }
    return request
}

func normalizeResponse(operation: String, request: [String: NotesValue], response: NotesValue) -> NotesValue {
    guard response["ok"] == .bool(true) else {
        if response["ok"] == .bool(false), let detail = response["error"]?.object, detail["code"]?.string != nil, detail["message"]?.string != nil {
            return response
        }
        return error("INVALID_RESPONSE", "Notes bridge returned a malformed error response.")
    }
    guard var data = response["data"]?.object else { return error("INVALID_RESPONSE", "Notes bridge returned malformed data.") }
    let key = ["notes_list_accounts": "accounts", "notes_list_folders": "folders", "notes_list_notes": "notes"][operation]
    guard let key else { return response }
    guard let entries = data[key]?.array, entries.allSatisfy({ $0["id"]?.string != nil }) else {
        return error("INVALID_RESPONSE", "Notes bridge returned malformed \(key).")
    }
    var unique: [String: NotesValue] = [:]
    for entry in entries { unique[entry["id"]!.string!] = entry }
    var values = Array(unique.values)
    if key == "notes" {
        values.sort { lhs, rhs in
            let left = lhs["created"]?.string ?? ""
            let right = rhs["created"]?.string ?? ""
            if left != right { return left < right }
            return lhs["id"]!.string! < rhs["id"]!.string!
        }
        let offset = Int(request["offset"]?.int ?? 0)
        let limit = Int(request["limit"]?.int ?? 100)
        let page = Array(values.dropFirst(min(offset, values.count)).prefix(limit))
        let next = offset + page.count
        data = [
            "notes": .array(page),
            "total": .int(Int64(values.count)),
            "offset": .int(Int64(offset)),
            "limit": .int(Int64(limit)),
            "has_more": .bool(next < values.count),
            "next_offset": next < values.count ? .int(Int64(next)) : .null,
            "sort": .string("created_ascending_then_id")
        ]
    } else {
        values.sort { lhs, rhs in
            let left = (lhs["name"]?.string ?? "").lowercased()
            let right = (rhs["name"]?.string ?? "").lowercased()
            if left != right { return left < right }
            return lhs["id"]!.string! < rhs["id"]!.string!
        }
        data[key] = .array(values)
        data["total"] = .int(Int64(values.count))
    }
    return .object(["ok": .bool(true), "data": .object(data)])
}

private func textToHTML(_ value: String) -> String {
    value.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").split(separator: "\n", omittingEmptySubsequences: false).map { line in
        let escaped = htmlEscape(String(line))
        return "<div>" + (escaped.isEmpty ? "<br>" : escaped) + "</div>"
    }.joined(separator: "\n")
}

private func htmlEscape(_ value: String) -> String {
    value.replacingOccurrences(of: "&", with: "&amp;")
        .replacingOccurrences(of: "<", with: "&lt;")
        .replacingOccurrences(of: ">", with: "&gt;")
        .replacingOccurrences(of: "\"", with: "&quot;")
        .replacingOccurrences(of: "'", with: "&#x27;")
        .replacingOccurrences(of: "\t", with: "&#9;")
}

private func normalizeExpectedModified(_ value: String) throws -> String {
    // Foundation's ISO parser rolls invalid civil dates forward and accepts trailing junk.
    guard acceptableExpectedModified(value) else {
        throw NotesInput("expected_modified must be an ISO-8601 timestamp with a timezone.")
    }
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime]
    guard let date = formatter.date(from: value) else {
        throw NotesInput("expected_modified must be an ISO-8601 timestamp with a timezone.")
    }
    formatter.timeZone = TimeZone(secondsFromGMT: 0)
    formatter.formatOptions = [.withInternetDateTime, .withColonSeparatorInTimeZone]
    let rendered = formatter.string(from: date)
    if rendered.hasSuffix("Z") { return String(rendered.prefix(19)) + "Z" }
    return rendered
}

private func acceptableExpectedModified(_ value: String) -> Bool {
    guard value.range(of: #"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(Z|[+-]\d{2}:\d{2})$"#, options: .regularExpression) != nil else { return false }
    let clock = value.dropFirst(11).prefix(8).split(separator: ":").compactMap { Int($0) }
    guard clock.count == 3, (0...23).contains(clock[0]), (0...59).contains(clock[1]), (0...59).contains(clock[2]) else { return false }
    if !value.hasSuffix("Z") {
        let offset = value.suffix(6).dropFirst().split(separator: ":").compactMap { Int($0) }
        guard offset.count == 2, (0...23).contains(offset[0]), (0...59).contains(offset[1]) else { return false }
    }
    return gregorianDay(String(value.prefix(10)))
}

private func gregorianDay(_ text: String) -> Bool {
    let parts = text.split(separator: "-").compactMap { Int($0) }
    guard parts.count == 3, (1...9999).contains(parts[0]), (1...12).contains(parts[1]), (1...31).contains(parts[2]) else { return false }
    let zone = TimeZone(secondsFromGMT: 0)!
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = zone
    let components = DateComponents(calendar: calendar, timeZone: zone, year: parts[0], month: parts[1], day: parts[2])
    guard let date = calendar.date(from: components) else { return false }
    let formatter = DateFormatter()
    formatter.calendar = Calendar(identifier: .gregorian)
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = zone
    formatter.dateFormat = "yyyy-MM-dd"
    return formatter.string(from: date) == text
}

private func uncertain(_ operation: String, _ code: String, _ message: String, _ extra: [String: NotesValue] = [:]) -> NotesValue {
    if !readOperations.contains(operation) {
        var details = extra
        details["cause_code"] = .string(code)
        return error("outcome_unknown", message + " A mutation may have completed; inspect the exact object before retrying.", details)
    }
    return error(code, message, extra)
}

private func error(_ code: String, _ message: String, _ extra: [String: NotesValue] = [:]) -> NotesValue {
    var fields: [String: NotesValue] = ["code": .string(code), "message": .string(message)]
    for (key, value) in extra { fields[key] = value }
    return .object(["ok": .bool(false), "error": .object(fields)])
}

private func argumentError(_ message: String) -> NotesValue { error("INVALID_ARGUMENT", message) }

private struct NotesInput: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

func notesJSON(_ value: NotesValue) -> String {
    var output = ""
    writeNotes(value, into: &output)
    return output
}

func parseNotesJSON(_ text: String) -> NotesValue? {
    guard let data = text.data(using: .utf8), let any = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else { return nil }
    return notesValue(any)
}

private func writeNotes(_ value: NotesValue, into output: inout String) {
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
            writeNotes(item, into: &output)
        }
        output += "]"
    case .object(let object):
        output += "{"
        for (index, key) in object.keys.sorted().enumerated() {
            if index > 0 { output += "," }
            writeNotes(.string(key), into: &output)
            output += ":"
            writeNotes(object[key]!, into: &output)
        }
        output += "}"
    }
}

private func notesValue(_ any: Any) -> NotesValue? {
    if any is NSNull { return .null }
    if let number = any as? NSNumber {
        if CFGetTypeID(number) == CFBooleanGetTypeID() { return .bool(number.boolValue) }
        let type = CFNumberGetType(number)
        if type == .floatType || type == .doubleType || type == .cgFloatType { return .double(number.doubleValue) }
        return .int(number.int64Value)
    }
    if let string = any as? String { return .string(string) }
    if let array = any as? [Any] {
        var values: [NotesValue] = []
        for item in array {
            guard let value = notesValue(item) else { return nil }
            values.append(value)
        }
        return .array(values)
    }
    if let object = any as? [String: Any] {
        var values: [String: NotesValue] = [:]
        for (key, item) in object {
            guard let value = notesValue(item) else { return nil }
            values[key] = value
        }
        return .object(values)
    }
    return nil
}
