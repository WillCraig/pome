import Foundation
import Darwin
import SQLite3

final class Journal {
    private let path: String

    init(directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        let file = directory.appendingPathComponent("requests.sqlite3")
        try createNonTruncatingFile(at: file.path)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        path = file.path
        let database = try open()
        defer { sqlite3_close(database) }
        try exec(database, "CREATE TABLE IF NOT EXISTS requests (request_id TEXT PRIMARY KEY, fingerprint TEXT NOT NULL, status TEXT NOT NULL, result TEXT, created REAL NOT NULL)")
    }

    func reserve(requestID: String, fingerprint: String) throws -> JSONValue? {
        try validateRequestID(requestID)
        let database = try open()
        defer { sqlite3_close(database) }
        try exec(database, "BEGIN IMMEDIATE")
        do {
            if let row = try row(database, requestID) {
                if row.fingerprint != fingerprint {
                    try exec(database, "ROLLBACK")
                    throw ToolError(code: "request_id_conflict", message: "This request_id was used with different arguments. Use a new key for a new action.")
                }
                if row.status == "retryable" {
                    try exec(database, "UPDATE requests SET status='pending', result=NULL WHERE request_id='\(escape(requestID))'")
                    try exec(database, "COMMIT")
                    return nil
                }
                if row.status != "done" {
                    try exec(database, "ROLLBACK")
                    throw ToolError(code: "outcome_unknown", message: "This request is pending or had an unknown outcome. Inspect the target app before deciding whether another action is needed.", details: ["request_id": .string(requestID)])
                }
                try exec(database, "COMMIT")
                guard let stored = row.result.flatMap({ JSONCodecBridge.parse($0) })?.object else {
                    throw ToolError(code: "outcome_unknown", message: "The stored request result could not be read.", details: ["request_id": .string(requestID)])
                }
                var replay = stored
                replay["replayed"] = .bool(true)
                return .object(replay)
            }
            try exec(database, "INSERT INTO requests VALUES ('\(escape(requestID))', '\(fingerprint)', 'pending', NULL, \(Date().timeIntervalSince1970))")
            try exec(database, "COMMIT")
            return nil
        } catch {
            sqlite3_exec(database, "ROLLBACK", nil, nil, nil)
            throw error
        }
    }

    func finish(requestID: String, result: JSONValue, retryable: Bool) throws {
        try validateRequestID(requestID)
        let database = try open()
        defer { sqlite3_close(database) }
        let status = retryable ? "retryable" : "done"
        let sql = "UPDATE requests SET status=?, result=? WHERE request_id=?"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK else {
            throw CocoaError(.fileWriteUnknown)
        }
        defer { sqlite3_finalize(statement) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_text(statement, 1, status, -1, transient)
        sqlite3_bind_text(statement, 2, canonicalJSON(result), -1, transient)
        sqlite3_bind_text(statement, 3, requestID, -1, transient)
        guard sqlite3_step(statement) == SQLITE_DONE else { throw CocoaError(.fileWriteUnknown) }
    }

    private func open() throws -> OpaquePointer {
        var database: OpaquePointer?
        guard sqlite3_open(path, &database) == SQLITE_OK, let database else { throw CocoaError(.fileReadUnknown) }
        sqlite3_busy_timeout(database, 10_000)
        return database
    }

    private func exec(_ database: OpaquePointer, _ sql: String) throws {
        guard sqlite3_exec(database, sql, nil, nil, nil) == SQLITE_OK else { throw CocoaError(.fileWriteUnknown) }
    }

    private func row(_ database: OpaquePointer, _ requestID: String) throws -> (fingerprint: String, status: String, result: String?)? {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, "SELECT fingerprint, status, result FROM requests WHERE request_id=?", -1, &statement, nil) == SQLITE_OK else {
            throw CocoaError(.fileReadUnknown)
        }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_text(statement, 1, requestID, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        guard sqlite3_step(statement) == SQLITE_ROW else { return nil }
        let fingerprint = String(cString: sqlite3_column_text(statement, 0))
        let status = String(cString: sqlite3_column_text(statement, 1))
        let result = sqlite3_column_type(statement, 2) == SQLITE_NULL ? nil : String(cString: sqlite3_column_text(statement, 2))
        return (fingerprint, status, result)
    }

    private func escape(_ value: String) -> String { value.replacingOccurrences(of: "'", with: "''") }
}

func createNonTruncatingFile(at path: String) throws {
    let fd = path.withCString { Darwin.open($0, O_CREAT | O_RDWR | O_CLOEXEC, 0o600) }
    guard fd >= 0 else { throw CocoaError(.fileWriteUnknown) }
    defer { _ = Darwin.close(fd) }
    guard Darwin.fchmod(fd, 0o600) == 0 else { throw CocoaError(.fileWriteUnknown) }
}

enum JSONCodecBridge {
    static func parse(_ text: String) -> JSONValue? {
        guard let data = text.data(using: .utf8) else { return nil }
        return jsonValue(parsing: data)
    }

    static func value(from any: Any) -> JSONValue? {
        jsonValue(from: any)
    }
}
