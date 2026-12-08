import XCTest
@testable import PomeCore

final class ConfigurationTests: XCTestCase {
    private var directory: URL!

    override func setUp() {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
    }

    func testExplicitModeAndStateDirectoryOverrideEnvironment() throws {
        let backend = ConfigurationBackend()
        let explicitState = directory.appendingPathComponent("explicit")
        let runtime = try Runtime(
            mode: "read-only", stateDirectory: explicitState, backend: backend,
            environment: ["POME_MODE": "full", "POME_STATE_DIR": directory.appendingPathComponent("environment").path],
            homeDirectory: directory
        )
        let blocked = runtime.call(name: "reminders_create_reminder", arguments: ["list_id": .string("l"), "title": .string("t")])
        XCTAssertEqual(blocked["error"]?["code"], .string("read_only"))
        XCTAssertTrue(backend.operations.isEmpty)
        let health = runtime.call(name: "pome_health", arguments: [:])
        XCTAssertEqual(health["mode"], .string("read-only"))
        XCTAssertEqual(health["state_directory"], .string(explicitState.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
    }

    func testEnvironmentModeRetainsWriteAndDeleteGates() throws {
        for mode in ["read-only", "read-write", "full"] {
            let backend = ConfigurationBackend()
            let runtime = try Runtime(mode: nil, stateDirectory: directory, backend: backend, environment: ["POME_MODE": mode])
            let write = runtime.call(name: "reminders_create_reminder", arguments: ["list_id": .string("l"), "title": .string("t")])
            let delete = runtime.call(name: "reminders_delete_reminder", arguments: ["reminder_id": .string("r")])
            if mode == "read-only" {
                XCTAssertEqual(write["error"]?["code"], .string("read_only"))
            } else {
                XCTAssertEqual(write["ok"], .bool(true))
            }
            if mode == "full" {
                XCTAssertEqual(delete["ok"], .bool(true))
            } else {
                XCTAssertEqual(delete["error"]?["code"], .string("delete_disabled"))
            }
            XCTAssertEqual(backend.operations.count, mode == "full" ? 2 : mode == "read-write" ? 1 : 0)
        }
    }

    func testDefaultModeAndStateUsePomeWithoutCreatingState() throws {
        let runtime = try Runtime(mode: nil, stateDirectory: nil, backend: ConfigurationBackend(), environment: [:], homeDirectory: directory)
        let health = runtime.call(name: "pome_health", arguments: [:])
        XCTAssertEqual(health["mode"], .string("read-only"))
        XCTAssertEqual(health["version"], .string(pomeVersion))
        XCTAssertEqual(health["state_directory"], .string(directory.appendingPathComponent("Library/Application Support/pome").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
    }

    func testEnvironmentStateDirectoryIsSharedWithDefaultPathHelper() throws {
        let override = directory.appendingPathComponent("custom state").path
        let environment = ["POME_STATE_DIR": override]
        XCTAssertEqual(defaultStateDirectory(environment: environment, homeDirectory: directory).path, override)
        let runtime = try Runtime(mode: nil, stateDirectory: nil, backend: ConfigurationBackend(), environment: environment, homeDirectory: directory)
        XCTAssertEqual(runtime.call(name: "pome_health", arguments: [:])["state_directory"], .string(override))
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
    }

    func testInvalidEnvironmentModeIsRejectedUnlessExplicitlyOverridden() throws {
        XCTAssertThrowsError(try Runtime(mode: nil, stateDirectory: directory, backend: ConfigurationBackend(), environment: ["POME_MODE": "invalid"])) { error in
            XCTAssertEqual((error as? ToolError)?.code, "invalid_mode")
        }
        XCTAssertNoThrow(try Runtime(mode: "read-only", stateDirectory: directory, backend: ConfigurationBackend(), environment: ["POME_MODE": "invalid"]))
    }

    func testDoctorReportsShortcutStatusWithoutCallingNotes() throws {
        XCTAssertEqual(NotesShortcutStatus.presence(in: "Starter\nPome Notes Checklists\n"), .installed)
        XCTAssertEqual(NotesShortcutStatus.presence(in: "Starter\n"), .notInstalled)
        XCTAssertEqual(NotesShortcutStatus.presence(of: "Pome Notes Tables", in: "Pome Notes Tables\n"), .installed)
        XCTAssertEqual(NotesShortcutStatus.presence(of: "Pome Notes Checklists", in: "Pome Notes Tables\n"), .notInstalled)
        let runtime = try Runtime(
            mode: "read-only", stateDirectory: directory, backend: ConfigurationBackend(),
            shortcutList: { "Morning\n" }
        )
        let health = runtime.call(name: "pome_health", arguments: [:])
        XCTAssertEqual(health["notes_automation"], .string("not_tested"))
        XCTAssertEqual(health["notes_shortcut"]?["name"], .string("Pome Notes Checklists"))
        XCTAssertEqual(health["notes_shortcut"]?["status"], .string("not_installed"))
        XCTAssertEqual(health["notes_table_shortcut"]?["name"], .string("Pome Notes Tables"))
        XCTAssertEqual(health["notes_table_shortcut"]?["status"], .string("not_installed"))
        let unknown = try Runtime(
            mode: "read-only", stateDirectory: directory, backend: ConfigurationBackend(),
            shortcutList: { nil }
        )
        let unknownHealth = unknown.call(name: "pome_health", arguments: [:])
        XCTAssertEqual(unknownHealth["notes_shortcut"]?["status"], .string("unknown"))
        XCTAssertEqual(unknownHealth["notes_table_shortcut"]?["status"], .string("unknown"))
    }
}

private final class ConfigurationBackend: AppleBackend, @unchecked Sendable {
    var operations: [String] = []

    func call(backend: String, operation: String, arguments: [String: JSONValue]) throws -> JSONValue {
        operations.append(operation)
        return .object(["ok": .bool(true)])
    }
}
