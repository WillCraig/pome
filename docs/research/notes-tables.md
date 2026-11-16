# Native tables in Notes

Investigation for [issue #26](https://github.com/WillCraig/pome/issues/26), read on 16 November 2026 from the Notes app already on this Mac. No note was created. `shortcuts run`, `shortcuts view`, `osascript`, and `pm setup` were not run. Nothing here opened Shortcuts or asked Notes for Automation permission.

Shipped behavior is in [NOTES-CAPABILITIES.md](../NOTES-CAPABILITIES.md): a Markdown pipe table is stored as ordinary text, and `Pome Notes Tables` can hand that text to Add Table to Note. This file is why that is the prototype, and what it does not prove.

## What was read

| Source | What it says about tables |
| --- | --- |
| `Notes.sdef` class `note`, already recorded in [notes-rich-text.md](notes-rich-text.md) | `body` is HTML. There is no table class and no cell property. |
| `/System/Applications/Notes.app/Contents/Resources/Metadata.appintents/extract.actionsdata` (`version` 1 in the file wrapper, generator `xcode-tools` `27A200c`) | Re-read for this issue. `CreateTableLinkAction` (`Notes.CreateTableIntent`) is "Add Table to Note". `openAppWhenRun` is false. |
| Same file, `TableEntity` and `VisibleTablesQuery` | A table entity has one property, `title`. The query can compare that title. It has no note parameter. |
| Same file, `AppendToNoteLinkAction` | "Interpret as Markdown" says the text is rendered as headings, lists, code blocks, and so on. It does not name tables. |
| [Import or share notes and files](https://support.apple.com/en-us/102223) and the Notes user guide, cited in the earlier note | File > Import Markdown lands in an Imported Notes folder. Paste can format headings, lists, and more. Neither article names a table, and neither writes into a folder the agent already chose. |

`CreateTableLinkAction` parameters, from that metadata file:

| Parameter | Required | Metadata text |
| --- | --- | --- |
| `name` | no | "The name of the table that will be added to the note (optional)" |
| `csvString` | no | "A table written in the Comma Separated Value (CSV) format." The example is `tomato soup, miso soup` and `$3, $8` on the next line. |
| `note` | yes | "The note to add a table to" |

The action summary is "Add table with ${csvString} to ${note}". It does not say the table is inserted at the cursor, at the end, or in place of existing text. `DeleteTablesLinkAction` and `OpenTableLinkAction` also exist. There is no action that edits a cell or returns cells. Deleting would need a `TableEntity`, and the only way to find one in this metadata is a title query with no note filter, so this prototype does not delete or replace a table.

HTML `<table>` is still rejected by `basicHTMLViolation` in `scripts/notes.applescript`. That guard is unchanged. An HTML table is not the placeholder.

## Placeholder

A GitHub-style pipe table in `body_text` is the placeholder. Each row is one line. The line starts with `|`. The next line is a separator such as `| --- | --- |` or `| :--- | ---: |`. Body rows use the same column count. `\|` is a literal pipe. A line with only one cell, or a pipe line with no separator, stays ordinary text.

Pome writes each row as a `<div>`, including the separator, so the HTML whitelist accepts it. The CSV handed to the shortcut omits the separator and quotes a field that contains a comma or a quote. Example:

```text
| Item | Qty |
| --- | --- |
| Oat milk | 1 |
```

becomes the CSV `Item,Qty` / `Oat milk,1`. The header row is the first CSV record. Apple's example has no separate header flag, and this metadata does not describe one.

Without the shortcut, that text is the note. With it, the placeholder divs are left out of the AppleScript write and the shortcut adds the table.

## Opt-in shortcut

The shortcut name is `Pome Notes Tables`. It is separate from `Pome Notes Checklists`, so an already installed checklist shortcut keeps its four-line input. `pm setup notes-tables-shortcut` writes the unsigned file and opens Shortcuts once, the same way `pm setup notes-shortcut` does. `pm doctor` reports `notes_table_shortcut` from one `shortcuts list`. It does not create the shortcut and it does not run it.

Input is two lines: the note's `x-coredata` id, then the CSV with U+241E between rows. The shortcut splits on newlines, looks the note up with the same `note id` AppleScript as the checklist shortcut, turns U+241E back into newlines, and calls Add Table to Note. The optional table name is omitted. A missing id stops with `note_not_found`. The result field is `table_conversion`. `placeholders_retained` means the Markdown is still in the note. `converted` means the shortcut was started. `native_tables_may_remain` means a shortcut step had already been attempted when a later step failed, and restoring the HTML does not delete a native table.

A body can contain checklist lines and a pipe table. Each feature runs only when its own shortcut is installed. A table is one step, not one Markdown line per row. Text before the first checklist or table stays in the AppleScript write. Later plain lines still follow the checklist shortcut when that shortcut is installed.

## What is not shown

- No scratch note was created, so Add Table to Note was not observed. Cell contents, column count, the header row, and where the table lands in the note are unverified.
- The shortcut file was not imported. A bad action parameter would show up at import or at the first `shortcuts run`, not in `swift test`.
- AppleScript HTML still has no cell property. `TableEntity` exposes the title only. After a successful shortcut, `notes_get_note` cannot prove the cells.
- A later body replace can drop a native table the HTML never showed, or be refused if Notes exports a `<table>` element. Keep edits to an existing native table in Notes.
- Interpret as Markdown and File > Import Markdown are not the conversion path. The markdown parameter text does not name tables, and file import does not take a folder id.
- The metadata does not say whether Add Table works in an IMAP or Exchange account. The markdown action does refuse those accounts. That limit was not re-tested for tables.
- Notes may ask Shortcuts for permission to control Notes the first time the shortcut runs. This session did not answer that prompt.
