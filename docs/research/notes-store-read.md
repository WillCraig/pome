# Read-only NoteStore follow-up

Tracked in [issue #22](https://github.com/WillCraig/pome/issues/22).

Shipped Notes behavior (placeholder write, optional shortcut, note-id lookup) is described canonically in [NOTES-CAPABILITIES.md](../NOTES-CAPABILITIES.md). This note records only the separate `NoteStore.sqlite` read-back follow-up.

Native checklist circles and tables are not fully visible in the HTML Notes returns to AppleScript. A reply on Apple Developer Forums thread 775692 says checkmarks live beside that HTML. Reading them back would mean opening Apple's Notes database, not another AppleScript property.

The useful public reference is [threeplanetssoftware/apple_cloud_notes_parser](https://github.com/threeplanetssoftware/apple_cloud_notes_parser). It is a Ruby parser for a copied `NoteStore.sqlite`: copy the database and its WAL, check columns with `PRAGMA`, and decode the note protobuf. The schema and protobuf definitions are versioned and large enough that folding them into this change would be a second project. This repository does not vendor that parser and does not link SQLite against the live Notes store.

## What a later change can do

- Copy `NoteStore.sqlite` and its `-wal` / `-shm` siblings to a temporary directory, then open only the copy.
- Confirm the expected columns with `PRAGMA table_info` before reading rows. Stop if the columns differ.
- Decode checklist and table protobuf the way that parser does, and expose the result behind an explicit Full Disk Access failure when the copy cannot be read.
- Fall back to the current AppleScript HTML and plaintext when the copy fails or the protobuf is unrecognized.
- Never write the live database, its WAL, or a journal next to it. Never `VACUUM`, migrate, or `UPDATE` a copy that is still the live file.

`pm` does not request Full Disk Access. `doctor` does not look for the database. Until that reader exists, checklist readback stays the AppleScript body, which keeps `[ ]` / `[x]` placeholders and does not report native checked state.
