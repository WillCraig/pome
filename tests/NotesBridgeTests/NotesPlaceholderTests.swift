import XCTest
@testable import NotesBridge
import PomeCore

final class NotesPlaceholderTests: XCTestCase {
    func testPlainTextLinesBecomePlaceholderDivsAndEscapeItemText() {
        let html = NotesPlaceholder.html(fromPlainText: "Hello\n- [ ] a <b> & 'tag'\n[x] done\nplain")
        XCTAssertTrue(html.contains("<div>Hello</div>"))
        XCTAssertTrue(html.contains("<div>[ ] a &lt;b&gt; &amp; &#x27;tag&#x27;</div>"))
        XCTAssertTrue(html.contains("<div>[x] done</div>"))
        XCTAssertTrue(html.contains("<div>plain</div>"))
        XCTAssertFalse(html.contains("- [ ]"))
    }

    func testPlanPreservesOrderCheckedStateAndRichHTML() {
        let html = """
        <div>Hello</div>
        <div>[ ] oat milk</div>
        <div>After</div>
        <div><b>bold</b></div>
        <div>[x] eggs</div>
        """
        let plan = NotesPlaceholder.plan(html: html)
        XCTAssertEqual(plan.items, [
            NotesChecklistItem(text: "oat milk", checked: false),
            NotesChecklistItem(text: "eggs", checked: true)
        ])
        XCTAssertEqual(plan.prefixHTML, "<div>Hello</div>")
        XCTAssertEqual(plan.following, [
            .shortcut(text: "oat milk", kind: "checklist", state: "unchecked"),
            .shortcut(text: "After", kind: "markdown", state: "unchecked"),
            .appendHTML("<div><b>bold</b></div>"),
            .shortcut(text: "eggs", kind: "checklist", state: "checked")
        ])
    }

    func testPayloadIsFourLinesAndRollbackStripsTheTitleHeading() {
        XCTAssertEqual(
            NotesPlaceholder.payload(noteID: "x-coredata://store/ICNote/p1", text: "oat milk", kind: "checklist", state: "unchecked"),
            "x-coredata://store/ICNote/p1\noat milk\nchecklist\nunchecked\n"
        )
        let title = "Grocery"
        let first = NotesPlaceholder.payload(noteID: "x-coredata://store/ICNote/p1", text: "oat milk", kind: "checklist", state: "unchecked")
        let second = NotesPlaceholder.payload(noteID: "x-coredata://store/ICNote/p2", text: "oat milk", kind: "checklist", state: "unchecked")
        XCTAssertNotEqual(first, second)
        XCTAssertFalse(first.contains(title))
        XCTAssertFalse(second.contains(title))
        XCTAssertTrue(first.hasPrefix("x-coredata://store/ICNote/p1\n"))
        XCTAssertTrue(second.hasPrefix("x-coredata://store/ICNote/p2\n"))
        XCTAssertNil(NotesShortcut.failureMessage(exitCode: 0, output: "ok", errorText: ""))
        XCTAssertEqual(
            NotesShortcut.failureMessage(exitCode: 1, output: "", errorText: "note_not_found"),
            "note_not_found: the shortcut did not find a note with this id."
        )
        let stored = "<html><body><h1>A &amp; B</h1>\n<div>Old</div></body></html>"
        XCTAssertEqual(NotesPlaceholder.rollbackBody(storedHTML: stored, title: "A & B"), "<div>Old</div>")
        XCTAssertNil(NotesPlaceholder.rollbackBody(storedHTML: "<div>Old</div>", title: "A & B"))
    }

    func testBundledShortcutUsesNotesIntentsAndDoesNotOpenTheShortcutsApp() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let file = try String(contentsOf: root.appendingPathComponent("Resources/shortcuts/Pome Notes Checklists.shortcut"), encoding: .utf8)
        XCTAssertEqual(NotesShortcut.bundledPlist, file)
        let data = Data(NotesShortcut.bundledPlist.utf8)
        let plist = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any])
        let actions = try XCTUnwrap(plist["WFWorkflowActions"] as? [[String: Any]])
        let identifiers = actions.compactMap { $0["WFWorkflowActionIdentifier"] as? String }
        XCTAssertTrue(identifiers.contains("com.apple.Notes.CreateChecklistItemLinkAction"))
        XCTAssertTrue(identifiers.contains("com.apple.Notes.SetChecklistItemCheckedLinkActionv2"))
        XCTAssertTrue(identifiers.contains("com.apple.Notes.AppendToNoteLinkAction"))
        XCTAssertTrue(identifiers.contains("is.workflow.actions.runapplescript"))
        XCTAssertFalse(identifiers.contains("is.workflow.actions.filter.notes"))
        XCTAssertFalse(NotesShortcut.bundledPlist.contains("<string>Name</string>"))
        XCTAssertFalse(NotesShortcut.bundledPlist.contains("NoteStore"))
        XCTAssertFalse(NotesShortcut.lookupScript.contains("do shell script"))
        let lookup = try XCTUnwrap(actions.first { $0["WFWorkflowActionIdentifier"] as? String == "is.workflow.actions.runapplescript" })
        let lookupParameters = try XCTUnwrap(lookup["WFWorkflowActionParameters"] as? [String: Any])
        XCTAssertEqual(lookupParameters["Script"] as? String, NotesShortcut.lookupScript)
        XCTAssertTrue(NotesShortcut.lookupScript.contains("note id noteID"))
        XCTAssertTrue(NotesShortcut.lookupScript.contains("note_not_found"))
        XCTAssertFalse(identifiers.contains("is.workflow.actions.ask"))
        let append = try XCTUnwrap(actions.first { $0["WFWorkflowActionIdentifier"] as? String == "com.apple.Notes.AppendToNoteLinkAction" })
        let parameters = try XCTUnwrap(append["WFWorkflowActionParameters"] as? [String: Any])
        XCTAssertEqual(parameters["interpretAsMarkdown"] as? Bool, true)
        XCTAssertEqual(parameters["operation"] as? String, "append")
        let checked = try XCTUnwrap(actions.first { $0["WFWorkflowActionIdentifier"] as? String == "com.apple.Notes.SetChecklistItemCheckedLinkActionv2" })
        let checkedParameters = try XCTUnwrap(checked["WFWorkflowActionParameters"] as? [String: Any])
        XCTAssertEqual(checkedParameters["changeOperation"] as? String, "check")
    }

    func testPrepareImportWritesTheShortcutAndDoesNotRunIt() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        var opened: [URL] = []
        let file = try NotesShortcutSetup.prepareImport(directory: directory) { url in
            opened.append(url)
        }
        XCTAssertEqual(opened, [file])
        XCTAssertEqual(file.lastPathComponent, "Pome Notes Checklists.shortcut")
        XCTAssertEqual(try String(contentsOf: file), NotesShortcut.bundledPlist)
        let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
        XCTAssertEqual(attributes[.posixPermissions] as? Int, 0o600)
    }
}

final class NotesChecklistSessionTests: XCTestCase {
    func testMissingShortcutLeavesPlaceholdersInOneHTMLWrite() throws {
        let runner = SequenceRunner(responses: [
            #"{"ok":true,"data":{"id":"note-1","title":"Grocery"}}"#
        ])
        let response = NotesChecklistSession.perform(
            operation: "notes_create_note",
            arguments: [
                "folder_id": .string("folder-1"),
                "title": .string("Grocery"),
                "body_text": .string("Hello\n- [ ] oat milk\n[x] eggs")
            ],
            invoke: { operation, arguments in
                invokeNotes(operation: operation, arguments: arguments, runner: runner)
            },
            shortcutPresence: { .notInstalled },
            runShortcut: { _ in XCTFail("shortcut ran") }
        )
        XCTAssertEqual(response["ok"], .bool(true))
        XCTAssertEqual(response["checklist_conversion"]?["status"], .string("placeholders_retained"))
        XCTAssertEqual(response["checklist_conversion"]?["reason"], .string("shortcut_not_installed"))
        XCTAssertEqual(runner.calls.count, 1)
        let request = try XCTUnwrap(parseNotesJSON(runner.calls[0])?.object)
        let html = try XCTUnwrap(request["body_html"]?.string)
        XCTAssertTrue(html.contains("<div>Hello</div>"))
        XCTAssertTrue(html.contains("<div>[ ] oat milk</div>"))
        XCTAssertTrue(html.contains("<div>[x] eggs</div>"))
        XCTAssertLessThan(html.range(of: "[ ] oat milk")!.lowerBound, html.range(of: "[x] eggs")!.lowerBound)
    }

    func testInstalledShortcutRunsInDocumentOrderAndDoesNotRewriteThePrefix() throws {
        let runner = SequenceRunner(responses: [
            #"{"ok":true,"data":{"id":"note-1","title":"Grocery","body_html":"<h1>Grocery</h1><div>Hello</div>"}}"#
        ])
        var payloads: [String] = []
        let response = NotesChecklistSession.perform(
            operation: "notes_create_note",
            arguments: [
                "folder_id": .string("folder-1"),
                "title": .string("Grocery"),
                "body_html": .string("<div>Hello</div>\n<div>[ ] oat milk</div>\n<div>After</div>\n<div>[x] eggs</div>")
            ],
            invoke: { operation, arguments in
                invokeNotes(operation: operation, arguments: arguments, runner: runner)
            },
            shortcutPresence: { .installed },
            runShortcut: { payloads.append($0) }
        )
        XCTAssertEqual(response["checklist_conversion"]?["status"], .string("converted"))
        XCTAssertEqual(response["checklist_conversion"]?["placeholder_count"], .int(2))
        XCTAssertEqual(runner.calls.count, 1)
        let request = try XCTUnwrap(parseNotesJSON(runner.calls[0])?.object)
        XCTAssertEqual(request["body_html"]?.string, "<div>Hello</div>")
        XCTAssertEqual(payloads, [
            "note-1\noat milk\nchecklist\nunchecked\n",
            "note-1\nAfter\nmarkdown\nunchecked\n",
            "note-1\neggs\nchecklist\nchecked\n"
        ])
    }

    func testDuplicateTitlesSendDifferentNoteIDs() throws {
        func sentPayloads(id: String) -> [String] {
            var sent: [String] = []
            let runner = SequenceRunner(responses: [
                #"{"ok":true,"data":{"id":""# + id + #"","title":"Grocery"}}"#
            ])
            _ = NotesChecklistSession.perform(
                operation: "notes_create_note",
                arguments: [
                    "folder_id": .string("folder-1"),
                    "title": .string("Grocery"),
                    "body_html": .string("<div>[ ] milk</div>")
                ],
                invoke: { operation, arguments in
                    invokeNotes(operation: operation, arguments: arguments, runner: runner)
                },
                shortcutPresence: { .installed },
                runShortcut: { sent.append($0) }
            )
            return sent
        }
        let first = sentPayloads(id: "x-coredata://store/ICNote/p1")
        let second = sentPayloads(id: "x-coredata://store/ICNote/p2")
        XCTAssertEqual(first, ["x-coredata://store/ICNote/p1\nmilk\nchecklist\nunchecked\n"])
        XCTAssertEqual(second, ["x-coredata://store/ICNote/p2\nmilk\nchecklist\nunchecked\n"])
        XCTAssertNotEqual(first, second)
    }

    func testUnknownNoteIDIsNamedWhenTheShortcutFails() throws {
        let runner = SequenceRunner(responses: [
            #"{"ok":true,"data":{"id":"note-1","title":"Grocery"}}"#,
            #"{"ok":true,"data":{"id":"note-1","title":"Grocery","body_html":"<h1>Grocery</h1><div>[ ] milk</div>"}}"#
        ])
        let response = NotesChecklistSession.perform(
            operation: "notes_create_note",
            arguments: ["folder_id": .string("folder-1"), "title": .string("Grocery"), "body_html": .string("<div>[ ] milk</div>")],
            invoke: { operation, arguments in
                invokeNotes(operation: operation, arguments: arguments, runner: runner)
            },
            shortcutPresence: { .installed },
            runShortcut: { _ in throw NotesShortcutFailure(message: "note_not_found: the shortcut did not find a note with this id.") }
        )
        XCTAssertEqual(response["checklist_conversion"]?["reason"], .string("conversion_failed"))
        XCTAssertTrue(response["checklist_conversion"]?["message"]?.string?.contains("note_not_found") == true)
    }

    func testFailedShortcutRestoresPlaceholderHTML() throws {
        let runner = SequenceRunner(responses: [
            #"{"ok":true,"data":{"id":"note-1","title":"Grocery"}}"#,
            #"{"ok":true,"data":{"id":"note-1","title":"Grocery","body_html":"<h1>Grocery</h1><div>[ ] oat milk</div>"}}"#
        ])
        let full = "<div>[ ] oat milk</div>"
        let response = NotesChecklistSession.perform(
            operation: "notes_create_note",
            arguments: ["folder_id": .string("folder-1"), "title": .string("Grocery"), "body_html": .string(full)],
            invoke: { operation, arguments in
                invokeNotes(operation: operation, arguments: arguments, runner: runner)
            },
            shortcutPresence: { .installed },
            runShortcut: { _ in throw TestShortcutError() }
        )
        XCTAssertEqual(response["ok"], .bool(true))
        XCTAssertEqual(response["checklist_conversion"]?["reason"], .string("conversion_failed"))
        XCTAssertEqual(response["checklist_conversion"]?["native_items_may_remain"], .bool(true))
        XCTAssertEqual(runner.calls.count, 2)
        let restore = try XCTUnwrap(parseNotesJSON(runner.calls[1])?.object)
        XCTAssertEqual(restore["operation"]?.string, "notes_update_note")
        XCTAssertEqual(restore["body_html"]?.string, full)
    }

    func testAppendFailureRestoresThePreviousBody() throws {
        let runner = SequenceRunner(responses: [
            #"{"ok":true,"data":{"id":"note-1","title":"Grocery","locked":false,"shared":false,"attachments":[],"modified":"2026-10-01T00:00:00Z","body_html":"<h1>Grocery</h1>\n<div>Old</div>"}}"#,
            #"{"ok":true,"data":{"id":"note-1","title":"Grocery"}}"#,
            #"{"ok":true,"data":{"id":"note-1","title":"Grocery","body_html":"<h1>Grocery</h1>\n<div>Old</div>"}}"#
        ])
        let response = NotesChecklistSession.perform(
            operation: "notes_append_note",
            arguments: ["note_id": .string("note-1"), "body_html": .string("<div>Hello</div>\n<div>[ ] milk</div>")],
            invoke: { operation, arguments in
                invokeNotes(operation: operation, arguments: arguments, runner: runner)
            },
            shortcutPresence: { .installed },
            runShortcut: { _ in throw TestShortcutError() }
        )
        XCTAssertEqual(response["checklist_conversion"]?["status"], .string("placeholders_retained"))
        XCTAssertEqual(response["checklist_conversion"]?["native_items_may_remain"], .bool(true))
        let operations = try runner.calls.map { call -> String in
            let object = try XCTUnwrap(parseNotesJSON(call)?.object)
            return try XCTUnwrap(object["operation"]?.string)
        }
        XCTAssertEqual(operations, ["notes_get_note", "notes_append_note", "notes_update_note"])
        let restore = try XCTUnwrap(parseNotesJSON(runner.calls[2])?.object)
        XCTAssertEqual(restore["body_html"]?.string, "<div>Old</div>")
    }

    func testBodyWithoutPlaceholdersDoesNotCallTheShortcut() {
        let runner = SequenceRunner(responses: [#"{"ok":true,"data":{"id":"note-1","title":"Grocery"}}"#])
        let response = NotesChecklistSession.perform(
            operation: "notes_create_note",
            arguments: ["folder_id": .string("folder-1"), "title": .string("Grocery"), "body_text": .string("Hello")],
            invoke: { operation, arguments in
                invokeNotes(operation: operation, arguments: arguments, runner: runner)
            },
            shortcutPresence: { .installed },
            runShortcut: { _ in XCTFail("shortcut ran") }
        )
        XCTAssertEqual(response["ok"], .bool(true))
        XCTAssertNil(response["checklist_conversion"])
        XCTAssertEqual(runner.calls.count, 1)
    }
}

private struct TestShortcutError: Error {}

private final class SequenceRunner: NotesScriptRunning, @unchecked Sendable {
    let responses: [String]
    var calls: [String] = []
    init(responses: [String]) { self.responses = responses }
    func run(payload: String, timeout: TimeInterval) throws -> String {
        let index = calls.count
        calls.append(payload)
        return responses[index]
    }
}
