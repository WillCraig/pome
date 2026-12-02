import Foundation

/// Optional allowlist at `scope.json` in the state directory.
///
/// Absent means every call behaves as it does without the file. A loaded file
/// names calendar, reminder-list, note-folder, and mailbox ids. Discovery tools
/// stay available so those ids can be copied in. Maps stay outside the file.
/// Contacts stay outside it unless `contacts` is false. A refusal is decided
/// here, before a backend call, and carries `scope_denied`.
struct ScopeAllowlist: Equatable {
    var calendars: Set<String>
    var reminderLists: Set<String>
    var noteFolders: Set<String>
    var mailboxes: Set<String>
    var contactsAllowed: Bool
    var idCount: Int
}

enum ScopeFileState: Equatable {
    case absent
    case loaded(ScopeAllowlist)
    case unreadable
}

struct ScopeDenial: Equatable {
    var id: String
    var message: String
}

private let scopeFileName = "scope.json"
private let scopeByteLimit = 65_536
private let scopeKeys: Set<String> = ["calendars", "reminder_lists", "note_folders", "mailboxes", "contacts"]
private let discoveryTools: Set<String> = [
    "pome_health",
    "pome_request_access",
    "calendar_sources",
    "calendar_list_calendars",
    "reminders_list_lists",
    "notes_list_accounts",
    "notes_list_folders",
    "mail_list_accounts",
    "mail_list_mailboxes"
]

func loadScopeFile(in directory: URL) -> ScopeFileState {
    let url = directory.appendingPathComponent(scopeFileName)
    var isDirectory: ObjCBool = false
    guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
        return .absent
    }
    if isDirectory.boolValue { return .unreadable }
    guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
          let size = attributes[.size] as? NSNumber,
          size.int64Value > 0,
          size.int64Value <= Int64(scopeByteLimit),
          let data = try? Data(contentsOf: url),
          data.count <= scopeByteLimit,
          let parsed = jsonValue(parsing: data),
          case .object(let object) = parsed,
          let allowlist = parseAllowlist(object) else {
        return .unreadable
    }
    return .loaded(allowlist)
}

func scopeReport(_ state: ScopeFileState) -> JSONValue {
    switch state {
    case .absent:
        return .object(["status": .string("absent"), "id_count": .int(0)])
    case .unreadable:
        return .object(["status": .string("unreadable"), "id_count": .int(0)])
    case .loaded(let allowlist):
        return .object(["status": .string("loaded"), "id_count": .int(Int64(allowlist.idCount))])
    }
}

func scopeDenial(tool: String, arguments: [String: JSONValue], state: ScopeFileState) -> ScopeDenial? {
    if case .absent = state { return nil }
    if tool.hasPrefix("maps_") || discoveryTools.contains(tool) { return nil }
    if case .unreadable = state {
        return ScopeDenial(id: preferredID(arguments), message: "The scope file could not be read, so this call is refused.")
    }
    guard case .loaded(let allowlist) = state else { return nil }
    if tool.hasPrefix("contacts_") {
        if allowlist.contactsAllowed { return nil }
        return ScopeDenial(id: firstString(arguments, ["contact_id", "group_id"]), message: "The scope file sets contacts to false.")
    }
    return containerDenial(tool: tool, arguments: arguments, allowlist: allowlist)
}

private func parseAllowlist(_ object: [String: JSONValue]) -> ScopeAllowlist? {
    guard Set(object.keys).isSubset(of: scopeKeys) else { return nil }
    guard let calendars = idList(object["calendars"]),
          let reminderLists = idList(object["reminder_lists"]),
          let noteFolders = idList(object["note_folders"]),
          let mailboxes = idList(object["mailboxes"]) else {
        return nil
    }
    let contactsAllowed: Bool
    if let contacts = object["contacts"] {
        guard case .bool(let value) = contacts else { return nil }
        contactsAllowed = value
    } else {
        contactsAllowed = true
    }
    return ScopeAllowlist(
        calendars: Set(calendars),
        reminderLists: Set(reminderLists),
        noteFolders: Set(noteFolders),
        mailboxes: Set(mailboxes),
        contactsAllowed: contactsAllowed,
        idCount: calendars.count + reminderLists.count + noteFolders.count + mailboxes.count
    )
}

private func idList(_ value: JSONValue?) -> [String]? {
    guard let value else { return [] }
    guard case .array(let items) = value else { return nil }
    var ids: [String] = []
    for item in items {
        guard case .string(let id) = item, !id.isEmpty, !id.utf8.contains(0) else { return nil }
        ids.append(id)
    }
    return ids
}

private func containerDenial(tool: String, arguments: [String: JSONValue], allowlist: ScopeAllowlist) -> ScopeDenial? {
    switch tool {
    case "calendar_create_calendar":
        return ScopeDenial(id: firstString(arguments, ["source_id"]), message: "Creating a calendar is refused while the scope file is present.")
    case "calendar_update_calendar", "calendar_delete_calendar":
        return require("calendar_id", arguments, allowlist.calendars)
    case "calendar_list_events", "calendar_availability":
        return requireAll("calendar_ids", arguments, allowlist.calendars)
    case "calendar_get_event":
        return unnamedContainer("event_id", arguments)
    case "calendar_create_event":
        return require("calendar_id", arguments, allowlist.calendars)
    case "calendar_update_event", "calendar_delete_event":
        return requireIfPresent("calendar_id", arguments, allowlist.calendars, else: "event_id")
    case "reminders_create_list":
        return ScopeDenial(id: firstString(arguments, ["source_id"]), message: "Creating a reminder list is refused while the scope file is present.")
    case "reminders_update_list", "reminders_delete_list", "reminders_list_reminders", "reminders_create_reminder":
        return require("list_id", arguments, allowlist.reminderLists)
    case "reminders_get_reminder", "reminders_complete_reminder", "reminders_delete_reminder":
        return unnamedContainer("reminder_id", arguments)
    case "reminders_update_reminder":
        return requireIfPresent("list_id", arguments, allowlist.reminderLists, else: "reminder_id")
    case "notes_create_folder":
        if arguments["parent_folder_id"] != nil {
            return require("parent_folder_id", arguments, allowlist.noteFolders)
        }
        return ScopeDenial(id: firstString(arguments, ["account_id"]), message: "Creating a note folder requires a parent_folder_id named in the scope file.")
    case "notes_update_folder", "notes_delete_folder", "notes_create_note", "notes_move_note":
        return require("folder_id", arguments, allowlist.noteFolders)
    case "notes_list_notes":
        if arguments["folder_id"] != nil {
            return require("folder_id", arguments, allowlist.noteFolders)
        }
        return ScopeDenial(id: firstString(arguments, ["account_id"]), message: "This call does not name a note folder from the scope file.")
    case "notes_get_note", "notes_update_note", "notes_append_note", "notes_delete_note", "notes_export_note":
        return unnamedContainer("note_id", arguments)
    case "mail_list_messages":
        return require("mailbox_id", arguments, allowlist.mailboxes)
    case "mail_get_message", "mail_delete_message":
        return requireMessageMailbox(arguments, allowlist.mailboxes)
    case "mail_move_message":
        if let denial = requireMessageMailbox(arguments, allowlist.mailboxes) { return denial }
        return require("mailbox_id", arguments, allowlist.mailboxes)
    case "mail_create_draft", "mail_send_message":
        return ScopeDenial(id: "", message: "This mail mutation does not name a mailbox from the scope file.")
    default:
        return ScopeDenial(id: preferredID(arguments), message: "This tool is refused while the scope file is present.")
    }
}

private func require(_ key: String, _ arguments: [String: JSONValue], _ allowed: Set<String>) -> ScopeDenial? {
    guard let id = stringArgument(arguments, key) else {
        return ScopeDenial(id: "", message: "This call does not name a container id from the scope file.")
    }
    return membership(id, allowed)
}

private func requireIfPresent(_ key: String, _ arguments: [String: JSONValue], _ allowed: Set<String>, else opaqueKey: String) -> ScopeDenial? {
    if arguments[key] != nil { return require(key, arguments, allowed) }
    return unnamedContainer(opaqueKey, arguments)
}

private func requireAll(_ key: String, _ arguments: [String: JSONValue], _ allowed: Set<String>) -> ScopeDenial? {
    guard case .array(let values) = arguments[key], !values.isEmpty else {
        return ScopeDenial(id: "", message: "This call does not name a container id from the scope file.")
    }
    for value in values {
        guard case .string(let id) = value else {
            return ScopeDenial(id: "", message: "This call does not name a container id from the scope file.")
        }
        if let denial = membership(id, allowed) { return denial }
    }
    return nil
}

private func requireMessageMailbox(_ arguments: [String: JSONValue], _ allowed: Set<String>) -> ScopeDenial? {
    guard let messageID = stringArgument(arguments, "message_id") else {
        return ScopeDenial(id: "", message: "This call does not name a container id from the scope file.")
    }
    guard let mailboxID = mailboxID(fromMessage: messageID) else {
        return ScopeDenial(id: messageID, message: "That message id does not name a mailbox in the scope file.")
    }
    return membership(mailboxID, allowed)
}

private func unnamedContainer(_ key: String, _ arguments: [String: JSONValue]) -> ScopeDenial {
    ScopeDenial(id: firstString(arguments, [key]), message: "This call does not name a container id from the scope file.")
}

private func membership(_ id: String, _ allowed: Set<String>) -> ScopeDenial? {
    if allowed.contains(id) { return nil }
    return ScopeDenial(id: id, message: "That id is not named in the scope file.")
}

func mailboxID(fromMessage identifier: String) -> String? {
    let parts = identifier.split(separator: "~", omittingEmptySubsequences: false).map(String.init)
    guard parts.count >= 4, parts[0] == "m" else { return nil }
    guard let numeric = parts.last, !numeric.isEmpty, numeric.allSatisfy(\.isNumber) else { return nil }
    let body = parts[1..<(parts.count - 1)]
    guard body.count >= 2, body.allSatisfy({ !$0.isEmpty }) else { return nil }
    return "b~" + body.joined(separator: "~")
}

private func stringArgument(_ arguments: [String: JSONValue], _ key: String) -> String? {
    if case .string(let value) = arguments[key] { return value }
    return nil
}

private func firstString(_ arguments: [String: JSONValue], _ keys: [String]) -> String {
    for key in keys {
        if let value = stringArgument(arguments, key) { return value }
    }
    return ""
}

private func preferredID(_ arguments: [String: JSONValue]) -> String {
    firstString(arguments, ["calendar_id", "list_id", "folder_id", "mailbox_id", "parent_folder_id", "source_id", "account_id", "event_id", "reminder_id", "note_id", "message_id", "contact_id", "group_id"])
}
