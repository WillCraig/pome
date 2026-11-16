import XCTest
@testable import NotesBridge
import PomeCore

final class NotesTableTests: XCTestCase {
    func testPipeTableBecomesPlaceholderDivsAndCSV() {
        let text = """
        Hello
        | Item | Qty |
        | --- | --- |
        | Oat milk | 1 |
        Bye
        """
        let html = NotesPlaceholder.html(fromPlainText: text)
        XCTAssertFalse(html.contains("<table"))
        XCTAssertTrue(html.contains("<div>| Item | Qty |</div>"))
        XCTAssertTrue(html.contains("<div>| --- | --- |</div>"))
        let plan = NotesPlaceholder.plan(html: html)
        XCTAssertTrue(plan.items.isEmpty)
        XCTAssertEqual(plan.prefixHTML, "<div>Hello</div>")
        XCTAssertEqual(plan.tables.map(\.rows), [[["Item", "Qty"], ["Oat milk", "1"]]])
        XCTAssertEqual(plan.tables.map(\.csv), ["Item,Qty\nOat milk,1"])
        XCTAssertEqual(plan.following.count, 2)
        guard case .table(let csv, let placeholder) = plan.following[0] else {
            return XCTFail("expected a table step")
        }
        XCTAssertEqual(csv, "Item,Qty\nOat milk,1")
        XCTAssertTrue(placeholder.contains("| --- | --- |"))
        XCTAssertEqual(plan.following[1], .appendHTML("<div>Bye</div>"))
        XCTAssertEqual(
            NotesTable.payload(noteID: "x-coredata://store/ICNote/p1", csv: csv),
            "x-coredata://store/ICNote/p1\nItem,Qty\(NotesTable.rowSeparator)Oat milk,1\n"
        )
    }

    func testCSVQuotesCommasAndEscapedPipesStayInOneCell() {
        let html = """
        <div>| Say "hi" | a, b |</div>
        <div>| :--- | ---: |</div>
        <div>| left \\| right | 2 |</div>
        """
        let plan = NotesPlaceholder.plan(html: html)
        XCTAssertEqual(plan.tables.map(\.csv), ["\"Say \"\"hi\"\"\",\"a, b\"\nleft | right,2"])
        XCTAssertEqual(plan.prefixHTML, "")
    }

    func testAPipeLineWithoutASeparatorIsNotATable() {
        let html = "<div>| not a table |</div>\n<div>Bye</div>"
        let plan = NotesPlaceholder.plan(html: html)
        XCTAssertTrue(plan.tables.isEmpty)
        XCTAssertTrue(plan.following.isEmpty)
        XCTAssertEqual(plan.prefixHTML, html)
    }

    func testUnevenRowEndsTheTable() {
        let html = """
        <div>| A | B |</div>
        <div>| --- | --- |</div>
        <div>| only |</div>
        """
        let plan = NotesPlaceholder.plan(html: html)
        XCTAssertEqual(plan.tables.map(\.rows), [[["A", "B"]]])
        XCTAssertEqual(plan.following.last, .appendHTML("<div>| only |</div>"))
    }

    func testTableBetweenChecklistLinesIsOneStep() {
        let html = """
        <div>Hello</div>
        <div>[ ] milk</div>
        <div>| A | B |</div>
        <div>| --- | --- |</div>
        <div>| 1 | 2 |</div>
        <div>After</div>
        """
        let plan = NotesPlaceholder.plan(html: html)
        XCTAssertEqual(plan.prefixHTML, "<div>Hello</div>")
        XCTAssertEqual(plan.items, [NotesChecklistItem(text: "milk", checked: false)])
        XCTAssertEqual(plan.following, [
            .shortcut(text: "milk", kind: "checklist", state: "unchecked"),
            .table(csv: "A,B\n1,2", placeholderHTML: "<div>| A | B |</div>\n<div>| --- | --- |</div>\n<div>| 1 | 2 |</div>"),
            .shortcut(text: "After", kind: "markdown", state: "unchecked")
        ])
    }

    func testMissingTableShortcutKeepsTheMarkdownText() throws {
        let runner = SequenceRunner(responses: [
            #"{"ok":true,"data":{"id":"note-1","title":"Grocery"}}"#
        ])
        var tableRan = false
        let response = NotesChecklistSession.perform(
            operation: "notes_create_note",
            arguments: [
                "folder_id": .string("folder-1"),
                "title": .string("Grocery"),
                "body_text": .string("Hello\n| Item | Qty |\n| --- | --- |\n| Oat milk | 1 |")
            ],
            invoke: { operation, arguments in
                invokeNotes(operation: operation, arguments: arguments, runner: runner)
            },
            shortcutPresence: { XCTFail("checklist shortcut was checked"); return .installed },
            runShortcut: { _ in XCTFail("checklist shortcut ran") },
            tableShortcutPresence: { .notInstalled },
            runTableShortcut: { _ in tableRan = true }
        )
        XCTAssertFalse(tableRan)
        XCTAssertNil(response["checklist_conversion"])
        XCTAssertEqual(response["table_conversion"]?["status"], .string("placeholders_retained"))
        XCTAssertEqual(response["table_conversion"]?["reason"], .string("shortcut_not_installed"))
        XCTAssertEqual(response["table_conversion"]?["shortcut_name"], .string("Pome Notes Tables"))
        XCTAssertEqual(response["table_conversion"]?["table_count"], .int(1))
        XCTAssertEqual(runner.calls.count, 1)
        let request = try XCTUnwrap(parseNotesJSON(runner.calls[0])?.object)
        let html = try XCTUnwrap(request["body_html"]?.string)
        XCTAssertTrue(html.contains("<div>| Item | Qty |</div>"))
        XCTAssertTrue(html.contains("<div>| --- | --- |</div>"))
        XCTAssertFalse(html.contains("<table"))
    }

    func testInstalledTableShortcutSendsCSVAndLeavesThePrefix() throws {
        let runner = SequenceRunner(responses: [
            #"{"ok":true,"data":{"id":"note-1","title":"Grocery","body_html":"<h1>Grocery</h1><div>Hello</div>"}}"#,
            #"{"ok":true,"data":{"id":"note-1","title":"Grocery"}}"#
        ])
        var payloads: [String] = []
        let response = NotesChecklistSession.perform(
            operation: "notes_create_note",
            arguments: [
                "folder_id": .string("folder-1"),
                "title": .string("Grocery"),
                "body_text": .string("Hello\n| Item | Qty |\n| --- | --- |\n| Oat milk | 1 |\nBye")
            ],
            invoke: { operation, arguments in
                invokeNotes(operation: operation, arguments: arguments, runner: runner)
            },
            shortcutPresence: { XCTFail("checklist shortcut was checked"); return .notInstalled },
            runShortcut: { _ in XCTFail("checklist shortcut ran") },
            tableShortcutPresence: { .installed },
            runTableShortcut: { payloads.append($0) }
        )
        XCTAssertNil(response["checklist_conversion"])
        XCTAssertEqual(response["table_conversion"]?["status"], .string("converted"))
        XCTAssertEqual(response["table_conversion"]?["table_count"], .int(1))
        XCTAssertEqual(payloads, ["note-1\nItem,Qty\(NotesTable.rowSeparator)Oat milk,1\n"])
        XCTAssertEqual(runner.calls.count, 2)
        let created = try XCTUnwrap(parseNotesJSON(runner.calls[0])?.object)
        XCTAssertEqual(created["body_html"]?.string, "<div>Hello</div>")
        let appended = try XCTUnwrap(parseNotesJSON(runner.calls[1])?.object)
        XCTAssertEqual(appended["operation"]?.string, "notes_append_note")
        XCTAssertEqual(appended["body_html"]?.string, "<div>Bye</div>")
    }

    func testChecklistConversionDoesNotSplitAFollowingTable() throws {
        let runner = SequenceRunner(responses: [
            #"{"ok":true,"data":{"id":"note-1","title":"Grocery"}}"#,
            #"{"ok":true,"data":{"id":"note-1","title":"Grocery"}}"#
        ])
        var checklistPayloads: [String] = []
        var tablePayloads: [String] = []
        let response = NotesChecklistSession.perform(
            operation: "notes_create_note",
            arguments: [
                "folder_id": .string("folder-1"),
                "title": .string("Grocery"),
                "body_html": .string("<div>[ ] milk</div>\n<div>| A | B |</div>\n<div>| --- | --- |</div>\n<div>| 1 | 2 |</div>\n<div>After</div>")
            ],
            invoke: { operation, arguments in
                invokeNotes(operation: operation, arguments: arguments, runner: runner)
            },
            shortcutPresence: { .installed },
            runShortcut: { checklistPayloads.append($0) },
            tableShortcutPresence: { .notInstalled },
            runTableShortcut: { tablePayloads.append($0) }
        )
        XCTAssertEqual(response["checklist_conversion"]?["status"], .string("converted"))
        XCTAssertEqual(response["table_conversion"]?["status"], .string("placeholders_retained"))
        XCTAssertEqual(checklistPayloads, [
            "note-1\nmilk\nchecklist\nunchecked\n",
            "note-1\nAfter\nmarkdown\nunchecked\n"
        ])
        XCTAssertTrue(tablePayloads.isEmpty)
        let appended = try XCTUnwrap(parseNotesJSON(runner.calls[1])?.object)
        XCTAssertEqual(
            appended["body_html"]?.string,
            "<div>| A | B |</div>\n<div>| --- | --- |</div>\n<div>| 1 | 2 |</div>"
        )
    }

    func testFailedTableShortcutRestoresThePlaceholderBody() throws {
        let full = "<div>| A | B |</div>\n<div>| --- | --- |</div>\n<div>| 1 | 2 |</div>"
        let runner = SequenceRunner(responses: [
            #"{"ok":true,"data":{"id":"note-1","title":"Grocery"}}"#,
            #"{"ok":true,"data":{"id":"note-1","title":"Grocery"}}"#
        ])
        let response = NotesChecklistSession.perform(
            operation: "notes_create_note",
            arguments: ["folder_id": .string("folder-1"), "title": .string("Grocery"), "body_html": .string(full)],
            invoke: { operation, arguments in
                invokeNotes(operation: operation, arguments: arguments, runner: runner)
            },
            shortcutPresence: { .notInstalled },
            runShortcut: { _ in XCTFail("checklist shortcut ran") },
            tableShortcutPresence: { .installed },
            runTableShortcut: { _ in throw NotesShortcutFailure(message: "note_not_found: the shortcut did not find a note with this id.") }
        )
        XCTAssertNil(response["checklist_conversion"])
        XCTAssertEqual(response["table_conversion"]?["reason"], .string("conversion_failed"))
        XCTAssertEqual(response["table_conversion"]?["native_tables_may_remain"], .bool(true))
        XCTAssertTrue(response["table_conversion"]?["message"]?.string?.contains("note_not_found") == true)
        let restore = try XCTUnwrap(parseNotesJSON(runner.calls[1])?.object)
        XCTAssertEqual(restore["operation"]?.string, "notes_update_note")
        XCTAssertEqual(restore["body_html"]?.string, full)
    }

    func testBundledTableShortcutCallsAddTableAndDoesNotOpenShortcuts() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let file = try String(contentsOf: root.appendingPathComponent("Resources/shortcuts/Pome Notes Tables.shortcut"), encoding: .utf8)
        XCTAssertEqual(NotesTableShortcut.bundledPlist, file)
        let data = Data(NotesTableShortcut.bundledPlist.utf8)
        let plist = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any])
        let actions = try XCTUnwrap(plist["WFWorkflowActions"] as? [[String: Any]])
        let identifiers = actions.compactMap { $0["WFWorkflowActionIdentifier"] as? String }
        XCTAssertTrue(identifiers.contains("com.apple.Notes.CreateTableLinkAction"))
        XCTAssertTrue(identifiers.contains("is.workflow.actions.runapplescript"))
        XCTAssertFalse(identifiers.contains("com.apple.Notes.CreateChecklistItemLinkAction"))
        XCTAssertFalse(identifiers.contains("is.workflow.actions.filter.notes"))
        XCTAssertFalse(identifiers.contains("is.workflow.actions.ask"))
        XCTAssertFalse(identifiers.contains("is.workflow.actions.openapp"))
        XCTAssertFalse(NotesTableShortcut.bundledPlist.contains("<string>Name</string>"))
        XCTAssertFalse(NotesTableShortcut.bundledPlist.contains("NoteStore"))
        XCTAssertTrue(NotesTableShortcut.bundledPlist.contains(NotesShortcut.lookupScript))
        XCTAssertTrue(NotesTableShortcut.bundledPlist.contains(NotesTableShortcut.csvScript))
        XCTAssertTrue(NotesTableShortcut.csvScript.contains(NotesTable.rowSeparator))
        XCTAssertTrue(NotesTableShortcut.csvScript.contains("table_csv_missing"))
        let table = try XCTUnwrap(actions.first { $0["WFWorkflowActionIdentifier"] as? String == "com.apple.Notes.CreateTableLinkAction" })
        let parameters = try XCTUnwrap(table["WFWorkflowActionParameters"] as? [String: Any])
        XCTAssertNotNil(parameters["csvString"])
        XCTAssertNotNil(parameters["note"])
        XCTAssertNil(parameters["name"])
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        var opened: [URL] = []
        let written = try NotesShortcutSetup.prepareTableImport(directory: directory) { url in
            opened.append(url)
        }
        XCTAssertEqual(opened, [written])
        XCTAssertEqual(written.lastPathComponent, "Pome Notes Tables.shortcut")
        XCTAssertEqual(try String(contentsOf: written), NotesTableShortcut.bundledPlist)
    }
}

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
