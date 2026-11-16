import Foundation
import PomeCore

public enum NotesChecklistSession {
    public static func perform(
        operation: String,
        arguments: [String: NotesValue],
        invoke: (String, [String: NotesValue]) -> NotesValue,
        shortcutPresence: () -> NotesShortcutPresence,
        runShortcut: (String) throws -> Void,
        tableShortcutPresence: () -> NotesShortcutPresence = { .notInstalled },
        runTableShortcut: (String) throws -> Void = { _ in }
    ) -> NotesValue {
        guard ["notes_create_note", "notes_update_note", "notes_append_note"].contains(operation) else {
            return invoke(operation, arguments)
        }
        guard let bodyHTML = resolvedBody(arguments) else {
            return invoke(operation, arguments)
        }
        let plan = NotesPlaceholder.plan(html: bodyHTML)
        guard !plan.items.isEmpty || !plan.tables.isEmpty else {
            return invoke(operation, arguments)
        }
        let checklistPresence = plan.items.isEmpty ? NotesShortcutPresence.notInstalled : shortcutPresence()
        let tablePresence = plan.tables.isEmpty ? NotesShortcutPresence.notInstalled : tableShortcutPresence()
        let convertChecklists = checklistPresence == .installed
        let convertTables = tablePresence == .installed
        if !convertChecklists && !convertTables {
            var response = invoke(operation, arguments)
            if !plan.items.isEmpty {
                response = attach(response, key: "checklist_conversion", checklistReport(
                    status: "placeholders_retained",
                    reason: retainedReason(checklistPresence),
                    count: plan.items.count,
                    message: checklistRetainedMessage(checklistPresence)
                ))
            }
            if !plan.tables.isEmpty {
                response = attach(response, key: "table_conversion", tableReport(
                    status: "placeholders_retained",
                    reason: retainedReason(tablePresence),
                    count: plan.tables.count,
                    message: tableRetainedMessage(tablePresence)
                ))
            }
            return response
        }
        return convert(
            operation: operation,
            arguments: arguments,
            bodyHTML: bodyHTML,
            plan: plan,
            convertChecklists: convertChecklists,
            convertTables: convertTables,
            checklistPresence: checklistPresence,
            tablePresence: tablePresence,
            invoke: invoke,
            runShortcut: runShortcut,
            runTableShortcut: runTableShortcut
        )
    }

    private static func convert(
        operation: String,
        arguments: [String: NotesValue],
        bodyHTML: String,
        plan: NotesPlaceholder.Plan,
        convertChecklists: Bool,
        convertTables: Bool,
        checklistPresence: NotesShortcutPresence,
        tablePresence: NotesShortcutPresence,
        invoke: (String, [String: NotesValue]) -> NotesValue,
        runShortcut: (String) throws -> Void,
        runTableShortcut: (String) throws -> Void
    ) -> NotesValue {
        let isAppend = operation == "notes_append_note"
        var rollback: String?
        if isAppend {
            guard let noteID = arguments["note_id"]?.string else {
                return invoke(operation, arguments)
            }
            let current = invoke("notes_get_note", ["note_id": .string(noteID)])
            if current["ok"] != .bool(true) { return current }
            if let refused = refusal(current) { return refused }
            guard let title = current["data"]?["title"]?.string,
                  let stored = current["data"]?["body_html"]?.string,
                  let previous = NotesPlaceholder.rollbackBody(storedHTML: stored, title: title) else {
                return failure(
                    "INVALID_RESPONSE",
                    "The note HTML did not start with its title, so placeholder conversion did not change it."
                )
            }
            rollback = previous
            if plan.prefixHTML.isEmpty {
                var rewrite = bodyArguments([
                    "note_id": .string(noteID),
                    "title": .string(title)
                ], html: previous)
                if let expected = arguments["expected_modified"] { rewrite["expected_modified"] = expected }
                let checked = invoke("notes_update_note", rewrite)
                if checked["ok"] != .bool(true) { return checked }
            }
        }

        let firstArguments: [String: NotesValue]? = (isAppend && plan.prefixHTML.isEmpty)
            ? nil
            : bodyArguments(arguments, html: plan.prefixHTML)
        let first: NotesValue
        if let firstArguments {
            first = invoke(operation, firstArguments)
            if first["ok"] != .bool(true) { return first }
        } else if let noteID = arguments["note_id"]?.string {
            first = invoke("notes_get_note", ["note_id": .string(noteID)])
            if first["ok"] != .bool(true) { return first }
        } else {
            return failure("INVALID_RESPONSE", "Placeholder conversion did not receive a note id.")
        }

        guard let noteID = first["data"]?["id"]?.string ?? arguments["note_id"]?.string,
              !noteID.isEmpty,
              !noteID.contains("\n"),
              !noteID.contains("\r"),
              !noteID.contains("\u{0}"),
              let title = first["data"]?["title"]?.string ?? arguments["title"]?.string,
              !title.isEmpty else {
            return restore(
                noteID: first["data"]?["id"]?.string ?? arguments["note_id"]?.string,
                title: first["data"]?["title"]?.string ?? arguments["title"]?.string,
                bodyHTML: isAppend ? rollback : bodyHTML,
                invoke: invoke,
                plan: plan,
                checklistSteps: 0,
                tableSteps: 0,
                message: "The note id could not be passed to the shortcut as one line. Placeholder lines were kept when the previous body was still available."
            )
        }

        var latest = first
        var checklistSteps = 0
        var tableSteps = 0
        func appendFragment(_ html: String) throws {
            let trimmed = html.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { return }
            let appended = invoke("notes_append_note", [
                "note_id": .string(noteID),
                "body_html": .string(trimmed)
            ])
            if appended["ok"] != .bool(true) {
                throw NotesShortcutFailure(message: "AppleScript could not append the HTML that follows a checklist or table.")
            }
            latest = appended
        }
        do {
            for step in plan.following {
                switch step {
                case .shortcut(let text, let kind, let state):
                    if !convertChecklists {
                        let html = kind == "checklist"
                            ? NotesPlaceholder.placeholderDiv(text: text, checked: state == "checked")
                            : "<div>\(NotesPlaceholder.escape(text))</div>"
                        try appendFragment(html)
                    } else {
                        if text.contains("\n") || text.contains("\u{0}") {
                            throw NotesShortcutFailure(message: "A checklist line contained a newline.")
                        }
                        checklistSteps += 1
                        try runShortcut(NotesPlaceholder.payload(noteID: noteID, text: text, kind: kind, state: state))
                    }
                case .table(let csv, let placeholderHTML):
                    if !convertTables {
                        try appendFragment(placeholderHTML)
                    } else {
                        if csv.contains("\u{0}") || csv.contains(NotesTable.rowSeparator) {
                            throw NotesShortcutFailure(message: "A table cell contained a character the shortcut uses as a row break.")
                        }
                        tableSteps += 1
                        try runTableShortcut(NotesTable.payload(noteID: noteID, csv: csv))
                    }
                case .appendHTML(let html):
                    try appendFragment(html)
                }
            }
        } catch {
            let detail = (error as? NotesShortcutFailure)?.message
                ?? "The shortcut did not finish."
            return restore(
                noteID: noteID,
                title: title,
                bodyHTML: isAppend ? rollback : bodyHTML,
                invoke: invoke,
                plan: plan,
                checklistSteps: checklistSteps,
                tableSteps: tableSteps,
                message: detail + " The note was restored to placeholder text when that body was still known."
            )
        }
        var response = latest
        if !plan.items.isEmpty {
            if convertChecklists {
                response = attach(response, key: "checklist_conversion", checklistReport(
                    status: "converted",
                    reason: nil,
                    count: plan.items.count,
                    message: "Placeholder lines were handed to `shortcuts run \"Pome Notes Checklists\"` with no Shortcuts window. Checklist lines use Append Checklist Item and Set Checklist Items Checked. Plain lines that follow a checklist use Append to Note with Interpret as Markdown. HTML readback does not include native checklist state."
                ))
            } else {
                response = attach(response, key: "checklist_conversion", checklistReport(
                    status: "placeholders_retained",
                    reason: retainedReason(checklistPresence),
                    count: plan.items.count,
                    message: checklistRetainedMessage(checklistPresence)
                ))
            }
        }
        if !plan.tables.isEmpty {
            if convertTables {
                response = attach(response, key: "table_conversion", tableReport(
                    status: "converted",
                    reason: nil,
                    count: plan.tables.count,
                    message: "Markdown tables were handed to `shortcuts run \"Pome Notes Tables\"` with no Shortcuts window. The shortcut calls Add Table to Note with CSV. HTML readback does not include table cells."
                ))
            } else {
                response = attach(response, key: "table_conversion", tableReport(
                    status: "placeholders_retained",
                    reason: retainedReason(tablePresence),
                    count: plan.tables.count,
                    message: tableRetainedMessage(tablePresence)
                ))
            }
        }
        return response
    }

    private static func restore(
        noteID: String?,
        title: String?,
        bodyHTML: String?,
        invoke: (String, [String: NotesValue]) -> NotesValue,
        plan: NotesPlaceholder.Plan,
        checklistSteps: Int,
        tableSteps: Int,
        message: String
    ) -> NotesValue {
        guard let noteID, let title, let bodyHTML else {
            return failure(
                "outcome_unknown",
                "Placeholder conversion failed before the previous body could be restored. Inspect the note before retrying."
            )
        }
        let fields: [String: NotesValue] = [
            "note_id": .string(noteID),
            "title": .string(title),
            "body_html": .string(bodyHTML)
        ]
        let restored = invoke("notes_update_note", fields)
        if restored["ok"] == .bool(true) {
            var response = restored
            if !plan.items.isEmpty {
                response = attach(response, key: "checklist_conversion", checklistReport(
                    status: "placeholders_retained",
                    reason: "conversion_failed",
                    count: 0,
                    message: message,
                    nativeItemsMayRemain: checklistSteps > 0
                ))
            }
            if !plan.tables.isEmpty {
                response = attach(response, key: "table_conversion", tableReport(
                    status: "placeholders_retained",
                    reason: "conversion_failed",
                    count: 0,
                    message: message,
                    nativeTablesMayRemain: tableSteps > 0
                ))
            }
            return response
        }
        let label = plan.tables.isEmpty ? "Checklist" : (plan.items.isEmpty ? "Table" : "Placeholder")
        return failure(
            "outcome_unknown",
            "\(label) conversion failed and the placeholder body could not be restored. Inspect the note before retrying."
        )
    }

    private static func refusal(_ response: NotesValue) -> NotesValue? {
        guard let data = response["data"]?.object else { return nil }
        if data["locked"] == .bool(true) {
            return failure("LOCKED_NOTE", "Password-protected notes cannot be changed by this bridge.")
        }
        if data["shared"] == .bool(true) {
            return failure("SHARED_CONTENT", "Shared notes cannot be changed by this bridge.")
        }
        if let attachments = data["attachments"]?.array, !attachments.isEmpty {
            return failure("UNSUPPORTED_CONTENT", "Body edits are refused for notes with attachments to prevent loss. Title-only updates use the name property.")
        }
        return nil
    }

    private static func resolvedBody(_ arguments: [String: NotesValue]) -> String? {
        if let html = arguments["body_html"]?.string { return html }
        if let text = arguments["body_text"]?.string { return NotesPlaceholder.html(fromPlainText: text) }
        return nil
    }

    private static func bodyArguments(_ arguments: [String: NotesValue], html: String) -> [String: NotesValue] {
        var copy = arguments
        copy.removeValue(forKey: "body_text")
        copy["body_html"] = .string(html)
        return copy
    }

    private static func attach(_ response: NotesValue, key: String, _ conversion: NotesValue) -> NotesValue {
        guard response["ok"] == .bool(true), var object = response.object else { return response }
        object[key] = conversion
        return .object(object)
    }

    private static func retainedReason(_ presence: NotesShortcutPresence) -> String {
        presence == .unknown ? "shortcut_status_unknown" : "shortcut_not_installed"
    }

    private static func checklistRetainedMessage(_ presence: NotesShortcutPresence) -> String {
        if presence == .unknown {
            return "`shortcuts list` did not report whether Pome Notes Checklists is installed, so the note kept [ ] and [x] placeholders."
        }
        return "Checklist lines were saved as [ ] and [x] placeholders. Native circles need the Pome Notes Checklists shortcut. Run `pm setup notes-shortcut` once; Shortcuts.app opens only for that import. `pm doctor` then checks the name with `shortcuts list`."
    }

    private static func tableRetainedMessage(_ presence: NotesShortcutPresence) -> String {
        if presence == .unknown {
            return "`shortcuts list` did not report whether Pome Notes Tables is installed, so the note kept the Markdown table text."
        }
        return "Markdown tables were saved as text. Native tables need the Pome Notes Tables shortcut. Run `pm setup notes-tables-shortcut` once; Shortcuts.app opens only for that import."
    }

    private static func checklistReport(
        status: String,
        reason: String?,
        count: Int,
        message: String,
        nativeItemsMayRemain: Bool = false
    ) -> NotesValue {
        var fields: [String: NotesValue] = [
            "status": .string(status),
            "shortcut_name": .string(NotesShortcutStatus.name),
            "placeholder_count": .int(Int64(count)),
            "order": .string("document"),
            "message": .string(message)
        ]
        if let reason { fields["reason"] = .string(reason) }
        if nativeItemsMayRemain { fields["native_items_may_remain"] = .bool(true) }
        return .object(fields)
    }

    private static func tableReport(
        status: String,
        reason: String?,
        count: Int,
        message: String,
        nativeTablesMayRemain: Bool = false
    ) -> NotesValue {
        var fields: [String: NotesValue] = [
            "status": .string(status),
            "shortcut_name": .string(NotesShortcutStatus.tableName),
            "table_count": .int(Int64(count)),
            "order": .string("document"),
            "message": .string(message)
        ]
        if let reason { fields["reason"] = .string(reason) }
        if nativeTablesMayRemain { fields["native_tables_may_remain"] = .bool(true) }
        return .object(fields)
    }

    private static func failure(_ code: String, _ message: String) -> NotesValue {
        .object([
            "ok": .bool(false),
            "error": .object(["code": .string(code), "message": .string(message)])
        ])
    }
}

public struct NotesShortcutFailure: Error, Equatable {
    public var message: String
    public init(message: String) { self.message = message }
}
