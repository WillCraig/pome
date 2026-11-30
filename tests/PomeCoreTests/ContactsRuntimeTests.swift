import XCTest
@testable import PomeCore

final class ContactsRuntimeTests: XCTestCase {
    var directory: URL!
    var calls: [(String, String, [String: JSONValue])] = []

    override func setUp() {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        calls = []
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
    }

    func testContactsModesGateReadsWritesAndDeletes() throws {
        let readOnly = try makeRuntime(mode: "read-only") { _, _, _ in .object(["ok": .bool(true), "contacts": .array([])]) }
        XCTAssertEqual(readOnly.call(name: "contacts_list_contacts", arguments: ["limit": .int(5)])["ok"], .bool(true))
        XCTAssertEqual(readOnly.call(name: "contacts_create_contact", arguments: ["given_name": .string("Synthetic")])["error"]?["code"], .string("read_only"))
        XCTAssertEqual(readOnly.call(name: "contacts_delete_contact", arguments: ["contact_id": .string("c-1")])["error"]?["code"], .string("delete_disabled"))

        let readWrite = try makeRuntime(mode: "read-write") { _, _, _ in .object(["ok": .bool(true)]) }
        XCTAssertEqual(readWrite.call(name: "contacts_create_contact", arguments: ["given_name": .string("Synthetic")])["ok"], .bool(true))
        XCTAssertEqual(readWrite.call(name: "contacts_delete_contact", arguments: ["contact_id": .string("c-1")])["error"]?["code"], .string("delete_disabled"))

        let full = try makeRuntime(mode: "full") { _, _, _ in .object(["ok": .bool(true), "deleted": .bool(true)]) }
        XCTAssertEqual(full.call(name: "contacts_delete_contact", arguments: ["contact_id": .string("c-1")])["ok"], .bool(true))
        XCTAssertEqual(calls.filter { $0.1 == "contacts_delete_contact" }.count, 1)
        XCTAssertTrue(calls.allSatisfy { $0.0 == "contacts" || $0.1 == "contacts_list_contacts" })
        XCTAssertEqual(calls.first?.0, "contacts")
    }

    func testContactsValidationRejectsBadArgumentsBeforeTheBackend() throws {
        let runtime = try makeRuntime(mode: "full") { _, _, _ in .object(["ok": .bool(true)]) }
        let samples: [(String, [String: JSONValue])] = [
            ("contacts_list_contacts", ["limit": .int(101)]),
            ("contacts_list_contacts", ["limit": .int(0)]),
            ("contacts_list_contacts", ["note": .string("x")]),
            ("contacts_get_contact", [:]),
            ("contacts_create_contact", ["job_title": .string("Fixture")]),
            ("contacts_create_contact", ["given_name": .string("A"), "contact_type": .string("group")]),
            ("contacts_create_contact", ["given_name": .string("A"), "emails": .array([.object(["label": .string("home")])])]),
            ("contacts_create_contact", ["given_name": .string("A"), "container_id": .string("")]),
            ("contacts_update_contact", ["contact_id": .string("c-1"), "container_id": .string("container-1"), "given_name": .string("A")]),
            ("contacts_update_contact", ["contact_id": .string("c-1")]),
            ("contacts_delete_contact", ["contact_id": .string(" ")])
        ]
        for (name, arguments) in samples {
            XCTAssertEqual(runtime.call(name: name, arguments: arguments)["error"]?["code"], .string("invalid_argument"), name)
        }
        XCTAssertTrue(calls.isEmpty)
    }

    func testContainerIDReachesTheContactsBackend() throws {
        let runtime = try makeRuntime(mode: "read-write") { _, _, _ in .object(["ok": .bool(true)]) }
        let arguments: [String: JSONValue] = ["given_name": .string("Synthetic"), "container_id": .string("container-1")]
        XCTAssertEqual(runtime.call(name: "contacts_create_contact", arguments: arguments)["ok"], .bool(true))
        XCTAssertEqual(calls.first?.2["container_id"], .string("container-1"))
        XCTAssertEqual(runtime.call(name: "contacts_list_containers", arguments: [:])["ok"], .bool(true))
        XCTAssertEqual(calls.last?.1, "contacts_list_containers")
    }

    func testContactsDryRunAndRequestIDReplayDoNotRepeatWrites() throws {
        let runtime = try makeRuntime(mode: "read-write") { _, _, _ in
            .object(["ok": .bool(true), "contact": .object(["contact_id": .string("created-1")])])
        }
        let preview: [String: JSONValue] = ["given_name": .string("Synthetic"), "dry_run": .bool(true), "request_id": .string("contacts-preview")]
        XCTAssertEqual(runtime.call(name: "contacts_create_contact", arguments: preview)["dry_run"], .bool(true))
        XCTAssertTrue(calls.isEmpty)

        let arguments: [String: JSONValue] = ["given_name": .string("Synthetic"), "request_id": .string("contacts-create-1")]
        let first = runtime.call(name: "contacts_create_contact", arguments: arguments)
        let replay = runtime.call(name: "contacts_create_contact", arguments: arguments)
        XCTAssertEqual(first["contact"]?["contact_id"], .string("created-1"))
        XCTAssertEqual(replay["contact"]?["contact_id"], .string("created-1"))
        XCTAssertEqual(replay["replayed"], .bool(true))
        XCTAssertEqual(calls.count, 1)

        let conflict = runtime.call(name: "contacts_create_contact", arguments: ["given_name": .string("Different"), "request_id": .string("contacts-create-1")])
        XCTAssertEqual(conflict["error"]?["code"], .string("request_id_conflict"))
    }

    func testContactsPermissionRequestUsesTheContactsBackendOnly() throws {
        var statusCalls = 0
        let runtime = try makeRuntime(mode: "read-only") { backend, operation, _ in
            XCTAssertEqual(backend, "contacts")
            if operation == "contacts_status" {
                statusCalls += 1
                return Self.contactsStatus(statusCalls == 1 ? "not_determined" : "authorized")
            }
            return Self.contactsStatus("authorized")
        }
        let result = runtime.call(name: "pome_request_access", arguments: ["domain": .string("contacts")])
        XCTAssertEqual(result["ok"], .bool(true))
        XCTAssertEqual(result["requested_domains"], .array([.string("contacts")]))
        XCTAssertEqual(result["permissions"]?["contacts"]?["status"], .string("authorized"))
        XCTAssertEqual(calls.filter { $0.1 == "contacts_request_access" }.count, 1)
        XCTAssertTrue(calls.allSatisfy { $0.0 == "contacts" })
    }

    func testHealthReportsContactsPermissionWithoutAContactsRead() throws {
        let runtime = try makeRuntime(mode: "read-only") { backend, operation, _ in
            if backend == "contacts" {
                XCTAssertEqual(operation, "contacts_status")
                return Self.contactsStatus("not_determined")
            }
            return .object([
                "ok": .bool(true),
                "permissions": .object([
                    "calendar": .object(["status": .string("full_access"), "full_access": .bool(true)]),
                    "reminders": .object(["status": .string("not_determined"), "full_access": .bool(false)])
                ])
            ])
        }
        let health = runtime.call(name: "pome_health", arguments: [:])
        XCTAssertEqual(health["permission_status"]?["permissions"]?["contacts"]?["status"], .string("not_determined"))
        XCTAssertEqual(health["permission_status"]?["permissions"]?["calendar"]?["status"], .string("full_access"))
        XCTAssertEqual(health["tool_count"], .int(53))
        XCTAssertFalse(calls.contains { $0.1.hasPrefix("contacts_list") || $0.1 == "contacts_get_contact" })
    }

    func testHealthKeepsContactsStatusWhenEventKitStatusFails() throws {
        let runtime = try makeRuntime(mode: "read-only") { backend, operation, _ in
            if backend == "contacts" {
                XCTAssertEqual(operation, "contacts_status")
                return Self.contactsStatus("denied")
            }
            throw ToolError(code: "eventkit_error", message: "Calendar status failed.")
        }
        let health = runtime.call(name: "pome_health", arguments: [:])
        XCTAssertEqual(health["ok"], .bool(true))
        XCTAssertEqual(health["permission_status"]?["ok"], .bool(false))
        XCTAssertEqual(health["permission_status"]?["error"]?["code"], .string("eventkit_error"))
        XCTAssertEqual(health["permission_status"]?["permissions"]?["contacts"]?["status"], .string("denied"))
        XCTAssertEqual(health["permission_status"]?["permissions"]?["contacts"]?["full_access"], .bool(false))
        XCTAssertFalse(calls.contains { $0.1.hasPrefix("contacts_list") || $0.1 == "contacts_get_contact" })
    }

    private func makeRuntime(mode: String, handler: @escaping (String, String, [String: JSONValue]) throws -> JSONValue) throws -> Runtime {
        let box = ContactsCallBox()
        box.record = { self.calls.append(($0, $1, $2)) }
        box.handler = handler
        return try Runtime(mode: mode, stateDirectory: directory, backend: box)
    }

    private static func contactsStatus(_ status: String) -> JSONValue {
        .object([
            "ok": .bool(true),
            "permissions": .object(["contacts": .object(["status": .string(status), "full_access": .bool(status == "authorized")])])
        ])
    }
}

private final class ContactsCallBox: AppleBackend, @unchecked Sendable {
    var record: ((String, String, [String: JSONValue]) -> Void)?
    var handler: ((String, String, [String: JSONValue]) throws -> JSONValue)?

    func call(backend: String, operation: String, arguments: [String: JSONValue]) throws -> JSONValue {
        record?(backend, operation, arguments)
        return try handler!(backend, operation, arguments)
    }
}
