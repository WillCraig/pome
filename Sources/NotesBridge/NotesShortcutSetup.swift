import Foundation
import PomeCore

public enum NotesShortcutSetup {
    public static func shortcutFile(in directory: URL) -> URL {
        directory.appendingPathComponent("\(NotesShortcutStatus.name).shortcut")
    }

    /// Writes the bundled shortcut and asks `open` to show it. Shortcuts.app is the importer.
    /// Does not run the shortcut and does not send a Notes Apple Event.
    public static func prepareImport(directory: URL, open: (URL) throws -> Void) throws -> URL {
        try write(
            named: "\(NotesShortcutStatus.name).shortcut",
            plist: NotesShortcut.bundledPlist,
            directory: directory,
            open: open
        )
    }

    public static func prepareTableImport(directory: URL, open: (URL) throws -> Void) throws -> URL {
        try write(
            named: "\(NotesShortcutStatus.tableName).shortcut",
            plist: NotesTableShortcut.bundledPlist,
            directory: directory,
            open: open
        )
    }

    private static func write(named name: String, plist: String, directory: URL, open: (URL) throws -> Void) throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        let file = directory.appendingPathComponent(name)
        try plist.write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        try open(file)
        return file
    }
}
