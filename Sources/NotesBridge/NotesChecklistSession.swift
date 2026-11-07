import Foundation
import PomeCore

public enum NotesChecklistSession {
    public static func perform(
        operation: String,
        arguments: [String: NotesValue],
        invoke: (String, [String: NotesValue]) -> NotesValue,
        shortcutPresence: () -> NotesShortcutPresence,
        runShortcut: (String) throws -> Void
    ) -> NotesValue {
        guard ["notes_create_note", "notes_update_note", "notes_append_note"].contains(operation) else {
            return invoke(operation, arguments)
        }
        guard let bodyHTML = resolvedBody(arguments) else {
            return invoke(operation, arguments)
        }
        let plan = NotesPlaceholder.plan(html: bodyHTML)
        guard !plan.items.isEmpty else {
            return invoke(operation, arguments)
        }
        switch shortcutPresence() {
        case .notInstalled:
            return attach(invoke(operation, arguments), report(
                status: "placeholders_retained",
                reason: "shortcut_not_installed",
                count: plan.items.count,
                message: "Checklist lines were saved as [ ] and [x] placeholders. Native circles need the Pome Notes Checklists shortcut. Run `pm setup notes-shortcut` once; Shortcuts.app opens only for that import. `pm doctor` then checks the name with `shortcuts list`."
            ))
        case .unknown:
            return attach(invoke(operation, arguments), report(
                status: "placeholders_retained",
                reason: "shortcut_status_unknown",
                count: plan.items.count,
                message: "`shortcuts list` did not report whether Pome Notes Checklists is installed, so the note kept [ ] and [x] placeholders."
            ))
        case .installed:
            return convert(operation: operation, arguments: arguments, bodyHTML: bodyHTML, plan: plan, invoke: invoke, runShortcut: runShortcut)
        }
    }

    private static func convert(
        operation: String,
        arguments: [String: NotesValue],
        bodyHTML: String,
        plan: NotesPlaceholder.Plan,
        invoke: (String, [String: NotesValue]) -> NotesValue,
        runShortcut: (String) throws -> Void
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
                    "The note HTML did not start with its title, so checklist conversion did not change it."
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
            return failure("INVALID_RESPONSE", "Checklist conversion did not receive a note id.")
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
                succeededSteps: 0,
                message: "The note id could not be passed to the shortcut as one line. Placeholder lines were kept when the previous body was still available."
            )
        }

        var latest = first
        var succeededSteps = 0
        do {
            for step in plan.following {
                switch step {
                case .shortcut(let text, let kind, let state):
                    if text.contains("\n") || text.contains("\u{0}") {
                        throw NotesShortcutFailure(message: "A checklist line contained a newline.")
                    }
                    succeededSteps += 1
                    try runShortcut(NotesPlaceholder.payload(noteID: noteID, text: text, kind: kind, state: state))
                case .appendHTML(let html):
                    let appended = invoke("notes_append_note", [
                        "note_id": .string(noteID),
                        "body_html": .string(html)
                    ])
                    if appended["ok"] != .bool(true) {
                        throw NotesShortcutFailure(message: "AppleScript could not append the HTML that follows a checklist.")
                    }
                    latest = appended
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
                succeededSteps: succeededSteps,
                message: detail + " The note was restored to [ ] and [x] placeholders when that body was still known."
            )
        }
        return attach(latest, report(
            status: "converted",
            reason: nil,
            count: plan.items.count,
            message: "Placeholder lines were handed to `shortcuts run \"Pome Notes Checklists\"` with no Shortcuts window. Checklist lines use Append Checklist Item and Set Checklist Items Checked. Plain lines that follow a checklist use Append to Note with Interpret as Markdown. HTML readback does not include native checklist state.",
            nativeItemsMayRemain: false
        ))
    }

    private static func restore(
        noteID: String?,
        title: String?,
        bodyHTML: String?,
        invoke: (String, [String: NotesValue]) -> NotesValue,
        succeededSteps: Int,
        message: String
    ) -> NotesValue {
        guard let noteID, let title, let bodyHTML else {
            return failure(
                "outcome_unknown",
                "Checklist conversion failed before the placeholder body could be restored. Inspect the note before retrying."
            )
        }
        let fields: [String: NotesValue] = [
            "note_id": .string(noteID),
            "title": .string(title),
            "body_html": .string(bodyHTML)
        ]
        let restored = invoke("notes_update_note", fields)
        if restored["ok"] == .bool(true) {
            return attach(restored, report(
                status: "placeholders_retained",
                reason: "conversion_failed",
                count: 0,
                message: message,
                nativeItemsMayRemain: succeededSteps > 0
            ))
        }
        return failure(
            "outcome_unknown",
            "Checklist conversion failed and the placeholder body could not be restored. Inspect the note before retrying."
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

    private static func attach(_ response: NotesValue, _ conversion: NotesValue) -> NotesValue {
        guard response["ok"] == .bool(true), var object = response.object else { return response }
        object["checklist_conversion"] = conversion
        return .object(object)
    }

    private static func report(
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
