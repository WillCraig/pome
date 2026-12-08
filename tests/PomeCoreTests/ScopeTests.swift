import XCTest
@testable import PomeCore

final class ScopeTests: XCTestCase {
    private var directory: URL!
    private var backend: ScopeBackend!

    override func setUp() {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        backend = ScopeBackend()
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
    }

    func testAbsentScopeFileLeavesCallsUnchangedAndDoctorReportsAbsent() throws {
        let runtime = try makeRuntime(mode: "read-write")
        let created = runtime.call(name: "reminders_create_reminder", arguments: ["list_id": .string("list-1"), "title": .string("Task")])
        XCTAssertEqual(created["ok"], .bool(true))
        XCTAssertEqual(backend.calls.map(\.1), ["reminders_create_reminder"])
        let health = runtime.call(name: "pome_health", arguments: [:])
        XCTAssertEqual(health["scope"]?["status"], .string("absent"))
        XCTAssertEqual(health["scope"]?["id_count"], .int(0))
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appendingPathComponent("scope.json").path))
    }

    func testLoadedFileAllowsNamedContainersAndRefusesTheRestBeforeAWrite() throws {
        try writeScope("""
        {"calendars":["cal-a","cal-a"],"reminder_lists":["list-a"],"note_folders":["folder-a"],"mailboxes":["b~YQ~SW4"]}
        """)
        let runtime = try makeRuntime(mode: "full")
        let allowed = runtime.call(name: "reminders_create_reminder", arguments: ["list_id": .string("list-a"), "title": .string("Task")])
        XCTAssertEqual(allowed["ok"], .bool(true))
        let denied = runtime.call(name: "reminders_create_reminder", arguments: [
            "list_id": .string("list-b"), "title": .string("Task"), "request_id": .string("retry-me")
        ])
        XCTAssertEqual(denied["error"]?["code"], .string("scope_denied"))
        XCTAssertEqual(denied["error"]?["tool"], .string("reminders_create_reminder"))
        XCTAssertEqual(denied["error"]?["id"], .string("list-b"))
        XCTAssertNotEqual(denied["error"]?["code"], .string("outcome_unknown"))
        XCTAssertEqual(backend.calls.map(\.1), ["reminders_create_reminder"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appendingPathComponent("requests.sqlite3").path))

        try writeScope("""
        {"calendars":["cal-a","cal-a"],"reminder_lists":["list-a","list-b"],"note_folders":["folder-a"],"mailboxes":["b~YQ~SW4"]}
        """)
        let retried = runtime.call(name: "reminders_create_reminder", arguments: [
            "list_id": .string("list-b"), "title": .string("Task"), "request_id": .string("retry-me")
        ])
        XCTAssertEqual(retried["ok"], .bool(true))
        XCTAssertEqual(backend.calls.map(\.1), ["reminders_create_reminder", "reminders_create_reminder"])
    }

    func testScopeDeniedStaysRetryableWhenTheBackendReportsIt() throws {
        backend.results = [
            .object(["ok": .bool(false), "error": .object(["code": .string("scope_denied"), "message": .string("refused"), "tool": .string("reminders_create_reminder"), "id": .string("list-1")])]),
            .object(["ok": .bool(true), "id": .string("created")])
        ]
        let runtime = try makeRuntime(mode: "read-write")
        let arguments: [String: JSONValue] = ["list_id": .string("list-1"), "title": .string("Task"), "request_id": .string("backend-scope")]
        let first = runtime.call(name: "reminders_create_reminder", arguments: arguments)
        XCTAssertEqual(first["error"]?["code"], .string("scope_denied"))
        XCTAssertEqual(first["error"]?["message"], .string("refused"))
        let second = runtime.call(name: "reminders_create_reminder", arguments: arguments)
        XCTAssertEqual(second["id"], .string("created"))
        XCTAssertEqual(backend.calls.count, 2)
    }

    func testDiscoveryMapsAndContactsStayAvailableUntilContactsIsFalse() throws {
        try writeScope(#"{"calendars":[],"contacts":false}"#)
        let runtime = try makeRuntime(mode: "read-write")
        XCTAssertEqual(runtime.call(name: "calendar_list_calendars", arguments: [:])["ok"], .bool(true))
        XCTAssertEqual(runtime.call(name: "maps_search_places", arguments: ["query": .string("Louvre Museum")])["ok"], .bool(true))
        let listed = runtime.call(name: "contacts_list_groups", arguments: [:])
        XCTAssertEqual(listed["error"]?["code"], .string("scope_denied"))
        XCTAssertEqual(listed["error"]?["tool"], .string("contacts_list_groups"))
        XCTAssertEqual(listed["error"]?["id"], .string(""))
        let contact = runtime.call(name: "contacts_get_contact", arguments: ["contact_id": .string("person-1")])
        XCTAssertEqual(contact["error"]?["id"], .string("person-1"))
        XCTAssertEqual(backend.calls.map(\.1), ["calendar_list_calendars", "maps_search_places"])

        try writeScope(#"{"calendars":["cal-only"]}"#)
        let created = runtime.call(name: "contacts_create_contact", arguments: ["given_name": .string("Ada")])
        XCTAssertEqual(created["ok"], .bool(true))
        XCTAssertEqual(backend.calls.last?.1, "contacts_create_contact")
    }

    func testEventReminderNoteAndMailReadsRequireAnIdFromTheFile() throws {
        try writeScope("""
        {"calendars":["cal-a","cal-b"],"reminder_lists":["list-a"],"note_folders":["folder-a"],"mailboxes":["b~YQ~SW4","b~YQ~QXJjaGl2ZQ"]}
        """)
        let runtime = try makeRuntime(mode: "full")
        let window: [String: JSONValue] = ["start": .string("2026-01-01T00:00:00Z"), "end": .string("2026-01-02T00:00:00Z")]
        let missingCalendars = runtime.call(name: "calendar_list_events", arguments: window)
        XCTAssertEqual(missingCalendars["error"]?["code"], .string("scope_denied"))
        XCTAssertEqual(missingCalendars["error"]?["id"], .string(""))
        var oneBad = window
        oneBad["calendar_ids"] = .array([.string("cal-a"), .string("cal-other")])
        XCTAssertEqual(runtime.call(name: "calendar_list_events", arguments: oneBad)["error"]?["id"], .string("cal-other"))
        var both = window
        both["calendar_ids"] = .array([.string("cal-a"), .string("cal-b")])
        XCTAssertEqual(runtime.call(name: "calendar_list_events", arguments: both)["ok"], .bool(true))
        XCTAssertEqual(runtime.call(name: "calendar_get_event", arguments: ["event_id": .string("event-1")])["error"]?["id"], .string("event-1"))
        XCTAssertEqual(runtime.call(name: "calendar_update_event", arguments: ["event_id": .string("event-1"), "title": .string("Meet")])["error"]?["id"], .string("event-1"))
        XCTAssertEqual(runtime.call(name: "calendar_update_event", arguments: [
            "event_id": .string("event-1"), "calendar_id": .string("cal-a"), "title": .string("Meet")
        ])["ok"], .bool(true))
        XCTAssertEqual(runtime.call(name: "reminders_list_reminders", arguments: [:])["error"]?["id"], .string(""))
        XCTAssertEqual(runtime.call(name: "reminders_list_reminders", arguments: ["list_id": .string("list-a")])["ok"], .bool(true))
        XCTAssertEqual(runtime.call(name: "notes_list_notes", arguments: ["account_id": .string("account-1")])["error"]?["id"], .string("account-1"))
        XCTAssertEqual(runtime.call(name: "notes_list_notes", arguments: ["folder_id": .string("folder-a")])["ok"], .bool(true))
        XCTAssertEqual(runtime.call(name: "notes_append_note", arguments: ["note_id": .string("note-1"), "body_text": .string("hello")])["error"]?["id"], .string("note-1"))

        XCTAssertEqual(runtime.call(name: "mail_list_messages", arguments: ["mailbox_id": .string("b~YQ~SW4")])["ok"], .bool(true))
        XCTAssertEqual(runtime.call(name: "mail_list_messages", arguments: ["mailbox_id": .string("b~other")])["error"]?["id"], .string("b~other"))
        let inbox = "m~YQ~SW4~4"
        XCTAssertEqual(mailboxID(fromMessage: inbox), "b~YQ~SW4")
        XCTAssertNil(mailboxID(fromMessage: "m~YQ~4"))
        XCTAssertEqual(runtime.call(name: "mail_get_message", arguments: ["message_id": .string(inbox)])["ok"], .bool(true))
        XCTAssertEqual(runtime.call(name: "mail_get_message", arguments: ["message_id": .string("not-a-message")])["error"]?["id"], .string("not-a-message"))
        let moved = runtime.call(name: "mail_move_message", arguments: ["message_id": .string("m~YQ~T3RoZXI~3"), "mailbox_id": .string("b~YQ~QXJjaGl2ZQ")])
        XCTAssertEqual(moved["error"]?["id"], .string("b~YQ~T3RoZXI"))
        let filed = runtime.call(name: "mail_move_message", arguments: ["message_id": .string(inbox), "mailbox_id": .string("b~YQ~T3RoZXI")])
        XCTAssertEqual(filed["error"]?["id"], .string("b~YQ~T3RoZXI"))
        XCTAssertEqual(runtime.call(name: "mail_move_message", arguments: ["message_id": .string(inbox), "mailbox_id": .string("b~YQ~QXJjaGl2ZQ")])["ok"], .bool(true))
        let sent = runtime.call(name: "mail_send_message", arguments: ["subject": .string("Hello"), "to": .array([.string("ada@example.com")])])
        XCTAssertEqual(sent["error"]?["code"], .string("scope_denied"))
        XCTAssertEqual(sent["error"]?["id"], .string(""))
        XCTAssertFalse(backend.calls.contains { $0.1 == "mail_send_message" })
    }

    func testContainerMutationsUseTheNamedIdAndCreatingACalendarStaysRefused() throws {
        try writeScope(#"{"calendars":["src"],"note_folders":["folder-a"]}"#)
        let runtime = try makeRuntime(mode: "read-write")
        let calendar = runtime.call(name: "calendar_create_calendar", arguments: ["title": .string("New"), "source_id": .string("src")])
        XCTAssertEqual(calendar["error"]?["code"], .string("scope_denied"))
        XCTAssertEqual(calendar["error"]?["id"], .string("src"))
        let folder = runtime.call(name: "notes_create_folder", arguments: ["account_id": .string("account-1"), "name": .string("Nested"), "parent_folder_id": .string("folder-a")])
        XCTAssertEqual(folder["ok"], .bool(true))
        let root = runtime.call(name: "notes_create_folder", arguments: ["account_id": .string("account-1"), "name": .string("Root")])
        XCTAssertEqual(root["error"]?["id"], .string("account-1"))
        let preview = runtime.call(name: "notes_create_note", arguments: ["folder_id": .string("folder-b"), "title": .string("Note"), "dry_run": .bool(true)])
        XCTAssertEqual(preview["error"]?["code"], .string("scope_denied"))
        XCTAssertNil(preview["dry_run"])
        let allowedPreview = runtime.call(name: "notes_create_note", arguments: ["folder_id": .string("folder-a"), "title": .string("Note"), "dry_run": .bool(true)])
        XCTAssertEqual(allowedPreview["dry_run"], .bool(true))
        XCTAssertEqual(backend.calls.map(\.1), ["notes_create_folder"])
    }

    func testReadOnlyModeIsReportedBeforeScopeDenial() throws {
        try writeScope(#"{"reminder_lists":[]}"#)
        let runtime = try makeRuntime(mode: "read-only")
        let blocked = runtime.call(name: "reminders_create_reminder", arguments: ["list_id": .string("list-a"), "title": .string("Task")])
        XCTAssertEqual(blocked["error"]?["code"], .string("read_only"))
        XCTAssertTrue(backend.calls.isEmpty)
    }

    func testDoctorReportsTheIdCountWithoutPrivateText() throws {
        let calendarID = "calendar-id-private-token"
        try writeScope("""
        {"calendars":["\(calendarID)","\(calendarID)"],"reminder_lists":["list-a"],"mailboxes":["b~YQ~SW4"]}
        """)
        let runtime = try makeRuntime(mode: "read-only")
        let health = runtime.call(name: "pome_health", arguments: [:])
        XCTAssertEqual(health["scope"]?["status"], .string("loaded"))
        XCTAssertEqual(health["scope"]?["id_count"], .int(4))
        XCTAssertFalse(jsonText(health).contains(calendarID))
        XCTAssertFalse(jsonText(health["scope"] ?? .null).contains("list-a"))

        try writeScope(#"{"title":"Lunch with Ada","calendars":["cal-a"]}"#)
        let broken = runtime.call(name: "pome_health", arguments: [:])
        XCTAssertEqual(broken["scope"]?["status"], .string("unreadable"))
        XCTAssertEqual(broken["scope"]?["id_count"], .int(0))
        XCTAssertFalse(jsonText(broken).contains("Lunch with Ada"))
        let refused = runtime.call(name: "calendar_create_event", arguments: [
            "calendar_id": .string("cal-a"), "title": .string("Meet"),
            "start": .string("2026-01-01T00:00:00Z"), "end": .string("2026-01-01T01:00:00Z")
        ])
        XCTAssertEqual(refused["error"]?["code"], .string("scope_denied"))
        XCTAssertEqual(runtime.call(name: "mail_list_accounts", arguments: [:])["ok"], .bool(true))
    }

    func testEveryCatalogToolIsAllowedOrRefusedWhenAScopeFileIsLoaded() {
        let state = ScopeFileState.loaded(ScopeAllowlist(
            calendars: [], reminderLists: [], noteFolders: [], mailboxes: [], contactsAllowed: true, idCount: 0
        ))
        let deniedContacts = ScopeFileState.loaded(ScopeAllowlist(
            calendars: [], reminderLists: [], noteFolders: [], mailboxes: [], contactsAllowed: false, idCount: 0
        ))
        let discovery: Set<String> = [
            "pome_health", "pome_request_access", "calendar_sources", "calendar_list_calendars",
            "reminders_list_lists", "notes_list_accounts", "notes_list_folders",
            "mail_list_accounts", "mail_list_mailboxes"
        ]
        let names = Set(loadCatalog().keys)
        XCTAssertFalse(names.isEmpty)
        for name in names {
            let denial = scopeDenial(tool: name, arguments: [:], state: state)
            let allowed = discovery.contains(name) || name.hasPrefix("maps_") || name.hasPrefix("contacts_")
            if allowed {
                XCTAssertNil(denial, name)
            } else {
                XCTAssertNotNil(denial, name)
            }
            if name.hasPrefix("contacts_") {
                XCTAssertNotNil(scopeDenial(tool: name, arguments: [:], state: deniedContacts), name)
            }
            XCTAssertNil(scopeDenial(tool: name, arguments: [:], state: .absent), name)
        }
    }

    private func makeRuntime(mode: String) throws -> Runtime {
        try Runtime(mode: mode, stateDirectory: directory, backend: backend, shortcutList: { nil })
    }

    private func writeScope(_ text: String) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try text.write(to: directory.appendingPathComponent("scope.json"), atomically: true, encoding: .utf8)
    }
}

private final class ScopeBackend: AppleBackend, @unchecked Sendable {
    var calls: [(String, String, [String: JSONValue])] = []
    var results: [JSONValue] = []

    func call(backend: String, operation: String, arguments: [String: JSONValue]) throws -> JSONValue {
        calls.append((backend, operation, arguments))
        if !results.isEmpty { return results.removeFirst() }
        return .object(["ok": .bool(true)])
    }
}
