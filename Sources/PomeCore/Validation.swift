import Foundation

func validate(_ value: JSONValue, schema: JSONValue, path: String = "arguments") throws {
    guard let schema = schema.object else { throw ToolError(code: "invalid_argument", message: "\(path) has an invalid schema.") }
    let declared = schema["type"]
    let types: [String]
    switch declared {
    case .string(let type): types = [type]
    case .array(let values): types = values.compactMap { if case .string(let type) = $0 { return type }; return nil }
    default: types = []
    }
    let actual = jsonType(value)
    if !types.contains(actual) && !(actual == "integer" && types.contains("number")) {
        throw ToolError(code: "invalid_argument", message: "\(path) must be \(types.joined(separator: " or ")).")
    }
    if case .array(let options) = schema["enum"], !options.contains(value) {
        throw ToolError(code: "invalid_argument", message: "\(path) must be one of \(options).")
    }
    switch value {
    case .int(let int):
        try checkNumber(Double(int), schema: schema, path: path)
    case .double(let double):
        if !double.isFinite { throw ToolError(code: "invalid_argument", message: "\(path) must be finite.") }
        try checkNumber(double, schema: schema, path: path)
    case .string(let string):
        if let bound = integerValue(schema["minLength"]), string.count < bound {
            throw ToolError(code: "invalid_argument", message: "\(path) violates minLength=\(bound).")
        }
        if let bound = integerValue(schema["maxLength"]), string.count > bound {
            throw ToolError(code: "invalid_argument", message: "\(path) violates maxLength=\(bound).")
        }
        if let bound = integerValue(schema["minLength"]), bound > 0, string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw ToolError(code: "invalid_argument", message: "\(path) cannot be blank.")
        }
    case .object:
        let fields = value.object ?? [:]
        let properties = schema["properties"]?.object ?? [:]
        let requiredKeys: [String] = schema["required"]?.array?.compactMap { item in
            if case .string(let key) = item { return key }
            return nil
        } ?? []
        let missing = requiredKeys.filter { fields[$0] == nil }.sorted()
        if !missing.isEmpty {
            throw ToolError(code: "invalid_argument", message: "\(path) missing: \(missing.joined(separator: ", ")).")
        }
        if schema["additionalProperties"] == .bool(false) {
            let unknown = fields.keys.filter { properties[$0] == nil }.sorted()
            if !unknown.isEmpty {
                throw ToolError(code: "invalid_argument", message: "\(path) has unsupported fields: \(unknown.joined(separator: ", ")).")
            }
        }
        for (key, item) in fields where properties[key] != nil {
            try validate(item, schema: properties[key]!, path: "\(path).\(key)")
        }
    case .array(let array):
        let minimum = integerValue(schema["minItems"]) ?? 0
        let maximum = integerValue(schema["maxItems"]) ?? 1_000_000
        if array.count < minimum || array.count > maximum {
            throw ToolError(code: "invalid_argument", message: "\(path) has an invalid number of items.")
        }
        if let itemSchema = schema["items"] {
            for (index, item) in array.enumerated() {
                try validate(item, schema: itemSchema, path: "\(path)[\(index)]")
            }
        }
    default:
        break
    }
}

func validateRequestID(_ requestID: String) throws {
    guard !requestID.utf8.contains(0) else {
        throw ToolError(code: "invalid_argument", message: "request_id cannot contain an embedded NUL character.")
    }
}

func semanticValidation(name: String, arguments: [String: JSONValue]) throws {
    if case .string(let requestID) = arguments["request_id"] {
        try validateRequestID(requestID)
    }
    if arguments["body_text"] != nil && arguments["body_html"] != nil {
        throw ToolError(code: "invalid_argument", message: "Provide body_text or body_html, not both.")
    }
    if name == "notes_append_note" && arguments["body_text"] == nil && arguments["body_html"] == nil {
        throw ToolError(code: "invalid_argument", message: "Append requires body_text or body_html.")
    }
    if name == "contacts_create_contact" {
        let identified = ["given_name", "family_name", "organization"].contains { key in
            if case .string(let value) = arguments[key] { return !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            return false
        }
        if !identified {
            throw ToolError(code: "invalid_argument", message: "Create requires given_name, family_name, or organization.")
        }
    }
    if name == "mail_create_draft" || name == "mail_send_message" {
        try validateMailCompose(name: name, arguments: arguments)
    }
    if name.contains("_update_") {
        var selectors: Set<String> = ["event_id", "occurrence_start", "span", "reminder_id", "note_id", "folder_id", "calendar_id", "list_id", "contact_id", "dry_run", "request_id", "expected_modified"]
        if name == "calendar_update_event" { selectors.remove("calendar_id") }
        else if name == "reminders_update_reminder" { selectors.remove("list_id") }
        if arguments.keys.allSatisfy({ selectors.contains($0) }) {
            throw ToolError(code: "invalid_argument", message: "Update requires at least one field to change.")
        }
    }
    guard case .object(let recurrence) = arguments["recurrence"] else { return }
    if recurrence["count"] != nil && recurrence["until"] != nil {
        throw ToolError(code: "invalid_argument", message: "Recurrence count and until are mutually exclusive.")
    }
    if recurrence["weekdays"] != nil && recurrence["weekday_ordinals"] != nil {
        throw ToolError(code: "invalid_argument", message: "Use weekdays or weekday_ordinals, not both.")
    }
    let frequency = recurrence["frequency"]?.string ?? ""
    if frequency == "daily" && recurrence["weekdays"] != nil {
        throw ToolError(code: "invalid_argument", message: "Daily recurrence does not support weekdays.")
    }
    if let ordinals = recurrence["weekday_ordinals"]?.array {
        if frequency != "monthly" && frequency != "yearly" {
            throw ToolError(code: "invalid_argument", message: "Ordinal weekdays require monthly or yearly frequency.")
        }
        let bound = frequency == "monthly" ? 5 : 53
        for day in ordinals {
            let week = day["week_number"]?.int ?? 0
            if week == 0 || abs(week) > bound {
                throw ToolError(code: "invalid_argument", message: "Ordinal week_number must be nonzero within +/-\(bound) for \(frequency).")
            }
        }
    }
    for key in ["weekdays", "days_of_month", "months_of_year", "weeks_of_year", "days_of_year", "set_positions"] {
        guard let values = recurrence[key]?.array else { continue }
        let numbers = values.compactMap(\.int)
        if numbers.contains(0) || Set(numbers).count != numbers.count || numbers.count != values.count {
            throw ToolError(code: "invalid_argument", message: "recurrence.\(key) cannot contain zero or duplicates.")
        }
    }
    if recurrence["days_of_month"] != nil && frequency != "monthly" {
        throw ToolError(code: "invalid_argument", message: "days_of_month requires monthly frequency.")
    }
    if (recurrence["months_of_year"] != nil || recurrence["weeks_of_year"] != nil || recurrence["days_of_year"] != nil) && frequency != "yearly" {
        throw ToolError(code: "invalid_argument", message: "Year selectors require yearly frequency.")
    }
    let selectors = ["weekdays", "weekday_ordinals", "days_of_month", "months_of_year", "weeks_of_year", "days_of_year"]
    if recurrence["set_positions"] != nil && selectors.allSatisfy({ recurrence[$0] == nil }) {
        throw ToolError(code: "invalid_argument", message: "set_positions requires another recurrence selector.")
    }
}

private let mailAddressPattern = #"^[^\s@<>",]+@[^\s@<>",]+\.[^\s@<>",]+$"#

private func validateMailCompose(name: String, arguments: [String: JSONValue]) throws {
    func trimmed(_ key: String) -> String? {
        guard let value = arguments[key]?.string else { return nil }
        return value.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    if let subject = arguments["subject"]?.string {
        if subject.utf8.contains(0) || subject.contains("\n") || subject.contains("\r") {
            throw ToolError(code: "invalid_argument", message: "subject must fit on one line.")
        }
        if subject.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw ToolError(code: "invalid_argument", message: "subject must be nonempty.")
        }
    }
    if let body = arguments["body"]?.string {
        if body.utf8.contains(0) {
            throw ToolError(code: "invalid_argument", message: "body cannot contain NUL characters.")
        }
        if body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw ToolError(code: "invalid_argument", message: "body must be nonempty.")
        }
    }
    if (trimmed("subject") ?? "").isEmpty && (trimmed("body") ?? "").isEmpty {
        throw ToolError(code: "invalid_argument", message: "subject or body is required.")
    }
    for key in ["to", "cc", "bcc"] {
        for entry in arguments[key]?.array ?? [] {
            guard let value = entry.string else {
                throw ToolError(code: "invalid_argument", message: "\(key) entries must be text.")
            }
            try checkMailAddress(value, key)
        }
    }
    if let from = trimmed("from") {
        try checkMailAddress(from, "from")
    }
    if name == "mail_send_message", (arguments["to"]?.array ?? []).isEmpty {
        throw ToolError(code: "invalid_argument", message: "Sending mail requires at least one to address.")
    }
}

private func checkMailAddress(_ value: String, _ key: String) throws {
    if value.utf8.contains(0) || value.contains("\n") || value.contains("\r") {
        throw ToolError(code: "invalid_argument", message: "\(key) cannot contain control characters.")
    }
    guard value.range(of: mailAddressPattern, options: .regularExpression) != nil else {
        throw ToolError(code: "invalid_argument", message: "\(key) must be an email address.")
    }
}

private func jsonType(_ value: JSONValue) -> String {
    switch value {
    case .null: return "null"
    case .bool: return "boolean"
    case .int: return "integer"
    case .double: return "number"
    case .string: return "string"
    case .array: return "array"
    case .object: return "object"
    }
}

private func checkNumber(_ value: Double, schema: [String: JSONValue], path: String) throws {
    if let bound = numberValue(schema["minimum"]), value < bound {
        throw ToolError(code: "invalid_argument", message: "\(path) violates minimum=\(formatBound(bound)).")
    }
    if let bound = numberValue(schema["maximum"]), value > bound {
        throw ToolError(code: "invalid_argument", message: "\(path) violates maximum=\(formatBound(bound)).")
    }
}

private func formatBound(_ value: Double) -> String {
    if value.rounded() == value, abs(value) < 1e15 { return String(Int64(value)) }
    return String(value)
}

private func integerValue(_ value: JSONValue?) -> Int? {
    guard let value else { return nil }
    switch value {
    case .int(let int): return Int(exactly: int)
    case .double(let double): return Int(exactly: double)
    default: return nil
    }
}

private func numberValue(_ value: JSONValue?) -> Double? {
    switch value {
    case .int(let int): return Double(int)
    case .double(let double): return double
    default: return nil
    }
}

private extension JSONValue {
    var string: String? { if case .string(let value) = self { return value }; return nil }
    var int: Int? { if case .int(let value) = self { return Int(exactly: value) }; return nil }
    var array: [JSONValue]? { if case .array(let value) = self { return value }; return nil }
}
