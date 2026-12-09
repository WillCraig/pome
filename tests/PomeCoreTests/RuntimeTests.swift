import XCTest
@testable import PomeCore

final class RuntimeTests: XCTestCase {
    var directory: URL!
    var calls: [(String, String, [String: JSONValue])] = []

    override func setUp() {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        calls = []
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
    }

    func runtime(mode: String, backend: @escaping (String, String, [String: JSONValue]) throws -> JSONValue) throws -> Runtime {
        let box = CallBox()
        box.record = { self.calls.append(($0, $1, $2)) }
        return try Runtime(mode: mode, stateDirectory: directory, backend: box.backend(backend))
    }

    func testModesEnforceMutationBoundary() throws {
        let backend = try runtime(mode: "read-write") { _, _, _ in .object(["ok": .bool(true), "id": .string("new-123")]) }
        let blocked = try runtime(mode: "read-only") { _, _, _ in .object(["ok": .bool(true)]) }
            .call(name: "reminders_create_reminder", arguments: ["list_id": .string("list"), "title": .string("Task")])
        XCTAssertEqual(blocked["error"]?["code"], .string("read_only"))
        let deleted = backend.call(name: "reminders_delete_reminder", arguments: ["reminder_id": .string("r")])
        XCTAssertEqual(deleted["error"]?["code"], .string("delete_disabled"))
        XCTAssertTrue(calls.isEmpty)
        let allowed = try runtime(mode: "full") { _, _, _ in .object(["ok": .bool(true)]) }
            .call(name: "reminders_delete_reminder", arguments: ["reminder_id": .string("r")])
        XCTAssertEqual(allowed["ok"], .bool(true))
    }

    func testMapsSchemaRejectsOutOfRangeCoordinatesBeforeTheBackend() throws {
        let backend = try runtime(mode: "read-only") { _, _, _ in .object(["ok": .bool(true)]) }
        let samples: [[String: JSONValue]] = [
            ["query": .string("cafe"), "region": .object(["latitude": .double(91), "longitude": .int(0), "latitude_delta": .int(1), "longitude_delta": .int(1)])],
            ["query": .string("cafe"), "favorite": .bool(true)],
            ["origin_latitude": .int(1), "origin_longitude": .int(2), "destination_latitude": .int(3)]
        ]
        let names = ["maps_search_places", "maps_search_places", "maps_directions"]
        for (name, sample) in zip(names, samples) {
            XCTAssertEqual(backend.call(name: name, arguments: sample)["error"]?["code"], .string("invalid_argument"))
        }
        let allowed = backend.call(name: "maps_search_places", arguments: ["query": .string("Louvre Museum")])
        XCTAssertEqual(allowed["ok"], .bool(true))
        XCTAssertEqual(calls.count, 1)
        XCTAssertEqual(calls[0].0, "mapkit")
        XCTAssertEqual(calls[0].1, "maps_search_places")
    }

    func testUnknownFieldsAndWrongTypesNeverReachNative() throws {
        let backend = try runtime(mode: "read-write") { _, _, _ in .object(["ok": .bool(true)]) }
        let samples: [[String: JSONValue]] = [
            ["list_id": .string("l"), "title": .string("t"), "tags": .array([.string("x")])],
            ["list_id": .string("l"), "title": .string("t"), "priority": .bool(true)],
            ["list_id": .string("l"), "title": .string(" ")],
            ["list_id": .string("l"), "title": .string("t"), "priority": .int(10)]
        ]
        for sample in samples {
            XCTAssertNotEqual(backend.call(name: "reminders_create_reminder", arguments: sample)["ok"], .bool(true))
        }
        XCTAssertTrue(calls.isEmpty)
    }

    func testIdempotencyReplaysAcrossInstancesWithoutAnotherWrite() throws {
        let handler: (String, String, [String: JSONValue]) throws -> JSONValue = { _, _, _ in .object(["ok": .bool(true), "id": .string("new-123")]) }
        let backend = try runtime(mode: "read-write", backend: handler)
        let args: [String: JSONValue] = ["list_id": .string("l"), "title": .string("t"), "request_id": .string("request-1")]
        let first = backend.call(name: "reminders_create_reminder", arguments: args)
        let replay = try runtime(mode: "read-write", backend: handler).call(name: "reminders_create_reminder", arguments: args)
        XCTAssertEqual(first["id"], replay["id"])
        XCTAssertEqual(replay["replayed"], .bool(true))
        XCTAssertEqual(calls.count, 1)
        let conflict = backend.call(name: "reminders_create_reminder", arguments: ["list_id": .string("l"), "title": .string("different"), "request_id": .string("request-1")])
        XCTAssertEqual(conflict["error"]?["code"], .string("request_id_conflict"))
    }

    func testUnknownOutcomeIsNotReexecuted() throws {
        let backend = try runtime(mode: "read-write") { _, _, _ in throw ToolError(code: "outcome_unknown", message: "Timed out") }
        let args: [String: JSONValue] = ["list_id": .string("l"), "title": .string("t"), "request_id": .string("unknown-1")]
        XCTAssertNotEqual(backend.call(name: "reminders_create_reminder", arguments: args)["ok"], .bool(true))
        XCTAssertEqual(backend.call(name: "reminders_create_reminder", arguments: args)["error"]?["code"], .string("outcome_unknown"))
        XCTAssertEqual(calls.count, 1)
    }

    func testPermissionFailureCanRetryIdenticallyAfterSetup() throws {
        let backend = try runtime(mode: "read-write") { _, _, _ in
            if self.calls.count == 1 { return .object(["ok": .bool(false), "error": .object(["code": .string("access_required"), "message": .string("No access")])]) }
            return .object(["ok": .bool(true), "id": .string("created")])
        }
        let args: [String: JSONValue] = ["list_id": .string("l"), "title": .string("t"), "request_id": .string("permission-1")]
        XCTAssertEqual(backend.call(name: "reminders_create_reminder", arguments: args)["error"]?["code"], .string("access_required"))
        XCTAssertEqual(backend.call(name: "reminders_create_reminder", arguments: args)["id"], .string("created"))
        XCTAssertEqual(calls.count, 2)
        XCTAssertEqual(backend.call(name: "reminders_create_reminder", arguments: args)["replayed"], .bool(true))
    }

    func testAmbiguousNativeWriteFailureIsUnknown() throws {
        let backend = try runtime(mode: "read-write") { _, _, _ in
            .object(["ok": .bool(false), "error": .object(["code": .string("eventkit_error"), "message": .string("Save was interrupted")])])
        }
        let args: [String: JSONValue] = ["list_id": .string("l"), "title": .string("t"), "request_id": .string("save-unknown")]
        XCTAssertEqual(backend.call(name: "reminders_create_reminder", arguments: args)["error"]?["code"], .string("outcome_unknown"))
        XCTAssertEqual(backend.call(name: "reminders_create_reminder", arguments: args)["error"]?["code"], .string("outcome_unknown"))
        XCTAssertEqual(calls.count, 1)
    }

    func testExtremeIntegerIsInvalidBeforeBackendExecution() throws {
        let backend = try runtime(mode: "read-write") { _, _, _ in .object(["ok": .bool(true)]) }
        let huge = backend.call(name: "reminders_create_reminder", arguments: ["list_id": .string("l"), "title": .string("t"), "priority": .int(Int64.max)])
        XCTAssertEqual(huge["error"]?["code"], .string("invalid_argument"))
        let fractional = backend.call(name: "reminders_create_reminder", arguments: ["list_id": .string("l"), "title": .string("t"), "priority": .double(1.5)])
        XCTAssertEqual(fractional["error"]?["code"], .string("invalid_argument"))
        XCTAssertTrue(calls.isEmpty)
    }

    func testPermissionSetupTimeoutIsDistinctFromAWrite() throws {
        let backend = try runtime(mode: "read-only") { _, operation, args in
            if operation == "bridge_status" {
                return Self.permissionStatus()
            }
            throw ToolError(code: "permission_setup_timeout", message: "Consent timed out; no app contents were changed.")
        }
        let result = backend.call(name: "pome_request_access", arguments: ["domain": .string("all")])
        XCTAssertEqual(result["error"]?["code"], .string("permission_setup_incomplete"))
        let requested = calls.filter { $0.1 == "bridge_request_access" }.map { $0.2["domain"] }
        XCTAssertEqual(requested, [.string("calendar"), .string("reminders")])
        let attempts = result["attempts"]?.array ?? []
        for attempt in attempts {
            XCTAssertEqual(attempt["error"]?["code"], .string("permission_setup_timeout"))
            XCTAssertTrue(attempt["error"]?["message"]?.string?.contains("no app contents were changed") == true)
        }
    }

    func testOrdinalRecurrenceValidatesFrequencyAndPosition() throws {
        let backend = try runtime(mode: "read-write") { _, _, _ in .object(["ok": .bool(true)]) }
        var args: [String: JSONValue] = [
            "list_id": .string("l"), "title": .string("t"),
            "recurrence": .object(["frequency": .string("monthly"), "weekday_ordinals": .array([.object(["day": .int(6), "week_number": .int(-1)])])])
        ]
        var preview = args
        preview["dry_run"] = .bool(true)
        XCTAssertEqual(backend.call(name: "reminders_create_reminder", arguments: preview)["ok"], .bool(true))
        args["recurrence"] = .object(["frequency": .string("weekly"), "weekday_ordinals": .array([.object(["day": .int(6), "week_number": .int(-1)])])])
        XCTAssertEqual(backend.call(name: "reminders_create_reminder", arguments: args)["error"]?["code"], .string("invalid_argument"))
        args["recurrence"] = .object(["frequency": .string("monthly"), "weekday_ordinals": .array([.object(["day": .int(6), "week_number": .int(0)])])])
        XCTAssertEqual(backend.call(name: "reminders_create_reminder", arguments: args)["error"]?["code"], .string("invalid_argument"))
    }

    func testDryRunHasNoAppOrJournalEffect() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let backend = try runtime(mode: "read-write") { _, _, _ in .object(["ok": .bool(true)]) }
        let args: [String: JSONValue] = ["folder_id": .string("f"), "title": .string("t"), "dry_run": .bool(true), "request_id": .string("preview")]
        let result = backend.call(name: "notes_create_note", arguments: args)
        XCTAssertEqual(result["dry_run"], .bool(true))
        XCTAssertTrue(calls.isEmpty)
        let contents = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        XCTAssertTrue(contents.isEmpty)
        XCTAssertEqual(args["dry_run"], .bool(true))
    }

    func testNULRequestIDsAreRejectedBeforeDryRunBackendOrJournal() throws {
        let backend = try runtime(mode: "read-write") { _, _, _ in .object(["ok": .bool(true)]) }
        for requestID in ["\u{0}", "prefix\u{0}", "prefix\u{0}other"] {
            for dryRun in [false, true] {
                let args: [String: JSONValue] = [
                    "folder_id": .string("f"), "title": .string("t"),
                    "request_id": .string(requestID), "dry_run": .bool(dryRun)
                ]
                let result = backend.call(name: "notes_create_note", arguments: args)
                XCTAssertEqual(result["error"]?["code"], .string("invalid_argument"))
                XCTAssertNil(result["dry_run"])
                XCTAssertTrue(calls.isEmpty)
                XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
            }
        }
    }

    func testNULRequestIDDoesNotAliasAnExistingRuntimeRequest() throws {
        let backend = try runtime(mode: "read-write") { _, _, _ in .object(["ok": .bool(true), "id": .string("original")]) }
        var args: [String: JSONValue] = ["list_id": .string("l"), "title": .string("t"), "request_id": .string("prefix")]
        XCTAssertEqual(backend.call(name: "reminders_create_reminder", arguments: args)["id"], .string("original"))

        args["request_id"] = .string("prefix\u{0}other")
        XCTAssertEqual(backend.call(name: "reminders_create_reminder", arguments: args)["error"]?["code"], .string("invalid_argument"))
        args["request_id"] = .string("prefix")
        let replay = backend.call(name: "reminders_create_reminder", arguments: args)
        XCTAssertEqual(replay["id"], .string("original"))
        XCTAssertEqual(replay["replayed"], .bool(true))
        XCTAssertEqual(calls.count, 1)
    }

    func testUpdateDestinationIsAChange() throws {
        let backend = try runtime(mode: "read-write") { _, _, _ in .object(["ok": .bool(true)]) }
        XCTAssertEqual(backend.call(name: "reminders_update_reminder", arguments: ["reminder_id": .string("r"), "list_id": .string("l")])["ok"], .bool(true))
        XCTAssertEqual(backend.call(name: "calendar_update_event", arguments: ["event_id": .string("r"), "calendar_id": .string("l")])["ok"], .bool(true))
        XCTAssertNotEqual(backend.call(name: "calendar_update_calendar", arguments: ["calendar_id": .string("l")])["ok"], .bool(true))
    }

    func testContentConflictAndRecurrenceEndRejected() throws {
        let backend = try runtime(mode: "read-write") { _, _, _ in .object(["ok": .bool(true)]) }
        XCTAssertNotEqual(backend.call(name: "notes_create_note", arguments: ["folder_id": .string("f"), "title": .string("t"), "body_html": .string("x"), "body_text": .string("x")])["ok"], .bool(true))
        XCTAssertNotEqual(backend.call(name: "notes_append_note", arguments: ["note_id": .string("n")])["ok"], .bool(true))
        XCTAssertNotEqual(backend.call(name: "reminders_create_reminder", arguments: ["list_id": .string("l"), "title": .string("t"), "recurrence": .object(["frequency": .string("daily"), "count": .int(2), "until": .string("2026-12-01")])])["ok"], .bool(true))
        XCTAssertTrue(calls.isEmpty)
    }

    func testCatalogOmitsInternalKeys() {
        let tools = publicTools()
        XCTAssertEqual(tools.count, 53)
        for tool in tools {
            XCTAssertNil(tool.object?["backend"])
            XCTAssertNil(tool.object?["access"])
        }
    }

    private static func permissionStatus(_ calendar: String = "not_determined", _ reminders: String = "not_determined") -> JSONValue {
        func entry(_ value: String) -> JSONValue {
            .object(["status": .string(value), "full_access": .bool(value == "full_access")])
        }
        return .object(["ok": .bool(true), "permissions": .object(["calendar": entry(calendar), "reminders": entry(reminders)])])
    }
}

final class PermissionSetupTests: XCTestCase {
    func testAllRequestsCalendarAndRemindersInSeparateOperations() throws {
        let harness = try Harness(statuses: [
            RuntimeTests.sharedStatus(),
            RuntimeTests.sharedStatus("full_access"),
            RuntimeTests.sharedStatus("full_access", "full_access"),
            RuntimeTests.sharedStatus("full_access", "full_access")
        ])
        let result = harness.runtime.call(name: "pome_request_access", arguments: ["domain": .string("all")])
        XCTAssertEqual(result["ok"], .bool(true))
        XCTAssertEqual(harness.requests, ["calendar", "reminders"])
        XCTAssertEqual(result["requested_domains"], .array([.string("calendar"), .string("reminders")]))
        XCTAssertEqual(result["attempts"]?.array?.compactMap { $0["requested"] }, [.bool(true), .bool(true)])
        XCTAssertEqual(harness.statusCalls, 4)
    }

    func testAlreadyGrantedDomainsDoNotRequestPermission() throws {
        let harness = try Harness(statuses: [
            RuntimeTests.sharedStatus("full_access", "full_access"),
            RuntimeTests.sharedStatus("full_access", "full_access")
        ])
        let result = harness.runtime.call(name: "pome_request_access", arguments: ["domain": .string("all")])
        XCTAssertEqual(result["ok"], .bool(true))
        XCTAssertTrue(harness.requests.isEmpty)
        for attempt in result["attempts"]?.array ?? [] {
            XCTAssertEqual(attempt["already_granted"], .bool(true))
            XCTAssertEqual(attempt["requested"], .bool(false))
        }
    }

    func testFirstDomainErrorDoesNotPreventReminders() throws {
        for code in ["permission_setup_timeout", "backend_unavailable"] {
            let harness = try Harness(statuses: [
                RuntimeTests.sharedStatus(),
                RuntimeTests.sharedStatus(),
                RuntimeTests.sharedStatus("not_determined", "full_access"),
                RuntimeTests.sharedStatus("not_determined", "full_access")
            ], failures: ["calendar": ToolError(code: code, message: "Synthetic Calendar request failure")])
            let result = harness.runtime.call(name: "pome_request_access", arguments: ["domain": .string("all")])
            XCTAssertEqual(harness.requests, ["calendar", "reminders"])
            XCTAssertEqual(result["attempts"]?.array?.first?["error"]?["code"], .string(code))
            XCTAssertEqual(result["error"]?["code"], .string("permission_setup_incomplete"))
            XCTAssertEqual(result["error"]?["missing_domains"], .array([.string("calendar")]))
        }
    }

    func testPostDomainStatusErrorDoesNotPreventReminders() throws {
        let harness = try Harness(statuses: [
            .value(RuntimeTests.sharedStatus()),
            .failure(ToolError(code: "backend_timeout", message: "Synthetic status probe failure")),
            .value(RuntimeTests.sharedStatus("full_access", "full_access")),
            .value(RuntimeTests.sharedStatus("full_access", "full_access"))
        ])
        let result = harness.runtime.call(name: "pome_request_access", arguments: ["domain": .string("all")])
        XCTAssertEqual(result["ok"], .bool(true))
        XCTAssertEqual(harness.requests, ["calendar", "reminders"])
        XCTAssertEqual(result["attempts"]?.array?.first?["status_error"]?["code"], .string("backend_timeout"))
    }

    func testDeniedDomainRequiresSettingsButOtherDomainProceeds() throws {
        for value in ["denied", "restricted"] {
            let harness = try Harness(statuses: [
                RuntimeTests.sharedStatus(value),
                RuntimeTests.sharedStatus(value, "full_access"),
                RuntimeTests.sharedStatus(value, "full_access")
            ])
            let result = harness.runtime.call(name: "pome_request_access", arguments: ["domain": .string("all")])
            XCTAssertEqual(harness.requests, ["reminders"])
            let skipped = result["attempts"]?.array?.first
            XCTAssertEqual(skipped?["requested"], .bool(false))
            XCTAssertEqual(skipped?["status"], .string(value))
            XCTAssertTrue(skipped?["action"]?.string?.contains("System Settings") == true)
            XCTAssertEqual(result["error"]?["missing_domains"], .array([.string("calendar")]))
        }
    }

    func testFinalSnapshotOverridesApparentCallbackSuccess() throws {
        let harness = try Harness(statuses: [
            RuntimeTests.sharedStatus(),
            RuntimeTests.sharedStatus("full_access"),
            RuntimeTests.sharedStatus("full_access", "full_access"),
            RuntimeTests.sharedStatus("denied", "full_access")
        ])
        let result = harness.runtime.call(name: "pome_request_access", arguments: ["domain": .string("all")])
        XCTAssertNotEqual(result["ok"], .bool(true))
        XCTAssertEqual(harness.requests, ["calendar", "reminders"])
        XCTAssertEqual(result["permissions"]?["calendar"]?["status"], .string("denied"))
        XCTAssertEqual(result["error"]?["missing_domains"], .array([.string("calendar")]))
    }

    func testMalformedInitialStatusReturnsBeforeRequests() throws {
        let invalid: [JSONValue] = [
            .null,
            .array([]),
            .object(["ok": .bool(true)]),
            .object(["ok": .bool(true), "permissions": .null]),
            .object(["ok": .bool(true), "permissions": .array([])]),
            .object(["ok": .bool(true), "permissions": .object(["calendar": .object(["status": .string("not_determined"), "full_access": .string("false")])])])
        ]
        for status in invalid {
            let harness = try Harness(statuses: [.value(status)])
            let result = harness.runtime.call(name: "pome_request_access", arguments: ["domain": .string("all")])
            XCTAssertNotEqual(result["ok"], .bool(true))
            XCTAssertEqual(result["error"]?["code"], .string("permission_status_invalid"))
            XCTAssertEqual(result["requested_domains"], .array([.string("calendar"), .string("reminders")]))
            XCTAssertEqual(result["attempts"], .array([]))
            XCTAssertTrue(harness.requests.isEmpty)
        }
    }

    func testMalformedFinalStatusPreservesAttempts() throws {
        let harness = try Harness(statuses: [
            .value(RuntimeTests.sharedStatus()),
            .value(RuntimeTests.sharedStatus("full_access")),
            .value(RuntimeTests.sharedStatus("full_access", "full_access")),
            .value(.object(["ok": .bool(true), "permissions": .null]))
        ])
        let result = harness.runtime.call(name: "pome_request_access", arguments: ["domain": .string("all")])
        XCTAssertNotEqual(result["ok"], .bool(true))
        XCTAssertEqual(result["error"]?["code"], .string("permission_status_invalid"))
        XCTAssertEqual(harness.requests, ["calendar", "reminders"])
        XCTAssertEqual(result["attempts"]?.array?.count, 2)
    }
}

final class ProtocolTests: XCTestCase {
    func testInitializeDiscoveryAndToolResults() throws {
        let server = MCPServer(runtime: try Runtime(mode: "read-only", stateDirectory: nil, backend: StaticBackend()))
        let initialized = initialize(server)
        XCTAssertEqual(initialized["result"]?["protocolVersion"], .string("2025-11-25"))
        XCTAssertEqual(initialized["result"]?["serverInfo"]?["name"], .string("pome"))
        XCTAssertEqual(initialized["result"]?["serverInfo"]?["version"], .string(pomeVersion))
        let tools = server.handle(request("tools/list"))?["result"]?["tools"]?.array ?? []
        XCTAssertEqual(tools.count, publicTools().count)
        XCTAssertTrue(tools.contains { $0["name"] == .string("pome_health") })
        XCTAssertTrue(tools.contains { $0["name"] == .string("pome_request_access") })
        XCTAssertTrue(tools.allSatisfy { $0.object?["backend"] == nil && $0.object?["access"] == nil })
        let outcome = server.handle(request("tools/call", ["name": .string("calendar_list_calendars"), "arguments": .object([:])]))?["result"]
        XCTAssertEqual(outcome?["isError"], .bool(false))
        let text = outcome?["content"]?.array?.first?["text"]?.string ?? ""
        XCTAssertEqual(JSONCodecBridge.parse(text), outcome?["structuredContent"])
    }

    func testMalformedCallsAndBatch() throws {
        let server = MCPServer(runtime: try Runtime(mode: "read-only", stateDirectory: nil, backend: StaticBackend()))
        XCTAssertNotNil(server.handle(.array([]))?["error"])
        XCTAssertNotNil(server.handle(request("tools/list"))?["error"])
        _ = initialize(server)
        XCTAssertNotNil(server.handle(request("tools/call", ["name": .string("x"), "arguments": .array([])]))?["error"])
        XCTAssertNil(server.handle(.object(["jsonrpc": .string("2.0"), "method": .string("notifications/initialized")])))
        let invalid = server.handle(request("tools/call", ["name": .string("notes_create_note"), "arguments": .object([:])]))?["result"]
        XCTAssertEqual(invalid?["isError"], .bool(true))
    }

    func testUnknownToolIsAProtocolError() throws {
        let server = MCPServer(runtime: try Runtime(mode: "read-only", stateDirectory: nil, backend: StaticBackend()))
        _ = initialize(server)
        let response = server.handle(request("tools/call", ["name": .string("not_a_tool"), "arguments": .object([:])]))
        XCTAssertNil(response?["result"])
        XCTAssertEqual(response?["error"]?["code"], .int(-32602))
        XCTAssertNotNil(server.handle(request("tools/call", ["name": .string("x"), "arguments": .array([])]))?["error"])
        let invalid = server.handle(request("tools/call", ["name": .string("notes_create_note"), "arguments": .object([:])]))?["result"]
        XCTAssertEqual(invalid?["isError"], .bool(true))
    }

    func testProtocolNegotiationDoesNotClaimModernEra() throws {
        let server = MCPServer(runtime: try Runtime(mode: "read-only", stateDirectory: nil, backend: StaticBackend()))
        XCTAssertEqual(initialize(server, "2026-07-28")["result"]?["protocolVersion"], .string("2025-11-25"))
        _ = initialize(server, "2024-11-05")
        let outcome = server.handle(request("tools/call", ["name": .string("calendar_list_calendars")]))?["result"]
        XCTAssertNil(outcome?.object?["structuredContent"])
    }

    private func request(_ method: String, _ params: [String: JSONValue] = [:]) -> JSONValue {
        .object(["jsonrpc": .string("2.0"), "id": .int(1), "method": .string(method), "params": .object(params)])
    }

    private func initialize(_ server: MCPServer, _ protocolVersion: String = "2025-11-25") -> JSONValue {
        server.handle(request("initialize", [
            "protocolVersion": .string(protocolVersion),
            "capabilities": .object([:]),
            "clientInfo": .object(["name": .string("test"), "version": .string("1")])
        ])) ?? .null
    }
}

private final class CallBox: AppleBackend, @unchecked Sendable {
    var record: ((String, String, [String: JSONValue]) -> Void)?
    var handler: ((String, String, [String: JSONValue]) throws -> JSONValue)?
    func backend(_ handler: @escaping (String, String, [String: JSONValue]) throws -> JSONValue) -> CallBox {
        self.handler = handler
        return self
    }
    func call(backend: String, operation: String, arguments: [String: JSONValue]) throws -> JSONValue {
        record?(backend, operation, arguments)
        return try handler!(backend, operation, arguments)
    }
}

private final class StaticBackend: AppleBackend, @unchecked Sendable {
    func call(backend: String, operation: String, arguments: [String: JSONValue]) throws -> JSONValue {
        .object(["ok": .bool(true)])
    }
}

private enum StatusStep {
    case value(JSONValue)
    case failure(ToolError)
}

private final class Harness {
    let runtime: Runtime
    var requests: [String] = []
    var statusCalls = 0
    fileprivate var steps: [StatusStep]
    fileprivate let failures: [String: ToolError]

    init(statuses: [JSONValue], failures: [String: ToolError] = [:]) throws {
        self.steps = statuses.map(StatusStep.value)
        self.failures = failures
        let box = Box()
        runtime = try Runtime(mode: "read-only", stateDirectory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), backend: box)
        box.harness = self
    }

    init(statuses: [StatusStep], failures: [String: ToolError] = [:]) throws {
        self.steps = statuses
        self.failures = failures
        let box = Box()
        runtime = try Runtime(mode: "read-only", stateDirectory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), backend: box)
        box.harness = self
    }

    fileprivate func next() throws -> JSONValue {
        let step = steps.removeFirst()
        switch step {
        case .value(let value): return value
        case .failure(let error): throw error
        }
    }
}

private final class Box: AppleBackend, @unchecked Sendable {
    weak var harness: Harness?
    func call(backend: String, operation: String, arguments: [String: JSONValue]) throws -> JSONValue {
        let harness = harness!
        if operation == "bridge_status" {
            harness.statusCalls += 1
            return try harness.next()
        }
        harness.requests.append(arguments["domain"]?.string ?? "")
        if let failure = harness.failures[arguments["domain"]?.string ?? ""] { throw failure }
        return .object(["ok": .bool(true), "permissions": .object([
            "calendar": .object(["status": .string("full_access"), "full_access": .bool(true)]),
            "reminders": .object(["status": .string("full_access"), "full_access": .bool(true)])
        ])])
    }
}

private extension RuntimeTests {
    static func sharedStatus(_ calendar: String = "not_determined", _ reminders: String = "not_determined") -> JSONValue {
        permissionStatus(calendar, reminders)
    }
}

private extension JSONValue {
    var string: String? { if case .string(let value) = self { return value }; return nil }
    var array: [JSONValue]? { if case .array(let value) = self { return value }; return nil }
}
