import Foundation

struct ToolDefinition {
    var name: String
    var description: String
    var schema: JSONValue
    var access: String
    var backend: String
}

func string(_ description: String = "", nullable: Bool = false, enum values: [String]? = nil, minLength: Int? = nil, maxLength: Int? = nil, default defaultValue: String? = nil) -> JSONValue {
    var fields: [String: JSONValue] = ["type": nullable ? .array([.string("string"), .string("null")]) : .string("string"), "description": .string(description)]
    if let values { fields["enum"] = .array(values.map(JSONValue.string)) }
    if let minLength { fields["minLength"] = .int(Int64(minLength)) }
    if let maxLength { fields["maxLength"] = .int(Int64(maxLength)) }
    if let defaultValue { fields["default"] = .string(defaultValue) }
    return .object(fields)
}

func integer(minimum: Int64 = 0, maximum: Int64? = nil, default defaultValue: Int64? = nil) -> JSONValue {
    var fields: [String: JSONValue] = ["type": .string("integer"), "minimum": .int(minimum)]
    if let maximum { fields["maximum"] = .int(maximum) }
    if let defaultValue { fields["default"] = .int(defaultValue) }
    return .object(fields)
}

func number(_ description: String, minimum: Int64, maximum: Int64) -> JSONValue {
    .object([
        "type": .string("number"),
        "description": .string(description),
        "minimum": .int(minimum),
        "maximum": .int(maximum)
    ])
}

func obj(_ properties: [String: JSONValue], required: [String] = []) -> JSONValue {
    .object([
        "type": .string("object"),
        "properties": .object(properties),
        "required": .array(required.map(JSONValue.string)),
        "additionalProperties": .bool(false)
    ])
}

private let boolSchema = JSONValue.object(["type": .string("boolean")])
private let idSchema = string("Exact identifier returned by a discovery or get tool.", minLength: 1)
private let titleSchema = string("Nonempty title.", minLength: 1, maxLength: 10000)
private let dateSchema = string("YYYY-MM-DD for all-day items, otherwise ISO 8601 with an explicit UTC offset or Z.")
private let timestampSchema = string("ISO 8601 timestamp with seconds and an explicit offset or Z, e.g. 2026-10-03T14:00:00-04:00.")
private let zoneSchema = string("IANA time zone, e.g. America/New_York. Defaults to the Mac's current zone.")
private let pageFields: [String: JSONValue] = [
    "limit": integer(minimum: 1, maximum: 500, default: 100),
    "offset": integer(minimum: 0, maximum: 1_000_000, default: 0)
]
private let alarmsSchema = JSONValue.object([
    "type": .array([.string("array"), .string("null")]),
    "maxItems": .int(10),
    "items": obj(["minutes_before": .object(["type": .string("number"), "minimum": .int(-525600), "maximum": .int(525600)])], required: ["minutes_before"]),
    "description": .string("Relative alarms: positive before, negative after. null or [] clears on update. Reminders need a due or start date.")
])

private func selector(_ bound: Int64, _ description: String) -> JSONValue {
    .object([
        "type": .string("array"),
        "minItems": .int(1),
        "maxItems": .int(bound * 2),
        "items": integer(minimum: -bound, maximum: bound),
        "description": .string(description + " Zero and duplicate values are invalid.")
    ])
}

private let recurrenceSchema: JSONValue = {
    var schema = obj([
        "frequency": string(enum: ["daily", "weekly", "monthly", "yearly"]),
        "interval": integer(minimum: 1, maximum: 999, default: 1),
        "count": integer(minimum: 1, maximum: 10000),
        "until": timestampSchema,
        "weekdays": .object([
            "type": .string("array"),
            "items": integer(minimum: 1, maximum: 7),
            "minItems": .int(1),
            "maxItems": .int(7),
            "description": .string("Sunday=1 through Saturday=7. Unsupported with daily frequency or weekday_ordinals.")
        ]),
        "weekday_ordinals": .object([
            "type": .string("array"),
            "minItems": .int(1),
            "maxItems": .int(14),
            "items": obj(["day": integer(minimum: 1, maximum: 7), "week_number": integer(minimum: -53, maximum: 53)], required: ["day", "week_number"]),
            "description": .string("Monthly/yearly ordinal weekdays. Sunday=1; -1 means last. Monthly week_number magnitude <=5, yearly <=53; zero invalid. Mutually exclusive with weekdays.")
        ]),
        "days_of_month": selector(31, "Monthly only: 1..31 or -1..-31 from month's end."),
        "months_of_year": .object([
            "type": .string("array"),
            "minItems": .int(1),
            "maxItems": .int(12),
            "items": integer(minimum: 1, maximum: 12),
            "description": .string("Yearly only: January=1 through December=12, distinct values.")
        ]),
        "weeks_of_year": selector(53, "Yearly only: 1..53 or negative from year's end."),
        "days_of_year": selector(366, "Yearly only: 1..366 or negative from year's end."),
        "set_positions": selector(366, "Positions in the expanded recurrence set; requires another weekday/month/day/week selector.")
    ], required: ["frequency"]).object!
    schema["type"] = .array([.string("object"), .string("null")])
    schema["description"] = .string("One recurrence rule; count and until are mutually exclusive. null clears on update.")
    return .object(schema)
}()

private let mutationFields: [String: JSONValue] = [
    "dry_run": .object(["type": .string("boolean"), "default": .bool(false), "description": .string("Validate arguments and policy without accessing or changing app data. This is a request preview, not a live feasibility check.")]),
    "request_id": string("Optional unique request key. Reuse only for an identical retry; persisted results prevent duplicate changes.", minLength: 1, maxLength: 200)
]

private var catalog: [String: ToolDefinition] = [:]

private func add(_ name: String, _ description: String, _ properties: [String: JSONValue] = [:], required: [String] = [], access: String = "read", backend: String = "eventkit") {
    var fields = properties
    if access == "write" || access == "delete" || access == "send" {
        for (key, value) in mutationFields { fields[key] = value }
    }
    catalog[name] = ToolDefinition(name: name, description: description, schema: obj(fields, required: required), access: access, backend: backend)
}

func loadCatalog() -> [String: ToolDefinition] {
    if !catalog.isEmpty { return catalog }
    add("pome_health", "Inspect local setup, safety mode, and native permission status without prompting or reading personal data.", backend: "local")
    add("pome_request_access", "Explicitly request macOS Calendar, Reminders, or Contacts permission. Calendar and Reminders are each requested in their own helper process and Contacts in-process; granted access is skipped and saved status is verified. all means Calendar and Reminders only; request contacts separately. May display separate system prompts; call only during user-authorized setup.", ["domain": string(enum: ["calendar", "reminders", "contacts", "all"])], required: ["domain"], access: "permission")
    add("calendar_sources", "Discover account/source IDs for calendars or reminder lists.", ["domain": string(enum: ["calendar", "reminders", "all"], default: "calendar")])
    add("calendar_list_calendars", "Discover calendars, their source/account, and write capabilities.")
    for (prefix, entity, key) in [("calendar", "calendar", "calendar_id"), ("reminders", "list", "list_id")] {
        add("\(prefix)_create_\(entity)", "Create a \(entity) in an explicit account/source.", ["title": titleSchema, "source_id": idSchema, "color_hex": string("#RRGGBB color.")], required: ["title", "source_id"], access: "write")
        add("\(prefix)_update_\(entity)", "Rename or recolor a \(entity) by exact ID.", [key: idSchema, "title": titleSchema, "color_hex": string("#RRGGBB color.")], required: [key], access: "write")
        add("\(prefix)_delete_\(entity)", "Delete a \(entity) and its contents. Requires full mode and explicit user intent.", [key: idSchema], required: [key], access: "delete")
    }
    let range: [String: JSONValue] = [
        "start": timestampSchema,
        "end": timestampSchema,
        "calendar_ids": .object(["type": .string("array"), "items": idSchema, "minItems": .int(1), "maxItems": .int(100)])
    ]
    add("calendar_list_events", "List/search event occurrences in a bounded window (maximum 366 days). Page through all results before claiming completeness.", merge(range, pageFields, ["query": string()]), required: ["start", "end"])
    let eventID: [String: JSONValue] = [
        "event_id": idSchema,
        "occurrence_start": timestampSchema.replacingDescription("For a recurring series, pass the exact occurrence_start returned by list_events (always a timestamp).")
    ]
    add("calendar_get_event", "Read an event; use occurrence_start to select a recurring occurrence.", eventID, required: ["event_id"])
    let eventFields = merge([
        "calendar_id": idSchema, "title": titleSchema, "start": dateSchema, "end": dateSchema, "all_day": boolSchema,
        "time_zone": zoneSchema, "availability": string(enum: ["busy", "free", "tentative", "unavailable"]),
        "notes": string(nullable: true), "location": string(nullable: true), "url": string(nullable: true),
        "alarms": alarmsSchema, "recurrence": recurrenceSchema
    ])
    add("calendar_create_event", "Create an event. All-day end is exclusive; timed dates require offsets. Does not send invitations.", eventFields, required: ["calendar_id", "title", "start", "end"], access: "write")
    add("calendar_update_event", "Patch an event. Omitted fields stay unchanged; null clears nullable fields. Recurring changes require a precise occurrence and scope. Invited events cannot be changed through this bridge.", merge(eventID, eventFields, ["span": string(enum: ["this", "future"], default: "this")]), required: ["event_id"], access: "write")
    add("calendar_delete_event", "Delete an event occurrence, or it and future occurrences when span=future. Requires full mode. Invited events cannot be deleted through this bridge.", merge(eventID, ["span": string(enum: ["this", "future"], default: "this")]), required: ["event_id"], access: "delete")
    add("calendar_availability", "Merge busy intervals and report free gaps from selected local calendars. Availability ignores free/cancelled events and is not an invitee availability service.", merge(range, ["minimum_minutes": integer(minimum: 1, maximum: 10080, default: 30)]), required: ["start", "end"])

    add("reminders_list_lists", "Discover reminder lists, accounts/sources, and write capabilities.")
    add("reminders_list_reminders", "Search/filter reminders, optionally including completed tasks. Date bounds compare due dates; undated tasks are excluded only when a date filter is used.", merge(["list_id": idSchema, "include_completed": boolSchema, "query": string(), "due_before": dateSchema, "due_after": dateSchema], pageFields))
    add("reminders_get_reminder", "Read a reminder by exact ID.", ["reminder_id": idSchema], required: ["reminder_id"])
    var due = dateSchema.object!
    due["type"] = .array([.string("string"), .string("null")])
    let dueSchema = JSONValue.object(due)
    let reminderFields = merge([
        "list_id": idSchema, "title": titleSchema, "notes": string(nullable: true),
        "priority": integer(minimum: 0, maximum: 9, default: 0),
        "due_date": dueSchema, "due_all_day": boolSchema, "time_zone": zoneSchema, "start_date": dueSchema,
        "url": string(nullable: true), "alarms": alarmsSchema, "recurrence": recurrenceSchema
    ])
    add("reminders_create_reminder", "Create a task in an explicit list. Date-only due dates remain all-day and do not imply an alert. EventKit does not expose Reminders subtasks/tags.", reminderFields, required: ["list_id", "title"], access: "write")
    add("reminders_update_reminder", "Patch task details, dates, priority, list, completion, alarms, or recurrence. Omitted fields stay unchanged; null clears nullable fields.", merge(["reminder_id": idSchema], reminderFields, ["completed": boolSchema]), required: ["reminder_id"], access: "write")
    add("reminders_complete_reminder", "Complete or reopen a reminder. Completion of a recurring task may create its next occurrence in Reminders.", ["reminder_id": idSchema, "completed": boolSchema.withDefault(.bool(true))], required: ["reminder_id"], access: "write")
    add("reminders_delete_reminder", "Delete a reminder by exact ID. Requires full mode.", ["reminder_id": idSchema], required: ["reminder_id"], access: "delete")

    add("notes_list_accounts", "Discover Notes account IDs and names.", backend: "notes")
    add("notes_list_folders", "List Notes folders, optionally by account or parent.", ["account_id": idSchema, "parent_folder_id": idSchema], backend: "notes")
    add("notes_create_folder", "Create a Notes folder in an explicit account, optionally nested.", ["account_id": idSchema, "parent_folder_id": idSchema, "name": titleSchema], required: ["account_id", "name"], access: "write", backend: "notes")
    add("notes_update_folder", "Rename a Notes folder.", ["folder_id": idSchema, "name": titleSchema], required: ["folder_id", "name"], access: "write", backend: "notes")
    add("notes_delete_folder", "Delete a Notes folder and its contents. Requires full mode and explicit user intent.", ["folder_id": idSchema], required: ["folder_id"], access: "delete", backend: "notes")
    add("notes_list_notes", "Search/list note metadata. Bodies are included only when requested; search may read plaintext. Locked notes may not expose content.", merge(["account_id": idSchema, "folder_id": idSchema, "query": string(), "include_body": boolSchema], pageFields), backend: "notes")
    add("notes_get_note", "Fetch a note's available content, dates, folder, lock state, and attachment metadata.", ["note_id": idSchema], required: ["note_id"], backend: "notes")
    let body: [String: JSONValue] = [
        "body_html": string("Notes HTML; provide either body_html or body_text."),
        "body_text": string("Plain text escaped into Notes HTML. A line that is `[ ] item` or `[x] item`, or a Markdown task line, is a checklist placeholder. A GitHub-style pipe table is a table placeholder.")
    ]
    add("notes_create_note", "Create a note in an explicit folder. The body is AppleScript HTML. Checklist lines are stored as [ ] / [x] placeholders, then converted by the optional Pome Notes Checklists shortcut when it is installed. A pipe table is stored as text and converted by the optional Pome Notes Tables shortcut when that shortcut is installed. HTML table elements are still rejected.", merge(["folder_id": idSchema, "title": titleSchema], body), required: ["folder_id", "title"], access: "write", backend: "notes")
    let expected = string("Exact modified value returned by get_note. Reject if the note changed since that read.")
    add("notes_update_note", "Rename or replace plain/basic note content, guarded by an optional modified timestamp. Checklist lines are [ ] / [x] placeholders and are converted only when the Pome shortcut is installed. A pipe table is a placeholder converted only when Pome Notes Tables is installed. Body edits reject attachments, HTML table elements, and unknown markup. Title-only updates use the name property.", merge(["note_id": idSchema, "title": titleSchema], body, ["expected_modified": expected]), required: ["note_id"], access: "write", backend: "notes")
    add("notes_append_note", "Append text/basic HTML to a plain/basic note. Checklist lines are [ ] / [x] placeholders and are converted only when the Pome shortcut is installed. A pipe table is a placeholder converted only when Pome Notes Tables is installed. Body edits reject protected notes, attachments, HTML table elements, and unknown markup.", merge(["note_id": idSchema], body, ["expected_modified": expected]), required: ["note_id"], access: "write", backend: "notes")
    add("notes_move_note", "Move an existing note to an exact folder ID within its account.", ["note_id": idSchema, "folder_id": idSchema], required: ["note_id", "folder_id"], access: "write", backend: "notes")
    add("notes_delete_note", "Delete a note by exact ID (Notes may retain it in Recently Deleted). Requires full mode.", ["note_id": idSchema], required: ["note_id"], access: "delete", backend: "notes")
    add("notes_export_note", "Return note content as HTML or text; no files are written. Attachment binaries and PDF rendering are not supported.", ["note_id": idSchema, "format": string(enum: ["html", "text"])], required: ["note_id", "format"], backend: "notes")

    let latitude = number("Decimal degrees from -90 to 90.", minimum: -90, maximum: 90)
    let longitude = number("Decimal degrees from -180 to 180.", minimum: -180, maximum: 180)
    let region = obj([
        "latitude": latitude,
        "longitude": longitude,
        "latitude_delta": number("North-south span in degrees. Greater than 0 and at most 180.", minimum: 0, maximum: 180),
        "longitude_delta": number("East-west span in degrees. Greater than 0 and at most 360.", minimum: 0, maximum: 360)
    ], required: ["latitude", "longitude", "latitude_delta", "longitude_delta"])
    add("maps_search_places", "Look up places by name or address through Apple Maps. Pass region when the area is known. This does not read the Mac's location or save a place.", [
        "query": string("Place name or address.", minLength: 1, maxLength: 300),
        "region": region,
        "limit": integer(minimum: 1, maximum: 10, default: 5)
    ], required: ["query"], backend: "mapkit")
    add("maps_directions", "Written directions, or a transit travel time, between two coordinates from maps_search_places. Transit returns travel time only. This does not start turn-by-turn navigation or read the Mac's location.", [
        "origin_latitude": latitude,
        "origin_longitude": longitude,
        "destination_latitude": latitude,
        "destination_longitude": longitude,
        "transport": string("automobile, walking, cycling, or transit.", enum: ["automobile", "walking", "cycling", "transit"], default: "automobile"),
        "departure": timestampSchema,
        "arrival": timestampSchema
    ], required: ["origin_latitude", "origin_longitude", "destination_latitude", "destination_longitude"], backend: "mapkit")

    func labeledValues(_ description: String, maxItems: Int64, valueMaxLength: Int) -> JSONValue {
        .object([
            "type": .array([.string("array"), .string("null")]),
            "maxItems": .int(maxItems),
            "items": obj(["label": string(maxLength: 100), "value": string(minLength: 1, maxLength: valueMaxLength)], required: ["value"]),
            "description": .string(description + " null or [] clears on update.")
        ])
    }
    let contactFields: [String: JSONValue] = [
        "given_name": string("Given (first) name. null clears on update.", nullable: true, maxLength: 1000),
        "family_name": string("Family (last) name. null clears on update.", nullable: true, maxLength: 1000),
        "middle_name": string(nullable: true, maxLength: 1000),
        "name_prefix": string(nullable: true, maxLength: 200),
        "name_suffix": string(nullable: true, maxLength: 200),
        "nickname": string(nullable: true, maxLength: 1000),
        "organization": string(nullable: true, maxLength: 1000),
        "job_title": string(nullable: true, maxLength: 1000),
        "department": string(nullable: true, maxLength: 1000),
        "contact_type": string(enum: ["person", "organization"]),
        "birthday": string("YYYY-MM-DD, or --MM-DD when the year is unknown. null clears on update.", nullable: true, maxLength: 20),
        "emails": labeledValues("Email addresses with an optional label such as home or work.", maxItems: 20, valueMaxLength: 500),
        "phone_numbers": labeledValues("Phone numbers with an optional label such as mobile, home, or work.", maxItems: 20, valueMaxLength: 100),
        "postal_addresses": .object([
            "type": .array([.string("array"), .string("null")]),
            "maxItems": .int(10),
            "items": obj([
                "label": string(maxLength: 100),
                "street": string(maxLength: 1000),
                "city": string(maxLength: 1000),
                "state": string(maxLength: 1000),
                "postal_code": string(maxLength: 1000),
                "country": string(maxLength: 1000)
            ]),
            "description": .string("Postal addresses; each needs a street, city, state, postal_code, or country. null or [] clears on update.")
        ]),
        "urls": labeledValues("URLs with an optional label.", maxItems: 20, valueMaxLength: 2000)
    ]
    add("contacts_list_contacts", "List or search contacts in one bounded page. Results are always capped: limit is at most 100 and has_more says whether to page with offset. query matches contact names, or name/organization fields when group_id also filters the page. Returns no contact notes, photos, relations, or social profiles.", [
        "query": string("Name search text.", maxLength: 200),
        "group_id": idSchema,
        "limit": integer(minimum: 1, maximum: 100, default: 50),
        "offset": integer(minimum: 0, maximum: 100000, default: 0)
    ], backend: "contacts")
    add("contacts_get_contact", "Read one contact by exact ID from contacts_list_contacts.", ["contact_id": idSchema], required: ["contact_id"], backend: "contacts")
    add("contacts_list_groups", "Discover contact group IDs and names for use as a contacts_list_contacts filter. Group membership and group edits are not supported here.", backend: "contacts")
    add("contacts_list_containers", "List Contacts containers. Each entry has container_id, name, and type: local, exchange, carddav, or unassigned. Pass container_id to contacts_create_contact. Does not read contact notes, photos, or group membership.", backend: "contacts")
    add("contacts_create_contact", "Create a contact. Requires given_name, family_name, or organization. Omit container_id to save in the default Contacts container. Pass a container_id from contacts_list_containers to choose one; a missing id is not_found before the save. Contact notes and photos are not supported.", merge(contactFields, ["container_id": idSchema]), access: "write", backend: "contacts")
    add("contacts_update_contact", "Patch a contact by exact ID. Omitted fields stay unchanged; null clears a nullable field and null or [] clears a list field. Contact notes and photos are not supported.", merge(["contact_id": idSchema], contactFields), required: ["contact_id"], access: "write", backend: "contacts")
    add("contacts_delete_contact", "Delete a contact by exact ID. Requires full mode.", ["contact_id": idSchema], required: ["contact_id"], access: "delete", backend: "contacts")

    func addresses(_ description: String, minimum: Int64 = 0) -> JSONValue {
        var fields: [String: JSONValue] = [
            "type": .string("array"),
            "maxItems": .int(50),
            "items": string("One email address.", minLength: 3, maxLength: 320),
            "description": .string(description)
        ]
        if minimum > 0 { fields["minItems"] = .int(minimum) }
        return .object(fields)
    }
    let mailCompose: [String: JSONValue] = [
        "subject": string("One-line subject. Provide subject or body.", minLength: 1, maxLength: 998),
        "body": string("Plain-text body. Mail HTML is not composed. Provide subject or body.", minLength: 1, maxLength: 100000),
        "to": addresses("To recipients. Sending requires at least one."),
        "cc": addresses("Cc recipients."),
        "bcc": addresses("Bcc recipients."),
        "from": string("Sender address. It must belong to an enabled Mail account. Omit it to let Mail choose.", minLength: 3, maxLength: 320)
    ]
    add("mail_list_accounts", "List Mail account names, whether each is enabled, and its email addresses. Does not read passwords, server names, ports, or messages.", backend: "mail")
    add("mail_list_mailboxes", "List mailboxes for one account, or for every account when account_id is omitted. Ids are passed to the other Mail tools. Each mailbox reports is_trash and trash_identified from Mail's trash mailbox object, not from the mailbox name. Rules, VIP, and smart mailboxes are not listed.", [
        "account_id": idSchema
    ], backend: "mail")
    add("mail_list_messages", "List message metadata in one mailbox, in Mail's order, one bounded page. query matches the subject or sender, not the body. include_body defaults to false. Each entry includes rfc822_message_id when Mail has one. scan_limited means the walk stopped before the mailbox ended, and has_more is then null. resume_examined skips that many messages before the same 2000-message cap, and when the cap stops the walk the result includes the next resume_examined. Mail may still load the mailbox message list before that cap, so a very large mailbox can hit the timeout. Does not send or delete mail.", [
        "mailbox_id": idSchema,
        "query": string("Subject or sender text. At most 200 characters.", maxLength: 200),
        "unread_only": .object(["type": .string("boolean"), "description": .string("When true, only unread messages are returned.")]),
        "include_body": .object(["type": .string("boolean"), "description": .string("When true, include plain content for the page. Reading content can mark a message read; Pome tries to restore an unread state.")]),
        "limit": integer(minimum: 1, maximum: 100, default: 25),
        "offset": integer(minimum: 0, maximum: 100000, default: 0),
        "resume_examined": .object([
            "type": .string("integer"),
            "minimum": .int(0),
            "maximum": .int(100_000_000),
            "default": .int(0),
            "description": .string("Messages to skip before the 2000-message cap. Defaults to 0. When scan_limited is true, pass the returned resume_examined to continue.")
        ])
    ], required: ["mailbox_id"], backend: "mail")
    add("mail_get_message", "Read one message by the id from mail_list_messages, including plain content, rfc822_message_id, bcc, and attachment names. Does not return raw source or attachment bytes. Reading content can mark the message read; Pome tries to restore an unread state and reports read_status_restored only after it sees that state. A timeout can leave the message marked read.", [
        "message_id": idSchema
    ], required: ["message_id"], backend: "mail")
    add("mail_move_message", "File one message into another mailbox. Requires read-write mode. A destination that is the account Trash mailbox requires full mode. If Mail cannot identify that Trash mailbox, a read-write move is refused and the message stays put. Does not send mail.", [
        "message_id": idSchema,
        "mailbox_id": idSchema
    ], required: ["message_id", "mailbox_id"], access: "write", backend: "mail")
    add("mail_create_draft", "Create an unsent plain-text message. Requires read-write mode. This tool never sends. Mail may later autosave the compose into Drafts; a draft id is not available until Mail does that, and this tool does not delete mail by subject.", mailCompose, access: "write", backend: "mail")
    var sendCompose = mailCompose
    sendCompose["to"] = addresses("To recipients. At least one is required.", minimum: 1)
    add("mail_send_message", "Send a new plain-text message. Requires full mode and explicit user intent. Does not send an existing draft, because Mail's send command only accepts a new outgoing message. accepted true means Mail accepted the send, not that the remote server delivered it. Mail may also leave an autosaved copy in Drafts.", sendCompose, required: ["to"], access: "send", backend: "mail")
    add("mail_delete_message", "Move one message onto the account Trash mailbox identified by Mail, not by the mailbox name. Requires full mode and explicit user intent. If Mail cannot identify that mailbox, the message stays put. Refuses a message that is already in that Trash mailbox; Pome does not permanently delete mail. Does not send mail.", [
        "message_id": idSchema
    ], required: ["message_id"], access: "delete", backend: "mail")
    return catalog
}

func toolDefinition(_ name: String) -> ToolDefinition? { loadCatalog()[name] }

public func publicTools() -> [JSONValue] {
    loadCatalog().keys.sorted().map { name in
        let tool = catalog[name]!
        return .object([
            "name": .string(tool.name),
            "description": .string(tool.description),
            "inputSchema": tool.schema,
            "annotations": .object([
                "readOnlyHint": .bool(readOnlyHint(tool)),
                "destructiveHint": .bool(destructiveHint(tool)),
                "idempotentHint": .bool(readOnlyHint(tool)),
                "openWorldHint": .bool(tool.backend == "mapkit" || tool.access == "send")
            ])
        ])
    }
}

private func readOnlyHint(_ tool: ToolDefinition) -> Bool {
    if tool.name == "mail_get_message" { return false }
    return tool.access == "read"
}

private func destructiveHint(_ tool: ToolDefinition) -> Bool {
    switch tool.access {
    case "delete", "send":
        return true
    case "write":
        return !tool.name.contains("_create_") && tool.name != "notes_append_note"
    default:
        return false
    }
}

private func merge(_ parts: [String: JSONValue]...) -> [String: JSONValue] {
    var result: [String: JSONValue] = [:]
    for part in parts { for (key, value) in part { result[key] = value } }
    return result
}

private extension JSONValue {
    func replacingDescription(_ description: String) -> JSONValue {
        guard var fields = object else { return self }
        fields["description"] = .string(description)
        return .object(fields)
    }

    func withDefault(_ value: JSONValue) -> JSONValue {
        guard var fields = object else { return self }
        fields["default"] = value
        return .object(fields)
    }
}
