import Foundation

/// Whether the user library contains the bundled Notes checklist shortcut.
/// `shortcuts list` is read-only and does not open Shortcuts.app.
public enum NotesShortcutPresence: String, Equatable, Sendable {
    case installed
    case notInstalled = "not_installed"
    case unknown
}

public enum NotesShortcutStatus {
    public static let name = "Pome Notes Checklists"
    public static let tableName = "Pome Notes Tables"

    public static func presence(of name: String, in listOutput: String) -> NotesShortcutPresence {
        let names = listOutput.split(whereSeparator: \.isNewline).map {
            $0.trimmingCharacters(in: .whitespaces)
        }
        return names.contains(name) ? .installed : .notInstalled
    }

    public static func presence(in listOutput: String) -> NotesShortcutPresence {
        presence(of: name, in: listOutput)
    }

    /// `nil` means `shortcuts list` did not finish. An empty string is a successful list with no shortcuts.
    public static func systemList() -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
        process.arguments = ["list"]
        let output = Pipe()
        let errors = Pipe()
        process.standardOutput = output
        process.standardError = errors
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        do { try process.run() }
        catch { return nil }
        if finished.wait(timeout: .now() + 5) == .timedOut {
            process.terminate()
            _ = finished.wait(timeout: .now() + 1)
            return nil
        }
        guard process.terminationStatus == 0 else { return nil }
        return String(data: output.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)
    }

    public static func currentPresence(of name: String) -> NotesShortcutPresence {
        guard let output = systemList() else { return .unknown }
        return presence(of: name, in: output)
    }

    public static func currentPresence() -> NotesShortcutPresence {
        currentPresence(of: name)
    }

    public static func currentTablePresence() -> NotesShortcutPresence {
        currentPresence(of: tableName)
    }
}
