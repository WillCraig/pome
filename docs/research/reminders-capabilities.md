# Reminders sections, rich text, and the nearby gaps

Investigation for [issue #19](https://github.com/WillCraig/pome/issues/19). This file does not add a tool, change a schema, or call Reminders, Notes, Calendar, or Contacts. Nothing in it was tried against a live store on the machine that wrote it.

Three kinds of evidence are kept apart:

- **Documented by Apple.** A public developer page, or a scripting dictionary a person can open with `sdef`.
- **Reported elsewhere.** Another project's write-up of what it measured. That is not a Pome measurement.
- **Already recorded for Notes.** The Notes half of #19 is the investigation on pull requests [#20](https://github.com/WillCraig/pome/pull/20), [#21](https://github.com/WillCraig/pome/pull/21), and [#23](https://github.com/WillCraig/pome/pull/23), in `docs/research/notes-rich-text.md` on that stack. Those files are not on `main`. This page does not repeat that investigation.

Pome's catalog today writes reminder title, notes (plain text), due date, priority, URL, alarms, and recurrence through EventKit. It does not write tags, subtasks, sections, smart-list rules, assignments, or flags. That boundary is [CAPABILITIES.md](../CAPABILITIES.md).

## Notes, already recorded

The Notes matrix lives in `docs/research/notes-rich-text.md` on the stacked branch. The conclusions that page already drew, which this investigation does not reopen:

| Question from #19 | Recorded answer | Where |
| --- | --- | --- |
| Rich text in note bodies (headings, bold, italic, lists, links) | Paragraphs, a whitelist of HTML, and inline styles are the shipped write. Named paragraph styles and character formatting that act on the selection open Notes. Markdown import is an App Intent on the Notes build that was inspected (Interpret as Markdown), and Apple's support articles date Import Markdown to macOS Tahoe 26. | `notes-rich-text.md` |
| Real checklists, including checked state | AppleScript `body` is HTML and does not carry checked state. Append Checklist Item and Set Checklist Items Checked are App Intents that the inspected Notes build ships. [#23](https://github.com/WillCraig/pome/pull/23) stores `[ ]` / `[x]` placeholders and, when the optional shortcut is installed, converts them. Reading the native checked state back is [#22](https://github.com/WillCraig/pome/issues/22), not this file. | `notes-rich-text.md`, #23 |
| What each approach loses | HTML round-trip loses checklist state and table cells. Selection intents need Notes in front. Direct writes to `NoteStore.sqlite` were rejected. | `notes-rich-text.md` |

Duplicate checklist titles are [#25](https://github.com/WillCraig/pome/issues/25). Native tables are [#26](https://github.com/WillCraig/pome/issues/26). Neither is re-investigated here.

## Reminders matrix

"Shipped" means the tool is in `Sources/PomeCore/Catalog.swift` on `main` and the EventKit bridge implements it. "Not tried here" means this change did not create a reminder.

| Feature | Possible for Pome? | Mechanism | Version notes | Caveats | Recommendation |
| --- | --- | --- | --- | --- | --- |
| Title, notes, due date, priority, completion, alarms, recurrence | Shipped | Public EventKit. [`EKReminder`](https://developer.apple.com/documentation/eventkit/ekreminder) documents start and due date components, completion, completion date, and priority. [`EKCalendarItem`](https://developer.apple.com/documentation/eventkit/ekcalendaritem) documents title, notes, URL, alarms, and recurrence. | EventKit, macOS 14 deployment target of this package | Notes are a string. A saved due date is not a delivered notification. Recurrence behavior is Apple's. | Keep the shipped tools. |
| URL | Shipped as `url` on the reminder tools | `EKCalendarItem.url` is a public property. | Same | [rem](https://rem.sidv.dev/docs/architecture/) reports that some URL-attachment behavior is only on private ReminderKit, not on EventKit's `url`. This page did not compare those two fields on a live reminder. | Keep the EventKit `url` field. Do not add a private attachment writer. |
| Sections inside a list | No public API | EventKit has no section type. [remindctl #14](https://github.com/openclaw/remindctl/issues/14) (steipete, 2026-05-04) says the MacOSX26.4 SDK still has no section field on `EKReminder` or `EKCalendarItem` and no public `EKReminderGroup`. [mcp-server-apple-events #87](https://github.com/FradSer/mcp-server-apple-events/issues/87) says the same for the Sequoia 15 and macOS 26 Tahoe SDKs, and points at a 2021 Developer Forums thread and the WWDC23 EventKit session as not adding it. The Notes investigation's sdef read (`notes-rich-text.md`) found no `section` class. AppleScript is reported as a dead end by the remi internals note. | Public API absent through the macOS 26.4 SDK those projects checked | Private routes exist and are a different product. [remi](https://github.com/mattheworiordan/remi/blob/main/docs/APPLE_REMINDERS_INTERNALS.md) uses private ReminderKit for section records and SQLite plus CRDT token maps for membership, and lists ways a direct database write fails to sync. [remctl](https://github.com/viticci/remctl/blob/main/docs/architecture.md) reads sections from the group-container SQLite and does not write that file. Full Disk Access, an undocumented schema, and iCloud duplication are the costs those projects name. | Do not build. Wait for a public API. |
| Subtasks | Not in EventKit. AppleScript's dictionary admits a parent and does not provide a working list of children. | `EKReminder` has no parent property (Apple's page above; also the header summary in `notes-rich-text.md`). The Reminders sdef on the Mac that produced that note types a reminder's `container` as list or reminder, and has no reminder element on the reminder class. A separate public write-up of Apple Events says `every reminder` and `reminders of list` omit child reminders, and `reminder id` of a child fails with `-1728`, while EventKit `fetchReminders` still returns the child rows without a parent field. | sdef observation is one Mac, recorded on the Notes branch. The enumeration result is that other write-up, not a Pome run. | A create that cannot be listed back is not an agent API. Private ReminderKit is how remctl moves parents with subtasks. | Do not build. A live create-and-list test would be a new investigation, not a catalog tool. |
| Tags | No public API | [apple-reminders-mcp](https://github.com/augustoFranke/apple-reminders-mcp) reports an Objective-C runtime dump of `EKReminder` with no tag property, no `tags` term in the sdef, and a live check that a title containing `#tag` stayed literal text. [rem](https://github.com/BRO3886/rem/) reads and writes hashtags through private ReminderKit and says the private API can disappear. | Those projects' macOS versions, not rechecked here | The group-container database is TCC-protected. Writing it can skip iCloud sync. | Do not build. |
| Flagged | Not in EventKit. Present in the sdef. | The same apple-reminders-mcp page says `flagged` is an AppleScript property and that the bridge is slow (about a second on a small list, much longer on a large one, on that machine). rem uses private ReminderKit first and AppleScript as a fallback. The Notes investigation's sdef note also lists `flagged`. | Not tried here | Automation permission, a second process, and latency. A flag write is not a priority write. Pome's `priority` field is the EventKit integer, already shipped. | Do not build in this catalog. An AppleScript flag tool would be a separate project with its own permission and timeout story. |
| Smart lists | No rule writer. Some of the same questions are already predicates. | EventKit can fetch incomplete, completed, and due reminders. Pome's `reminders_list_reminders` takes a list, a query, due bounds, and `include_completed`. It does not create or edit a smart-list rule. No public "save this smart list" API showed up in the sources above. | Shipped predicates are the package's | A smart list in the Reminders UI is not one of Pome's lists. | Do not add a smart-list writer. Keep the existing search. |
| Assignments | No | Not on `EKReminder`. Not in the sdef summary recorded on the Notes branch. Shared-list assignment is an account feature. | Not tried here | Pome does not join a shared list. | Do not build. |
| Rich text in reminder notes | No | `notes` on `EKCalendarItem` is a string. The catalog stores that string. There is no HTML body in the public reminder type. | Documented by the EventKit pages above | Putting Markdown in the notes field stores those characters. It does not create a Reminders rich-text object. | Do not describe reminder notes as rich text. |
| Rich text in calendar event notes | No, same shape | Event notes are the EventKit string. Invitation editing is already refused. | Shipped boundary in CAPABILITIES | A local event save is not an invitation. | No new work. |
| Contacts notes, photos, groups | Out of the catalog on `main` | [#29](https://github.com/WillCraig/pome/pull/29) proposes contact reads and writes and states that contact notes need `com.apple.developer.contacts.notes`, which that binary does not hold, and that photo bytes are not fetched. Group membership writes are not in that proposal. | Not on `main`. Not retested here. | A status check must not read the address book. That is that pull request's rule. | Do not add notes or photos beside that proposal. |

## What not to build

Sections, tags, subtasks, flagged state, smart-list rules, assignments, reminder rich text, and contact notes or photos. Each one is either missing from the public API or only reachable through a private framework or a database copy. Pome's rule is to report the boundary instead of simulating it. A private ReminderKit or `group.com.apple.reminders` writer would also be a new permission (Full Disk Access or an unsandboxed private framework) that `doctor` does not ask for today.

The one Reminders capability that is real in AppleScript and absent in EventKit is `flagged`. It is still not recommended. The bridge is a different permission from EventKit, the reported latency is high, and the catalog already has priority.

## Proposed follow-ups

This change could not open GitHub issues. The texts below are ready to paste. They are recommendations, not open issues.

**1. Reminders sections stay unsupported**

Title: Reminders sections stay out of the catalog until EventKit exposes them

Body: EventKit through the macOS 26.4 SDK reports checked in remindctl #14 has no section API. Private ReminderKit and the group-container SQLite are how other tools do it, and they say those writes are easy to desync from iCloud. Pome will not add a section tool on that route. Reopen only if Apple ships a public section type. See `docs/research/reminders-capabilities.md`.

**2. Do not spike subtasks until a live list works**

Title: Reminders subtasks need a live create-and-list test before any tool

Body: The sdef allows a reminder to contain a reminder. Apple Events listings have been reported to omit those children, and EventKit returns the rows without a parent. Do not add `reminders_create_subtask` until a scratch list can create a child and then list it back, including after relaunch, without writing the Reminders database. Not started.

**3. Flagged reminders are a separate project**

Title: Decide later whether flagged reminders are worth an AppleScript tool

Body: `flagged` is in the Reminders dictionary and not in EventKit. Other CLIs call it slow and fall back to private ReminderKit. Pome's priority field is the supported control. Do not add a flag tool unless a later product decision accepts the Automation permission and the latency. No prototype in the catalog.

**4. Notes follow-ups that already exist**

No new Notes issue. Checklist readback is #22. Checklist identity is #25. Tables are #26. Rich text limits are the notes research on #20.

## What a Mac would still have to show

This page did not:

- Read a Reminders sdef, an EventKit header, or a live list on the machine that wrote it. The sdef sentences cite `notes-rich-text.md` on the Notes stack.
- Create a section, a subtask, a tag, or a flag.
- Compare `EKCalendarItem.url` with a ReminderKit URL attachment.
- Confirm the macOS 26.4 SDK headers except by citing the remindctl comment that did.

A useful check, if someone wants one later, is read-only: `sdef /System/Applications/Reminders.app` and a search of the installed EventKit headers for `section`. That still would not justify a writer.
