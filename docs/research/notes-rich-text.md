# Notes rich text and checklists

Investigation for [issue #19](https://github.com/WillCraig/pome/issues/19), on macOS 27.0.1 (build 26A434) with Notes 4.13 (3195). The product Notes tools are unchanged. This note separates three kinds of evidence:

- **Documented by Apple.** A public Apple document, or the scripting dictionary shipped in Notes.app.
- **Apple-shipped metadata.** Files inside `/System/Applications/Notes.app` on this Mac (the sdef, the App Intents extract, and user-facing strings in the Notes binary). These are Apple's, but they are not a public developer article, and a parameter's presence is not a live success.
- **Observed here.** What this session actually did. Live creation of a scratch note did not succeed; see [Live session](#live-session).

How a Shortcuts or App Intents path is installed, which apps it opens, and which permission prompts it adds is recorded in [notes-setup-permissions.md](notes-setup-permissions.md). The product decision after this investigation is in [Decision](#decision) below. Images and native checklist markup inside HTML are still refused. Checklist lines are written as `[ ]` / `[x]` placeholders and converted only when the optional shortcut is installed. Pipe tables are a later placeholder, recorded in [notes-tables.md](notes-tables.md); HTML `<table>` elements stay refused.

Shipped behavior is described canonically in [NOTES-CAPABILITIES.md](../NOTES-CAPABILITIES.md): placeholder HTML write, optional `Pome Notes Checklists` shortcut, note-id lookup with `note_not_found`. This note records the investigation behind it and does not repeat that description.

## Sources

| Source | Kind |
| --- | --- |
| `/System/Applications/Notes.app/Contents/Resources/Notes.sdef` (same text `sdef /System/Applications/Notes.app` prints) | Documented by Apple, local dictionary |
| [Mac Automation Scripting Guide](https://developer.apple.com/library/archive/documentation/LanguagesUtilities/Conceptual/MacAutomationScriptingGuide/Introduction.html) and [Scriptable Applications](https://developer.apple.com/library/archive/documentation/AppleScript/Conceptual/AppleScriptX/Concepts/scriptable_apps.html) | Documented by Apple. They tell you to read the app dictionary. They do not list Notes checklist commands. |
| [JavaScript for Automation release notes](https://developer.apple.com/library/archive/releasenotes/InterapplicationCommunication/RN-JavaScriptForAutomation/Articles/Introduction.html) | Documented by Apple. JXA calls the same scripting dictionary as AppleScript. |
| [Lists and Notes (SiriKit)](https://developer.apple.com/documentation/sirikit/lists-and-notes) | Documented by Apple for a third-party app's own Siri intents (`INCreateNoteIntent`, `INAddTasksIntent`). It does not add API to Apple Notes. |
| [NSAttributedString HTML initializer](https://developer.apple.com/documentation/foundation/nsattributedstring/init(html:options:documentattributes:)) | Documented by Apple for Foundation. It is not a Notes import API. |
| [Accessibility (AXUIElement)](https://developer.apple.com/documentation/applicationservices) | Documented by Apple as a general UI API. Notes does not publish a checklist-specific accessibility guide. |
| [WWDC25: Develop for Shortcuts and Spotlight with App Intents](https://developer.apple.com/videos/play/wwdc2025/260/) | Documented by Apple for apps adopting App Intents. It does not describe Notes' actions. |
| [What's new in Shortcuts](https://support.apple.com/en-us/101583) | Documented by Apple. Create Note and Append to Note gained Rich Text. The page does not mention Markdown or checklists. |
| [Import or share notes and files](https://support.apple.com/en-us/102223) | Documented by Apple. On macOS Tahoe 26 and later, Import Markdown converts Markdown syntax to rich text. Imports land in an Imported Notes folder. |
| [Import, export, and print notes](https://support.apple.com/guide/notes/import-export-and-print-notes-not201900c07/mac) | Documented by Apple. File > Import Markdown, File > Export To Markdown, Edit > Copy as Markdown, and paste of Markdown "appears as formatted headings, lists, and more." |
| [Add lists in Notes](https://support.apple.com/guide/notes/add-lists-apd93c815aa0/mac) and [Write and format notes](https://support.apple.com/guide/notes/write-and-format-notes-not9474646a9/mac) | Documented by Apple. Checklists require upgraded iCloud notes or notes stored on the Mac. Create and toggle them in the Notes UI. |
| [Keyboard shortcuts in Notes](https://support.apple.com/guide/notes/keyboard-shortcuts-and-gestures-apd46c25187e/mac) | Documented by Apple. Checklist is Shift-Command-L. Bulleted, dashed, and numbered lists, title/heading/subheading/body/monostyled, block quote, table, and link each have a shortcut. Mark or unmark a checklist item is Shift-Command-U. |
| `/System/Applications/Shortcuts.app` sdef, via `sdef /System/Applications/Shortcuts.app` | Documented by Apple. Shortcuts Events can `run` an existing shortcut with input. It cannot create a shortcut. |
| `shortcuts(1)` on this Mac (`shortcuts help run`, `shortcuts help sign`) | Apple's CLI runs or signs a shortcut. It has no import subcommand. |
| `/System/Applications/Notes.app/Contents/Resources/Metadata.appintents/extract.actionsdata` (`version` 3.0, toolsVersion `27A200c`) | Apple-shipped metadata |
| Notes binary strings in `/System/Applications/Notes.app/Contents/MacOS/Notes` | Apple-shipped copy |
| [Apple Developer Forums thread 775692](https://developer.apple.com/forums/thread/775692) | Forum discussion, not a specification. The posted `body` of a checklist note is an ordinary `<ul>`, and a reply says checkmarks are separate from that HTML. The page returned HTTP 403 when fetched directly; the HTML is from the public snippet. |
| This session's AppleEvents to Notes | Observed here. They timed out. No scratch note was created. |

## What the Notes dictionary actually contains

`Notes.sdef` class `note` has `name`, `id`, `container`, `body` ("the HTML content of the note"), `plaintext` (read-only), dates, `password protected`, and `shared`. There is no checklist, paragraph-style, or table class. Attachments are a separate element. A comment in the dictionary says a hidden `contents` property exists so a script can `make new attachment with data myFile`. That is the only attachment-write hint in the dictionary. URL, name, and content identifier on an attachment are read-only.

JXA would send the same commands. It does not grow the dictionary.

## App Intents shipped inside Notes.app

`extract.actionsdata` lists 51 actions. The ones that matter for rich notes:

| Action | Metadata title | Opens Notes | Parameters that matter |
| --- | --- | --- | --- |
| `CreateNoteLinkAction` (`Notes.CreateNoteIntent`) | Create Note | no | Name, Contents, Folder, **Interpret as Markdown** |
| `AppendToNoteLinkAction` (`Notes.AppendToNoteIntent`) | Append to Note | no | Operation (`append`, `prepend`), Note, Text, Section Title, Ignore Empty Lines, **Interpret as Markdown** |
| `CreateChecklistItemLinkAction` | Append Checklist Item | no | Name, Note |
| `SetChecklistItemCheckedLinkActionv2` | Set Checklist Items Checked | no | Change (`check`, `uncheck`, `toggle`), Checklist Item, Note |
| `DeleteChecklistItemsLinkAction` | Delete Checklist Items | no | Checklist Items |
| `CreateTableLinkAction` | Add Table to Note | no | Name, Values (`csvString`), Note |
| `AddFileAttachmentLinkAction` | Add File to Note | no | Name, File, Note |
| `AddLinkAttachmentLinkAction` | Add Link | no | Name, URL, Note |
| `SetParagraphStyleLinkAction` | Set Paragraph Style | **yes** | Paragraph Style only |
| `ApplyFormattingLinkAction` | Apply Formatting to Selected Text | **yes** | Bold, Italic, Underline, Strikethrough, each `enable` / `disable` / `toggle` |
| `EmphasisLinkAction` | Apply Emphasis to Selected Text | **yes** | Emphasis Color |
| `ReplaceSelectionLinkAction` | Replace Selected Text | **yes** | Text |

`ParagraphStyle` cases in that file: Title, Heading, Subheading, Body, Monostyled (`fixedWidth`), Caption, Bulleted List, Dashed List, Numbered List, Checklist (`listTodo`).

`ChecklistItemEntity` properties: `text` (Text), `checked` (Checked), `note` (Note). `VisibleChecklistItemsQuery` has **no** parameters, so the metadata does not show a "checklist items in this note" filter. `NoteEntity` has `content`, folder, pin, tags, attachments, and dates. `content`'s fidelity (plain, HTML, or Markdown) is not stated.

Strings in the Notes binary, next to those parameters:

- "When enabled, the contents are parsed as Markdown and rendered with formatting (headings, lists, code blocks, etc.)."
- "Unable to interpret text as Markdown because Markdown formatting is not supported for IMAP or Exchange accounts."

So Markdown import is an iCloud / On My Mac feature in this build, matching Apple's checklist requirement for upgraded iCloud notes or on-Mac notes. That string is not a public support article.

`openAppWhenRun` is false for create, append, checklist item, checklist check, and table. It is true for paragraph style, character formatting, emphasis, and replace-selection. Those four act on the current selection and bring Notes forward. They are a poor agent API.

## Capability matrix

"HTML body" means AppleScript or JXA `note.body`. "Markdown intent" means Create Note or Append to Note with Interpret as Markdown. "Checklist intents" means Append Checklist Item and Set Checklist Items Checked. "Selection intents" means Set Paragraph Style, Apply Formatting, Emphasis, and Replace Selected Text.

| Element | Reliable for Pome? | Mechanism | Evidence | Caveat |
| --- | --- | --- | --- | --- |
| Paragraphs | Yes, already shipped | HTML body `<div>` / `<p>` | sdef `body` is HTML. Pome whitelist allows it. | Live readback was not repeated this session. |
| Title / heading / subheading | Likely, two different results | HTML `<h1>`–`<h3>` **or** Markdown `#` / `##` / `###` | sdef plus whitelist. Support guide names Title, Heading, Subheading. ParagraphStyle enum has those three. Import Markdown "converts Markdown syntax to rich text." | HTML headings are not documented as the named paragraph styles. Forum 775692 shows a title coming back as a sized `<div><b><span>`, not `<h1>`. Selection intent can apply the named style but opens Notes. |
| Bold, italic, underline, strikethrough | Bold/italic/strike likely via HTML. Underline has no Markdown spelling here. | HTML `<b>`, `<i>`, `<u>`, `<s>` already allowed. Formatting intent can toggle all four on the selection. | Whitelist. ApplyFormattingLinkAction. Support keyboard shortcuts. | Formatting intent needs the Notes UI in front. Underline is not in the experimental Markdown subset. |
| Bulleted list | Likely | HTML `<ul><li>` or Markdown `-` | Whitelist. Support guide. ParagraphStyle `listBullet`. | HTML list vs the named list style may differ. Not rechecked live. |
| Numbered list | Likely | HTML `<ol><li>` or Markdown `1.` | Same as bullets. ParagraphStyle `listNumbered`. | Same caveat. |
| Dashed list | Not from HTML or CommonMark | ParagraphStyle `listDash`, or Shift-Command-8 | Support guide and the enum. The HTML whitelist rejects `apple-dash-list`. | Selection intent opens Notes. No Markdown spelling. |
| Checklist, unchecked | **Not from HTML body.** Plausible from App Intents. | Append Checklist Item, or Markdown `- [ ]` if Interpret as Markdown maps task lists. UI: Shift-Command-L. | Support guide requires the Notes UI or upgraded/on-Mac notes. Forum 775692: HTML has no checkbox syntax. Metadata has the intent and `listTodo`. | **Not created live here.** Task-list Markdown is a hypothesis, not a result. |
| Checklist, checked, and toggle | **Not from HTML body.** The check/uncheck/toggle intent is the documented-in-metadata path. | `CheckedChangeOperationType`: check, uncheck, toggle. UI: click the circle, or Shift-Command-U. | Metadata plus the support guide. `ChecklistItemEntity.checked` is the read property. | **Not toggled live here.** The checklist query has no note filter. |
| Monostyled / code | Partial | HTML `<font face="Menlo">` is inside today's whitelist. ParagraphStyle `fixedWidth`. Markdown fences are named in the binary string ("code blocks"). | Whitelist `face` and `font-family`. Support shortcut Shift-Command-M. | A font face is not proof of the Monostyled paragraph style. |
| Block quote | Likely as HTML | `<blockquote>` is whitelisted. UI shortcut Command-'. | Whitelist and support guide. | Not a ParagraphStyle case. Fidelity of quote styling after HTML import was not rechecked live. |
| Link | Likely | HTML `<a href>` already allowed. Add Link intent. UI Command-K. | sdef, whitelist, AddLinkAttachmentLinkAction. | The intent adds a link attachment, which may be a different object than an inline `<a>`. |
| Table | **Not from HTML body.** Add Table intent takes a CSV string. | `CreateTableLinkAction` `csvString`. UI Option-Command-T. | Pome rejects `<table>` on purpose. Metadata describes "Adds a table into a note." | **Not created live.** `TableEntity` exposes a title, not cells. |
| Image / file attachment | Bytes are not in the HTML body. Two write hints exist. | sdef: `make new attachment with data`. Intent: Add File to Note. | sdef comment. AddFileAttachmentLinkAction. Pome still blocks body edits when attachments exist, so a later HTML replace would be refused. | **Not created live.** Sharing a file to Notes (support article) is a user Share sheet, not an agent API. |
| Markdown file import | Documented, wrong destination for Pome | File > Import Markdown | Support articles above. Files become notes in Imported Notes, not a chosen folder. | Would have written outside a scratch folder, so it was not run. |
| Paste Markdown | Documented UI behavior | Paste, or Edit > Copy as Markdown on the way out | Support guide: pasted Markdown "appears as formatted headings, lists, and more." | Needs Notes in front and Accessibility for UI scripting. Not run. Screen capture was denied (`screencapture` could not create an image). |
| Direct NoteStore.sqlite writes | Do not | — | Notes' scripting dictionary is the supported interface. Writing the live database can corrupt an iCloud account. | Not attempted. A read-only copy was not required once the intents file answered the structure question. |

Speed, sync, and permissions, from Apple's documents rather than from a timed live write:

- AppleScript/JXA needs Automation permission for the process that sends the event. The first event can show a prompt. Notes and macOS own iCloud sync; a local save is not proof another device received it. Pome already documents this in `docs/NOTES-CAPABILITIES.md`.
- Shortcuts run through `shortcuts run` or Shortcuts Events. Apple's CLI does not install a shortcut. Importing one is a user confirmation in Shortcuts. A background run cannot answer a first-run Automation prompt.
- Selection intents and UI scripting (System Events keystrokes, AXUIElement, Format > Checklist) need Notes in the foreground. Accessibility permission is separate from Automation. They are sensitive to focus, locale, and window layout.
- Markdown intents are the best fit for an agent if they work: metadata says they do not open Notes, and the binary refuses them for IMAP and Exchange.
- Nothing here is tied to a public "works on macOS N only" line except Import Markdown and the paste/export wording, which Apple dates to macOS Tahoe 26 / iOS 26. The intents file on this Mac does not set a narrower macOS version on Create Note or the checklist actions (`introducedVersion` `*`). Formatting and paragraph-style actions are marked macOS 15 / iOS 18.

## Round trip

AppleScript can read `body` (HTML) and `plaintext`. It cannot read `checked`. The HTML posted in [forum thread 775692](https://developer.apple.com/forums/thread/775692) for a checklist note is an ordinary list:

```html
<ul>
<li> Not Done</li>
<li>Done</li>
<li>Not Done yet</li>
</ul>
```

The checked item is not marked. A reply on that thread says the checkmarks are separate from the HTML. Replacing `body` with that HTML would not restore checklist state, which is why Pome rejects checklist markup instead of rewriting it. Fetching the thread returned HTTP 403; the HTML above is from the public search snippet of that page, not from a live note on this Mac.

The metadata read path that does have a boolean is `ChecklistItemEntity.checked`, written back with Set Checklist Items Checked. `NoteEntity.content` might be a richer read, but its format is unspecified and was not fetched.

Pome's current `body_html` / `body_text` readback stays the right path for paragraphs, headings-as-HTML, inline styles, links, and ordinary lists. It is the wrong path for checklist state, table cells, and attachment bytes.

## Live session

On 8 October 2026 this agent did not create a scratch folder or any note.

`tell application "Notes" to get name` returned `Notes`. `count of accounts`, `count of windows`, and `name of folder 1` all returned AppleEvent timeout `-1712` (8–120 seconds). The same timeout happened through the installed `pm` (`notes_list_accounts`), which launches `osascript`.

A sample of Notes during the hang showed the main thread idle in the AppKit event loop, and AppleEvent receive threads blocked in `dispatch_sync` onto the main queue. One of those threads was `receiveFrom` for `/usr/libexec/linkd` (pid 687), which had already been running for about six days. After `kill -TERM` on Notes (it exited in about two seconds; it was not force-killed) and `open -a Notes`, the timeout reproduced immediately, again with a `linkd` receive thread waiting on the main queue. Notes was left running.

No TCC log line for `kTCCServiceAppleEvents` was recorded during these attempts, and the events did not fail with `-1743`. This is a stuck reply, not a clean denial. Screen recording permission was denied, so a permission dialog could not be confirmed visually. If a prompt is waiting, the user would approve it under System Settings > Privacy & Security > Automation, for the process that launches `pm` / `osascript` (this agent), allowed to control Notes.

Because of that, these were **not** observed on a real note: HTML heading/list/table/checklist import, Interpret as Markdown, Append Checklist Item, toggling `checked`, or attachment creation. No scratch note remains.

## Decision

Edits stay on `body_text` and `body_html`. `NotesRichText` and `NotesPlaceholder` turn `- [ ]` / `- [x]` and bare `[ ]` / `[x]` lines into placeholder divs inside that HTML. A second pass, only when `shortcuts list` shows `Pome Notes Checklists`, runs `shortcuts run` once per following step: Append Checklist Item, then Set Checklist Items Checked when the marker was `[x]`, or Append to Note with Interpret as Markdown for a later plain line. Rich HTML stays on AppleScript append so document order is preserved. If the shortcut is absent, the placeholders remain and the result says so. Reading native checklist state back from `NoteStore.sqlite` is a follow-up, not this change. Pome does not write that database.

## Recommended agent design

The list below is the investigation's candidate. The Decision section is what shipped. The candidate was:

1. Agents write a small Markdown subset: `#` / `##` / `###`, `**bold**`, `*italic*`, `~~strike~~`, `` `code` ``, fenced code, `-` lists, `1.` lists, `> quotes`, `[label](https://...)`, GFM tables, and `- [ ]` / `- [x]` items.
2. Pome turns that into a plan (`NotesRichText.plan` is the experimental version):
   - `markdown` for Create Note / Append to Note with Interpret as Markdown, aimed at an exact folder the agent already resolved. This is the candidate for headings, lists, code, tables, and possibly checklists.
   - `basicHTML` only for the elements the current whitelist can store. Checklist rows, tables, and images are **left out** of that HTML. A missing checklist item must not be replaced with the characters `- [ ]` or a `<ul>`.
   - `checklistItems` as the fallback if a live Markdown import does not produce `ChecklistItemEntity` rows: Append Checklist Item for each line, then Set Checklist Items Checked for the ones that were `[x]`.
3. Read checklist state back from `ChecklistItemEntity.checked`, not from `body` or `plaintext`. Match items within the note the agent just wrote. Do not trust a query of every visible checklist item until that filter is proven.
4. For dashed lists, underline, emphasis colors, and "apply style to the current selection," tell the agent the Notes UI is required. Do not script Shift-Command-L unless the user has granted Accessibility and expects Notes to come forward.
5. Do not write `NoteStore.sqlite`. Do not claim a local save has synced.

`NotesRichText.plan` stays a test-only Markdown splitter. Production checklist lines go through `NotesPlaceholder`, which writes the placeholder divs the Decision describes. Those tests do not talk to Notes.

## Reminders, briefly

Public EventKit `EKReminder` (`EKReminder.h` in the macOS SDK) has dates, completion, and priority. It has no section and no parent-reminder property.

The Reminders sdef on this Mac (`sdef /System/Applications/Reminders.app`) is more interesting for subtasks: a reminder's `container` is typed as **list or reminder**. That is Apple's scripting dictionary saying a reminder can contain a reminder. There is no `section` class or property. `priority` and `flagged` are real properties. Tags, smart-list rules, and sections are absent.

Reminders' `extract.actionsdata` has a single action, Open List (`TTROpenSmartListAppIntent`). The widget extract adds Toggle Reminder completion. Section types exist as internal symbols in the Reminders binary (`TTRMEditSectionsRouter`, and similar), which only shows that the app has sections, not that an agent can call them.

This was not tried against a live reminder list. The Notes work stays the priority. A follow-up can test `make new reminder at reminder` for subtasks, and should treat sections as unsupported until an intent or dictionary entry appears.

## What the user would need to approve for a live retest

- Automation: the process that runs `pm` allowed to control Notes. If a prompt is still pending from this session, that is the one.
- Optionally, Shortcuts: confirm and run once any shortcut that wraps Create Note (Interpret as Markdown) and Append Checklist Item, then allow it to control Notes.
- Accessibility only if the fallback is UI scripting.
- Do not grant Full Disk Access for a database write. A read-only copy is unnecessary for the next test if the intents path works.
