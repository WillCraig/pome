import Foundation
import EventKit
import CryptoKit
import Darwin
import AppleBridge
import PomeCore
import NotesBridge
import MapsBridge
import ContactsBridge
import MailBridge

/// In-process Calendar/Reminders calls, a fresh process for permission prompts,
/// and the embedded Notes script through osascript.
final class ProductionBackend: AppleBackend, @unchecked Sendable {
    func call(backend: String, operation: String, arguments: [String: JSONValue]) throws -> JSONValue {
        switch backend {
        case "eventkit":
            if operation == "bridge_request_access" {
                guard case .string(let domain) = arguments["domain"] else {
                    throw ToolError(code: "invalid_argument", message: "domain must be calendar, reminders, or all.")
                }
                return try requestAccess(domain: domain, timeout: 120)
            }
            return try eventKit(operation: operation, arguments: arguments, timeout: 120)
        case "notes":
            let runner = OSAscriptRunner(source: NotesScript.source)
            let invoke: (String, [String: NotesValue]) -> NotesValue = { operation, arguments in
                invokeNotes(operation: operation, arguments: arguments, runner: runner, timeout: 60)
            }
            let notesArguments = JSONCodec.notesObject(arguments)
            if ["notes_create_note", "notes_update_note", "notes_append_note"].contains(operation) {
                let shortcuts = ShortcutListing()
                return JSONCodec.fromNotes(NotesChecklistSession.perform(
                    operation: operation,
                    arguments: notesArguments,
                    invoke: invoke,
                    shortcutPresence: { shortcuts.presence(of: NotesShortcutStatus.name) },
                    runShortcut: { payload in try NotesShortcutRunner.run(payload: payload) },
                    tableShortcutPresence: { shortcuts.presence(of: NotesShortcutStatus.tableName) },
                    runTableShortcut: { payload in
                        try NotesShortcutRunner.run(payload: payload, shortcut: NotesShortcutStatus.tableName)
                    }
                ))
            }
            return JSONCodec.fromNotes(invoke(operation, notesArguments))
        case "mapkit":
            return try mapKit(operation: operation, arguments: arguments, timeout: 30)
        case "contacts":
            return try contacts(operation: operation, arguments: arguments, timeout: 30)
        case "mail":
            let runner = MailProcessRunner(runner: OSAscriptRunner(source: MailScript.source, cachePrefix: "mail"))
            var fields = arguments
            let mode: String
            if case .string(let value) = fields.removeValue(forKey: "pome_mode") {
                mode = value
            } else {
                mode = "read-only"
            }
            return jsonFromMail(invokeMail(operation: operation, arguments: mailArguments(fields), runner: runner, timeout: 120, mode: mode))
        default:
            throw ToolError(code: "backend_unavailable", message: "Unknown backend \(backend).")
        }
    }

    private func eventKit(operation: String, arguments: [String: JSONValue], timeout: TimeInterval) throws -> JSONValue {
        do {
            return try awaitMain(timeout) {
                var fields = JSONCodec.foundation(JSONValue.object(arguments)) as? [String: Any] ?? [:]
                fields["operation"] = operation
                let payload = try await Backend().execute(Request(data: fields))
                guard let value = JSONCodec.object(payload) else {
                    throw ToolError(code: "outcome_unknown", message: "The eventkit helper returned an invalid response envelope.")
                }
                return JSONValue.object(value.object!.merging(["ok": .bool(true)]) { _, new in new })
            }
        } catch let error as ToolError {
            throw error
        } catch let error as BridgeError {
            return ToolError(code: error.code, message: error.message).result()
        } catch is MainActorTimeout {
            return try timeoutResult(operation)
        } catch {
            return ToolError(code: "eventkit_error", message: error.localizedDescription).result()
        }
    }

    private func contacts(operation: String, arguments: [String: JSONValue], timeout: TimeInterval) throws -> JSONValue {
        if operation == "contacts_status" {
            return contactsStatusResult(store: ContactsStoreClient())
        }
        if operation == "contacts_request_access" {
            do {
                return try awaitMain(120) {
                    await contactsRequestAccessResult(store: ContactsStoreClient())
                }
            } catch is MainActorTimeout {
                throw ToolError(code: "permission_setup_timeout", message: "macOS contacts permission setup did not finish. No app contents were changed; review its consent prompt or Privacy & Security settings.", details: ["domain": .string("contacts")])
            }
        }
        do {
            return try awaitMain(timeout) {
                contactsResult(operation: operation, arguments: arguments, store: ContactsStoreClient())
            }
        } catch is MainActorTimeout {
            return try timeoutResult(operation)
        }
    }

    private func mapKit(operation: String, arguments: [String: JSONValue], timeout: TimeInterval) throws -> JSONValue {
        do {
            return try awaitMain(timeout) {
                await mapKitResult(operation: operation, arguments: arguments, client: MapKitClient())
            }
        } catch is MainActorTimeout {
            throw ToolError(code: "backend_timeout", message: "The Maps request timed out without returning results.")
        }
    }

    /// Calendar and Reminders prompts run in a child so one stalled system
    /// callback cannot stop the other domain. Saved TCC status is polled here.
    private func requestAccess(domain: String, timeout: TimeInterval) throws -> JSONValue {
        let process = Process()
        process.executableURL = try currentExecutableURL()
        process.arguments = ["__eventkit"]
        let input = Pipe()
        let output = Pipe()
        let errors = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errors
        do { try process.run() }
        catch {
            throw ToolError(code: "backend_unavailable", message: "Cannot start the permission helper: \(error.localizedDescription).")
        }
        let request = JSONCodec.text(.object(["operation": .string("bridge_request_access"), "domain": .string(domain)]), pretty: false)
        do {
            try input.fileHandleForWriting.write(contentsOf: Data(request.utf8))
            try input.fileHandleForWriting.close()
        } catch {
            reap(process)
            throw ToolError(code: "permission_request_failed", message: "Cannot send the \(domain) permission request to the helper. No app contents were changed.", details: ["domain": .string(domain)])
        }
        let deadline = Date().addingTimeInterval(timeout)
        defer { reap(process) }
        while true {
            let remaining = deadline.timeIntervalSinceNow
            if remaining <= 0 {
                throw ToolError(code: "permission_setup_timeout", message: "macOS \(domain) permission setup did not finish. No app contents were changed; review its consent prompt or Privacy & Security settings.", details: ["domain": .string(domain)])
            }
            if !process.isRunning {
                let data = output.fileHandleForReading.readDataToEndOfFile()
                var result = try decodeChild(data, status: process.terminationStatus)
                result = adding(result, key: "permission_resolution", value: .string("callback"))
                return result
            }
            if let entry = authorizationEntry(domain), entry.terminal {
                let status = try eventKit(operation: "bridge_status", arguments: [:], timeout: min(5, max(0.01, remaining)))
                return adding(status, key: "permission_resolution", value: .string("authorization_status"))
            }
            Thread.sleep(forTimeInterval: min(0.2, remaining))
        }
    }

    private func authorizationEntry(_ domain: String) -> (terminal: Bool, full: Bool)? {
        let entity: EKEntityType
        switch domain {
        case "calendar": entity = .event
        case "reminders": entity = .reminder
        default: return nil
        }
        let status = EKEventStore.authorizationStatus(for: entity)
        switch status {
        case .fullAccess: return (true, true)
        case .denied, .restricted: return (true, false)
        default: return (false, false)
        }
    }

    private func decodeChild(_ data: Data, status: Int32) throws -> JSONValue {
        guard let value = JSONCodec.parse(data), case .object(let object) = value, case .bool = object["ok"] else {
            throw ToolError(code: "outcome_unknown", message: "The eventkit helper did not return valid JSON (exit \(status)). Inspect the app before retrying a write.")
        }
        if status != 0, object["ok"] == .bool(true) {
            throw ToolError(code: "outcome_unknown", message: "The eventkit helper failed after producing a success response.")
        }
        return value
    }

    private func adding(_ value: JSONValue, key: String, value insertion: JSONValue) -> JSONValue {
        guard case .object(var object) = value else { return value }
        object[key] = insertion
        return .object(object)
    }

    private func timeoutResult(_ operation: String) throws -> JSONValue {
        if operation == "bridge_status" || operationHasReadAccess(operation) {
            throw ToolError(code: "backend_timeout", message: "The Apple app read timed out without returning results.")
        }
        throw ToolError(code: "outcome_unknown", message: "The Apple app operation timed out. Its write may have completed; inspect the app before retrying.")
    }

    private func reap(_ process: Process) {
        guard process.isRunning else { return }
        process.terminate()
        let grace = Date().addingTimeInterval(5)
        while process.isRunning && Date() < grace { Thread.sleep(forTimeInterval: 0.05) }
        if process.isRunning { kill(process.processIdentifier, SIGKILL) }
    }
}

private struct AuthorizationView {
    let terminal: Bool
}

private func operationHasReadAccess(_ operation: String) -> Bool {
    guard case .object(let tool) = publicTools().first(where: { value in
        guard case .object(let object) = value, case .string(let name) = object["name"] else { return false }
        return name == operation
    }) else { return false }
    guard case .object(let annotations) = tool["annotations"], case .bool(let readOnly) = annotations["readOnlyHint"] else { return false }
    return readOnly
}

struct OSAscriptRunner: NotesScriptRunning {
    let source: String
    var cachePrefix: String = "notes"

    func run(payload: String, timeout: TimeInterval) throws -> String {
        let compiled = try compiledScript()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = [compiled.path]
        let input = Pipe()
        let output = Pipe()
        let errors = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errors
        let capturedOut = PipeCapture(output.fileHandleForReading)
        let capturedErr = PipeCapture(errors.fileHandleForReading)
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        do { try process.run() }
        catch { throw NotesScriptFailure(kind: .failedToStart) }
        do {
            try input.fileHandleForWriting.write(contentsOf: Data(payload.utf8))
            try input.fileHandleForWriting.close()
        } catch {
            process.terminate()
            throw NotesScriptFailure(kind: .failedToStart)
        }
        if finished.wait(timeout: .now() + timeout) == .timedOut {
            process.terminate()
            if finished.wait(timeout: .now() + 2) == .timedOut {
                kill(process.processIdentifier, SIGKILL)
                _ = finished.wait(timeout: .now() + 2)
            }
            capturedOut.finish(within: 2)
            capturedErr.finish(within: 2)
            throw NotesScriptFailure(kind: .timedOut)
        }
        capturedOut.finish()
        capturedErr.finish()
        if process.terminationStatus != 0 {
            let stderr = String(data: capturedErr.data, encoding: .utf8) ?? ""
            throw NotesScriptFailure(kind: .process(exitCode: process.terminationStatus, stderr: stderr))
        }
        guard let text = String(data: capturedOut.data, encoding: .utf8) else {
            throw NotesScriptFailure(kind: .invalidOutput)
        }
        return text
    }

    private func compiledScript() throws -> URL {
        let digest = SHA256.hash(data: Data(source.utf8)).map { String(format: "%02x", $0) }.joined()
        let directory = defaultStateDirectory()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        let script = directory.appendingPathComponent("\(cachePrefix)-\(digest).scpt")
        if FileManager.default.fileExists(atPath: script.path) { return script }
        let sourceURL = directory.appendingPathComponent("\(cachePrefix)-\(digest).applescript")
        try source.write(to: sourceURL, atomically: true, encoding: .utf8)
        let compiler = Process()
        compiler.executableURL = URL(fileURLWithPath: "/usr/bin/osacompile")
        compiler.arguments = ["-o", script.path, sourceURL.path]
        try compiler.run()
        compiler.waitUntilExit()
        try? FileManager.default.removeItem(at: sourceURL)
        guard compiler.terminationStatus == 0, FileManager.default.fileExists(atPath: script.path) else {
            throw NotesScriptFailure(kind: .failedToStart)
        }
        return script
    }
}

private struct MailProcessRunner: MailScriptRunning {
    let runner: OSAscriptRunner

    func run(payload: String, timeout: TimeInterval) throws -> String {
        do {
            return try runner.run(payload: payload, timeout: timeout)
        } catch let failure as NotesScriptFailure {
            throw MailScriptFailure(kind: Self.mailKind(failure.kind))
        }
    }

    private static func mailKind(_ kind: NotesScriptFailure.Kind) -> MailScriptFailure.Kind {
        switch kind {
        case .timedOut: return .timedOut
        case .failedToStart: return .failedToStart
        case .process(let code, let stderr): return .process(exitCode: code, stderr: stderr)
        case .invalidOutput: return .invalidOutput
        }
    }
}

/// One `shortcuts list` for both shortcut names. The process is not started until a placeholder needs it.
private final class ShortcutListing: @unchecked Sendable {
    private var loaded = false
    private var output: String?

    func presence(of name: String) -> NotesShortcutPresence {
        if !loaded {
            output = NotesShortcutStatus.systemList()
            loaded = true
        }
        guard let output else { return .unknown }
        return NotesShortcutStatus.presence(of: name, in: output)
    }
}

private extension JSONValue {
    var object: [String: JSONValue]? {
        if case .object(let value) = self { return value }
        return nil
    }
}

private extension JSONCodec {
    static func notesObject(_ arguments: [String: JSONValue]) -> [String: NotesValue] {
        var result: [String: NotesValue] = [:]
        for (key, value) in arguments { result[key] = notes(value) }
        return result
    }
}
