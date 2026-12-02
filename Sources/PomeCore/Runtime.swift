import Foundation

/// Chooses one store for both retry protection and cached supporting files.
public func defaultStateDirectory(
    environment: [String: String] = ProcessInfo.processInfo.environment,
    homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
) -> URL {
    if let override = environment["POME_STATE_DIR"] {
        return URL(fileURLWithPath: override, isDirectory: true)
    }
    return homeDirectory.appendingPathComponent("Library/Application Support/pome", isDirectory: true)
}

private let safePreflightErrors: Set<String> = [
    "invalid_argument", "access_required", "not_found", "read_only", "scope_denied", "unsupported", "not_built", "backend_unavailable", "macos_required",
    "INVALID_ARGUMENT", "UNKNOWN_OPERATION", "NOT_FOUND", "AUTOMATION_DENIED", "APP_UNAVAILABLE", "PLATFORM_UNSUPPORTED",
    "CONFLICT", "LOCKED_NOTE", "SHARED_CONTENT", "UNSUPPORTED_CONTENT", "UNSUPPORTED_OPERATION"
]

public final class Runtime: @unchecked Sendable {
    private let mode: String
    private let stateDirectory: URL
    private let backend: any AppleBackend
    private let shortcutList: @Sendable () -> String?

    public init(
        mode: String?, stateDirectory: URL?, backend: any AppleBackend,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        shortcutList: @escaping @Sendable () -> String? = { NotesShortcutStatus.systemList() }
    ) throws {
        let resolved = mode ?? environment["POME_MODE"] ?? "read-only"
        guard resolved == "read-only" || resolved == "read-write" || resolved == "full" else {
            throw ToolError(code: "invalid_mode", message: "Mode must be one of read-only, read-write, full.")
        }
        self.mode = resolved
        self.stateDirectory = stateDirectory ?? defaultStateDirectory(environment: environment, homeDirectory: homeDirectory)
        self.backend = backend
        self.shortcutList = shortcutList
    }

    public func call(name: String, arguments: [String: JSONValue]) -> JSONValue {
        do {
            guard let tool = toolDefinition(name) else {
                throw ToolError(code: "unknown_tool", message: "Unknown tool: \(name).")
            }
            try validate(.object(arguments), schema: tool.schema)
            try semanticValidation(name: name, arguments: arguments)
            if tool.access == "write" && mode == "read-only" {
                throw ToolError(code: "read_only", message: "Routine changes require POME_MODE=read-write or --mode read-write.")
            }
            if tool.access == "delete" && mode != "full" {
                throw ToolError(code: "delete_disabled", message: "Deletes require POME_MODE=full or --mode full and explicit user intent.")
            }
            if tool.access == "send" && mode != "full" {
                throw ToolError(code: "send_disabled", message: "Sending mail requires POME_MODE=full or --mode full and explicit user intent.")
            }
            if let denial = scopeDenial(tool: name, arguments: arguments, state: loadScopeFile(in: stateDirectory)) {
                throw ToolError(
                    code: "scope_denied",
                    message: denial.message,
                    details: ["tool": .string(name), "id": .string(denial.id)]
                )
            }
            var args = arguments
            let dryRun = args.removeValue(forKey: "dry_run") == .bool(true)
            let requestID = args.removeValue(forKey: "request_id")?.string
            if dryRun {
                return .object([
                    "ok": .bool(true),
                    "dry_run": .bool(true),
                    "tool": .string(name),
                    "arguments": .object(args),
                    "validation": .string("schema and mode only; target existence, permissions, and native constraints are not checked")
                ])
            }
            if name == "pome_health" { return health() }
            if name == "pome_request_access" {
                return requestAccess(domain: args["domain"]?.string ?? "all")
            }
            var journal: Journal?
            if let requestID {
                journal = try Journal(directory: stateDirectory)
                if let cached = try journal?.reserve(requestID: requestID, fingerprint: fingerprint(name: name, arguments: args)) {
                    return cached
                }
            }
            var result: JSONValue
            do {
                var invocation = args
                if tool.backend == "mail" {
                    invocation["pome_mode"] = .string(mode)
                }
                result = try backend.call(backend: tool.backend, operation: name, arguments: invocation)
            } catch let error as ToolError {
                result = error.result()
            }
            if (tool.access == "write" || tool.access == "delete" || tool.access == "send") && result["ok"] != .bool(true) {
                let code = result["error"]?["code"]?.string
                if code != "outcome_unknown" && !safePreflightErrors.contains(code ?? "") {
                    result = ToolError(
                        code: "outcome_unknown",
                        message: "The backend reported a write failure whose effect is uncertain. Inspect the target before retrying.",
                        details: ["backend_error": result["error"] ?? .object([:])]
                    ).result()
                }
            }
            if let journal, let requestID, result["error"]?["code"]?.string != "outcome_unknown" {
                try journal.finish(requestID: requestID, result: result, retryable: result["ok"] != .bool(true))
            }
            return result
        } catch let error as ToolError {
            return error.result()
        } catch is CocoaError {
            return ToolError(code: "local_state_error", message: "Local state is unavailable. If a write was already started, inspect its target before retrying.").result()
        } catch {
            return ToolError(code: "outcome_unknown", message: "An unexpected error interrupted execution. Inspect the app before retrying a write.").result()
        }
    }

    private func health() -> JSONValue {
        var permission: JSONValue
        do { permission = try backend.call(backend: "eventkit", operation: "bridge_status", arguments: [:]) }
        catch let error as ToolError { permission = error.result() }
        catch { permission = ToolError(code: "eventkit_error", message: error.localizedDescription).result() }
        if let contacts = try? backend.call(backend: "contacts", operation: "contacts_status", arguments: [:]),
           let entry = contacts["permissions"]?.object?["contacts"] {
            var object = permission.object ?? [:]
            var permissions = object["permissions"]?.object ?? [:]
            permissions["contacts"] = entry
            object["permissions"] = .object(permissions)
            permission = .object(object)
        }
        let listed = shortcutList()
        return .object([
            "ok": .bool(true),
            "version": .string(pomeVersion),
            "mode": .string(mode),
            "platform": .string("Darwin"),
            "native_built": .bool(true),
            "notes_script_present": .bool(true),
            "notes_automation": .string("not_tested"),
            "mail_script_present": .bool(true),
            "mail_automation": .string("not_tested"),
            "notes_shortcut": shortcutHealth(name: NotesShortcutStatus.name, listed: listed),
            "notes_table_shortcut": shortcutHealth(name: NotesShortcutStatus.tableName, listed: listed),
            "permission_status": permission,
            "tool_count": .int(Int64(loadCatalog().count)),
            "state_directory": .string(stateDirectory.path),
            "scope": scopeReport(loadScopeFile(in: stateDirectory)),
            "transport": .string("stdio (initialize/2025-11-25)"),
            "icloud_sync_verified": .bool(false),
            "limitations": .array([
                "App data is read from this Mac; cloud propagation is not observable here.",
                "Notes Automation access is not tested by doctor. The first Notes command may ask the app that launched pm for permission to control Notes.",
                "Mail Automation access is not tested by doctor. The first Mail command may ask the app that launched pm for permission to control Mail. doctor does not read or send mail.",
                "Native checklist circles are an optional shortcut. pm setup notes-shortcut opens Shortcuts once to import it. doctor only runs shortcuts list.",
                "Native Notes tables are an optional shortcut. pm setup notes-tables-shortcut opens Shortcuts once to import it. doctor only runs shortcuts list.",
                "No Reminders tags/subtasks or Calendar invitation mutation; see docs/CAPABILITIES.md."
            ].map(JSONValue.string))
        ])
    }

    private func shortcutHealth(name: String, listed: String?) -> JSONValue {
        let status: NotesShortcutPresence
        if let listed {
            status = NotesShortcutStatus.presence(of: name, in: listed)
        } else {
            status = .unknown
        }
        return .object([
            "name": .string(name),
            "status": .string(status.rawValue)
        ])
    }

    private func requestAccess(domain: String) -> JSONValue {
        let domains = domain == "all" ? ["calendar", "reminders"] : [domain]
        let requested = JSONValue.array(domains.map(JSONValue.string))
        var status = readPermissionStatus(domains)
        guard status["ok"] == .bool(true) else {
            return merging(status, ["requested_domains": requested, "attempts": .array([])])
        }
        var attempts: [JSONValue] = []
        for selected in domains {
            guard let entry = try? permissionEntry(status, selected) else {
                return merging(status, ["requested_domains": requested, "attempts": .array(attempts)])
            }
            if entry["full_access"] == .bool(true) {
                attempts.append(.object(["domain": .string(selected), "already_granted": .bool(true), "requested": .bool(false)]))
                continue
            }
            if let name = entry["status"]?.string, name == "denied" || name == "restricted" {
                attempts.append(.object([
                    "domain": .string(selected), "requested": .bool(false), "status": .string(name),
                    "action": .string("Review this domain in System Settings > Privacy & Security.")
                ]))
                continue
            }
            let outcome: JSONValue
            do {
                if selected == "contacts" {
                    outcome = try backend.call(backend: "contacts", operation: "contacts_request_access", arguments: ["domain": .string(selected)])
                } else {
                    outcome = try backend.call(backend: "eventkit", operation: "bridge_request_access", arguments: ["domain": .string(selected)])
                }
            }
            catch let error as ToolError { outcome = error.result() }
            catch { outcome = ToolError(code: "permission_request_failed", message: "Native permission request failed.").result() }
            var attempt: [String: JSONValue] = ["domain": .string(selected), "requested": .bool(true)]
            if outcome["ok"] != .bool(true) {
                attempt["error"] = outcome["error"] ?? .object(["code": .string("permission_request_failed"), "message": .string("Native permission request failed.")])
            } else if let resolution = outcome["permission_resolution"] {
                attempt["resolved_via"] = resolution
            }
            let fresh = readPermissionStatus(domains)
            if fresh["ok"] == .bool(true) { status = fresh }
            else if let error = fresh["error"] { attempt["status_error"] = error }
            attempts.append(.object(attempt))
        }
        let finalStatus = readPermissionStatus(domains)
        if finalStatus["ok"] != .bool(true) {
            return merging(finalStatus, ["requested_domains": requested, "attempts": .array(attempts)])
        }
        let missing = domains.filter { (try? permissionEntry(finalStatus, $0))?["full_access"] != .bool(true) }
        var result = merging(finalStatus, ["requested_domains": requested, "attempts": .array(attempts)])
        if !missing.isEmpty, var object = result.object {
            object["ok"] = .bool(false)
            object["error"] = .object([
                "code": .string("permission_setup_incomplete"),
                "message": .string("Full access is still unavailable for: \(missing.joined(separator: ", ")). Review the macOS consent prompt or System Settings > Privacy & Security."),
                "missing_domains": .array(missing.map(JSONValue.string))
            ])
            result = .object(object)
        }
        return result
    }

    private func readPermissionStatus(_ domains: [String]) -> JSONValue {
        do {
            var status: JSONValue
            if domains == ["contacts"] {
                status = try backend.call(backend: "contacts", operation: "contacts_status", arguments: [:])
            } else {
                status = try backend.call(backend: "eventkit", operation: "bridge_status", arguments: [:])
                if domains.contains("contacts") {
                    let contacts = try backend.call(backend: "contacts", operation: "contacts_status", arguments: [:])
                    if let entry = contacts["permissions"]?.object?["contacts"],
                       var object = status.object, var permissions = object["permissions"]?.object {
                        permissions["contacts"] = entry
                        object["permissions"] = .object(permissions)
                        status = .object(object)
                    }
                }
            }
            guard status.object?["ok"]?.bool != nil else {
                throw ToolError(code: "permission_status_invalid", message: "The native helper did not return a valid permission status.")
            }
            if status["ok"] == .bool(true) {
                for domain in domains { _ = try permissionEntry(status, domain) }
            }
            return status
        } catch let error as ToolError {
            return error.result()
        } catch {
            return ToolError(code: "permission_status_invalid", message: "The native helper did not return a valid permission status.").result()
        }
    }

    private func permissionEntry(_ status: JSONValue, _ domain: String) throws -> [String: JSONValue] {
        guard let entry = status["permissions"]?.object?[domain]?.object,
              case .string = entry["status"], case .bool = entry["full_access"] else {
            throw ToolError(code: "permission_status_invalid", message: "The native helper did not return a valid permission status.")
        }
        return entry
    }

    private func merging(_ value: JSONValue, _ extra: [String: JSONValue]) -> JSONValue {
        var object = value.object ?? [:]
        for (key, item) in extra { object[key] = item }
        return .object(object)
    }
}

private extension JSONValue {
    var string: String? { if case .string(let value) = self { return value }; return nil }
    var bool: Bool? { if case .bool(let value) = self { return value }; return nil }
}
