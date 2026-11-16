# Apple Notes bridge

This backend uses the installed Apple Notes scripting dictionary and Apple Events. It operates on the Notes app's current local view of accounts, including iCloud when iCloud Notes is enabled on this Mac. Notes and macOS own synchronization; a successful local write does not prove it has reached another device.

Behavior was checked against `/System/Applications/Notes.app/Contents/Resources/Notes.sdef`. The command does not read or write `NoteStore.sqlite`. Call it only through `"$HOME/.local/bin/pm"`.

## Supported operations

| Tool | Behavior |
| --- | --- |
| `notes_list_accounts` | Account IDs/names, upgraded status, default folder ID. |
| `notes_list_folders` | Recursive folder discovery across accounts, or immediate children of `parent_folder_id`. Optional account filter. |
| `notes_create_folder` | Create a named folder in an exact account, optionally within an exact parent folder. |
| `notes_update_folder` | Rename an exact folder. |
| `notes_delete_folder` | Delete a folder and its contents, with protected/shared content checks. Server policy governs destructive access. |
| `notes_list_notes` | List metadata or search title/plaintext; optionally include bodies. Filter by account or exact folder. A folder filter covers that folder's direct notes. |
| `notes_get_note` | Metadata, HTML/plaintext, and attachment metadata for an unlocked note. Locked notes return metadata with `body_accessible: false`. |
| `notes_create_note` | Create a title and plain text or basic HTML body in an exact folder. |
| `notes_update_note` | Update the title through the writable Notes name property, or replace body content for plain/basic formatted notes without attachments. Optional modification conflict check. |
| `notes_append_note` | Append basic HTML/plain text to plain/basic formatted existing content without attachments. Optional modification conflict check. |
| `notes_move_note` | Move a note to a folder within the same account. |
| `notes_delete_note` | Ask Notes to delete an exact note. Notes may retain it in Recently Deleted. |
| `notes_export_note` | Return HTML or plaintext content, with no filesystem export. |

Use exact IDs obtained from discovery. Names are not unique selectors. The backend does not choose a folder or account from a name match.

## Content and conflict rules

Provide `body_text` or `body_html`, never both. Plain text is HTML escaped, so quotes, tags, AppleScript text, and shell syntax are literal note content. A line that is `[ ] item`, `[x] item`, or a Markdown task line (`- [ ]`, `- [x]`, `- [X]`, and the `*` forms) becomes a placeholder div: `<div>[ ] item</div>` or `<div>[x] item</div>`. A GitHub-style pipe table becomes one div per row, including the `| --- |` separator. Those characters are ordinary text. The HTML whitelist still refuses native checklist markup (`x-apple-`, `apple-checklist`, `type=checkbox`) and an HTML `<table>` element. A title is nonempty and occupies one line. On creation/body replacement, it is written as the first HTML heading; the supplied body is the content after that title. On a title-only update, the body is never round-tripped through HTML.

Append retains the existing HTML string and inserts the new fragment before `</body>` when present. Both append and body replacement require the existing HTML and incoming fragment to pass a conservative markup whitelist. Creation applies the same guard to its incoming body. Ordinary paragraphs, headings, basic inline formatting/styles, links, and ordinary bullet/numbered lists are eligible. HTML table elements, images/media, objects, attachment identifiers, native checklist/Apple list markers, every class/data/state attribute, unknown elements/attributes, malformed tags, and non-basic CSS are refused with `UNSUPPORTED_CONTENT`. A pipe table is not an HTML table; it is the placeholder described above. Attributes must be quoted; custom CSS classes and dynamic CSS are unsupported. System font styling such as `font-family: -apple-system` is eligible. Attachment elements are checked separately and always block body edits.

This guard limits edits to observable plain/basic formatted HTML. Notes may normalize HTML on import, and the guard cannot detect native feature state that Notes has already omitted from its exported HTML. It does not establish full fidelity for native Notes features. Title-only updates use the app's writable name property, avoiding a body rewrite. This path needs live verification against representative notes before making rich-content preservation claims.

`expected_modified` accepts the `modified` value returned by `notes_get_note`. Dates are UTC ISO 8601 at whole-second precision, for example `2026-10-01T14:20:30Z`. The backend checks the current timestamp immediately before the write. This is an optimistic check, not an atomic compare-and-swap: edits in the same second or concurrent changes between the check and save can escape it. Re-read before replacing a body and use this field.

Shared notes/folders and password-protected notes cannot be changed. Descendants of shared folders are protected. Folder deletion checks descendant folders/notes first, preventing a known protected cascade. Locked note plaintext is skipped during search; locked notes can match title only.

`notes_list_notes` sorts by creation time ascending, then exact ID, deduplicates IDs, and returns `total`, `offset`, `limit`, `has_more`, and `next_offset`. Default limit is 100. Pagination is a fresh snapshot on each request; concurrent creation/deletion can shift pages. The backend fetches metadata for the selected scope before slicing because Notes exposes no cursor API. `include_body: false` avoids body/attachment reads; a search can read plaintext for title-nonmatching unlocked notes. Narrow by account/folder for large libraries.

## Limits requiring the Notes UI

The scripting API does not expose complete Notes functionality. AppleScript writes stay HTML. When a body contains checklist placeholders and the shortcut named `Pome Notes Checklists` is installed, a second pass runs `shortcuts run` with no Shortcuts window. Each step is one shortcut input: the note's `x-coredata` id, the item text, `checklist` or `markdown`, and `checked` or `unchecked`. The shortcut resolves that id and stops with `note_not_found` when Notes has no such note. It does not search by title. The shortcut uses Notes' Append Checklist Item, Set Checklist Items Checked, and Append to Note with Interpret as Markdown. Content before the first checklist stays in the AppleScript HTML write. Later plain lines go through the shortcut so checklist items keep document order. Rich HTML chunks stay on AppleScript append. If the shortcut is missing or `shortcuts list` fails, the placeholders remain and the result includes `checklist_conversion` with `placeholders_retained`. A failed conversion restores the placeholder HTML when it can. If a shortcut step already ran, the result sets `native_items_may_remain`, because restoring HTML does not delete a native checklist item. Two notes with the same title stay distinct because the id is the lookup. An older copy of the shortcut still searches by title; delete that copy and run `pm setup notes-shortcut` again so Shortcuts imports this one. `shortcuts list` only checks the name.

AppleScript HTML still cannot show whether a native checklist item is checked. Reading that state from `NoteStore.sqlite` is [issue #22](https://github.com/WillCraig/pome/issues/22); see [notes-store-read.md](research/notes-store-read.md). The same HTML cannot show table cells. When a body contains a pipe table and the shortcut named `Pome Notes Tables` is installed, a second pass runs `shortcuts run` with no Shortcuts window. The input is the note id and the table as CSV. The shortcut calls Notes' Add Table to Note and does not search by title. Content before the table stays in the AppleScript HTML write. If the shortcut is missing or `shortcuts list` fails, the pipe rows remain and the result includes `table_conversion` with `placeholders_retained`. A failed conversion restores the placeholder HTML when it can. If a table shortcut step already ran, the result sets `native_tables_may_remain`, because restoring HTML does not delete a native table. The shortcut is opt-in through `pm setup notes-tables-shortcut` and is independent of `Pome Notes Checklists`. This path was not run against a live note. Where the table is inserted, and whether the cells match the CSV, are recorded as unverified in [notes-tables.md](research/notes-tables.md).

This bridge does not edit tags, smart folders, pinned state, scans, handwriting, drawings, collaboration permissions, locked-note passwords, or Recently Deleted recovery. It does not read table cells back, rename a table, or edit a cell. It exposes existing attachment metadata but does not upload/download attachment binaries. HTML export can contain attachment content identifiers that are unusable without the original note's attachment data; it is not a complete backup. Plaintext export loses formatting and attachment data.

Body replacement is explicitly a content replacement and requires plain/basic formatted existing content. Use it only for a simple note whose contents the user intends to replace. HTML table elements, attachments, and native checklist markup inside HTML are still refused. A note that already has native checklist circles or a native table can export HTML that hides that state, so replacing that body from AppleScript can drop circles or a table the HTML never showed. Keep those edits in the Notes UI, or write new placeholder lines and let the matching shortcut append them. Append preserves the outgoing existing HTML bytes for eligible content, but does not establish full fidelity of native Notes features after reimport.

Cross-account moves are refused with `UNSUPPORTED_OPERATION`. System/default folders, account-specific restrictions, unavailable objects, and capabilities that Apple Notes rejects return structured errors. No fallback guesses or private database writes are attempted.

The serialized Notes backend payload is limited to 5 MiB. MCP additionally limits each incoming JSON request line to 4 MiB, including its protocol envelope. Use the CLI's `--file` input for larger Notes arguments within the backend limit. The backend runs on macOS and requires the calling app/process to have permission to automate Notes. The first actual Apple Event can show a macOS Automation prompt. There is no separate iCloud API token or direct cloud connection here.

## Calling Notes tools

Use the installed command. Notes argument safety and the AppleScript source live in the same `pm` binary. There is no Python adapter and no second helper.

```sh
"$HOME/.local/bin/pm" call notes_get_note --file /absolute/arguments.json
"$HOME/.local/bin/pm" call notes_list_notes --json '{"folder_id":"exact-folder-id","limit":100,"offset":0,"include_body":false}'
```

Pass note text with `--file /absolute/path.json` or `--file -`. Do not put a note body in the command string. User content must not become AppleScript source. The command applies the selected mode and the request journal. Do not bypass it with a private Notes database or a hand-written AppleScript.

A successful call returns the tool data. A failure uses a structured error. Codes include `INVALID_ARGUMENT`, `NOT_FOUND`, `CONFLICT`, `LOCKED_NOTE`, `SHARED_CONTENT`, `UNSUPPORTED_CONTENT`, `UNSUPPORTED_OPERATION`, `AUTOMATION_DENIED`, `APP_UNAVAILABLE`, `TIMEOUT`, and `INVALID_RESPONSE`. A write timeout, malformed result, or ambiguous Apple Event failure is an unknown outcome and keeps the journal reservation. Inspect the note before retrying that request. See [DEVELOPMENT.md](DEVELOPMENT.md) for the retry rules.

## Validation performed

`swift test` and the native self-test run by `./scripts/build.sh` must not read personal Notes, change a note, or request Automation permission. They do not establish live account discovery, title setter behavior, rich-content fidelity, Notes mutations, or iCloud synchronization. Those require an explicit setup and live acceptance run against disposable test folders and notes after macOS Automation access is granted.

The markup rules above are the contract for body writes. A historical check compiled the AppleScript with `osacompile` and exercised a pure Foundation markup fixture, without sending Apple Events, against supported formatting and against tables, media, native checklist state, unknown tags, and dynamic CSS. That record does not replace a live readback on a real note.

## Rich text investigation

[notes-rich-text.md](research/notes-rich-text.md) records which Notes elements Apple documents, which ones this Mac's Notes app exposes as App Intents, and what a live AppleScript session on 8 October 2026 could not verify. [notes-tables.md](research/notes-tables.md) records the 16 November 2026 read of Add Table to Note. [notes-setup-permissions.md](research/notes-setup-permissions.md) records the prompts. The implemented path is the one in this file: AppleScript HTML, `[ ]` / `[x]` placeholders, pipe-table placeholders, and optional headless shortcuts. `NotesRichText.plan` still omits tables and images; production `body_text` does not. `pm doctor` reports `notes_automation: not_tested`, `notes_shortcut`, and `notes_table_shortcut` from one `shortcuts list`.
