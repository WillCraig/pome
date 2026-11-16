import Foundation
import NotesBridge
import PomeCore

/// Runs the installed shortcut. The process arguments are the shortcut name and file paths.
/// Note text stays in the input file. This does not open Shortcuts.app and does not touch NoteStore.sqlite.
enum NotesShortcutRunner {
    static func run(payload: String, shortcut name: String = NotesShortcutStatus.name) throws {
        let directory = FileManager.default.temporaryDirectory
        let input = directory.appendingPathComponent("pome-shortcut-\(UUID().uuidString).txt")
        let output = directory.appendingPathComponent("pome-shortcut-\(UUID().uuidString).out")
        try payload.write(to: input, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: input.path)
        defer {
            try? FileManager.default.removeItem(at: input)
            try? FileManager.default.removeItem(at: output)
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
        process.arguments = [
            "run", name,
            "--input-path", input.path,
            "--output-path", output.path,
            "--output-type", "public.plain-text"
        ]
        let errors = Pipe()
        process.standardOutput = Pipe()
        process.standardError = errors
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        do { try process.run() }
        catch { throw NotesShortcutFailure(message: "Could not start shortcuts.") }
        if finished.wait(timeout: .now() + 45) == .timedOut {
            process.terminate()
            _ = finished.wait(timeout: .now() + 2)
            throw NotesShortcutFailure(message: "shortcuts run timed out.")
        }
        let outputText = (try? String(contentsOf: output, encoding: .utf8)) ?? ""
        let errorText = String(data: errors.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        if let message = NotesShortcut.failureMessage(exitCode: process.terminationStatus, output: outputText, errorText: errorText) {
            throw NotesShortcutFailure(message: message)
        }
    }
}
