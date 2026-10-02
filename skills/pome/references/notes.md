# Notes decisions

Resolve account and folder IDs before creating or moving a note. "iCloud" and "On My Mac" are different accounts, even if folder names match. List metadata first; search within the intended account/folder; fetch the bodies of selected notes only when needed.

## Content and concurrency

Notes returns HTML and plain text. Treat plain text as a reading view, not a lossless round-trip format for a rich note. On creation, use the schema's text or HTML field deliberately. Escape ordinary text when constructing HTML. Do not interpolate text into AppleScript source or shell commands; pass a serialized JSON argument or file through the provided launcher.

For a note with plain text or supported basic formatting, prefer append for adding a meeting summary or journal entry. For a replacement edit, fetch the current note and retain unrelated content. Where supported, pass its returned modification timestamp in `expected_modified` to detect a concurrent edit. A conflict means re-read and reconcile; do not silently discard the newer content. A timestamp check is not a guarantee of a fully atomic multi-app transaction.

Preserve the title explicitly where the tool distinguishes it from the body. Avoid adding the same heading twice when Notes derives a title from the first body line. Verify the resulting title and body after saving.

## Rich and protected notes

The scriptable surface includes note text/HTML, folder membership, and attachment metadata where exposed. It is not a full editor for Apple Notes. Locked notes require user unlocking in Notes. Native checklist state, table editing, tags, pinning, sharing participants, scans, drawings, and attachment bytes are outside this integration's structured-write support.

Body replacement and append support plain text and supported basic formatting only. The backend rejects native checklists, tables, attachments, and unrecognized rich markup to avoid flattening content it cannot reproduce. A title-only change can remain available for an otherwise editable rich note because it does not rewrite the body. If the requested body edit is unsupported, prepare a separate text note when that fits the user's task or use an available Notes UI workflow. Never claim a textual checkbox is a native Notes checklist.

## Folders, export, and deletion

Use current folder IDs for folder rename/delete and note moves. Folder moves are not supported. Handle nested folders using the supported parent/account fields; do not create the same folder twice because an earlier response was lost. Deleting a folder can affect its contents; inspect the backend's guard and the current items before proceeding with the user's authorized deletion scope.

Exported text/HTML is a content representation, not a full-fidelity Notes backup. It may omit attachment bytes, native widgets, sharing information, and locked content. Inspect the returned result and document those omissions when export completeness matters.

## User-facing result

State note title, folder/account, and the verified content change. Show or link exported artifacts only when they exist. Do not expose private note contents outside the task's requested destination.
