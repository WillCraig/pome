# Roadmap

Checked against `staging` at `1795de4` (2026-12-02). This page was read from the tree. Nothing here was marked shipped by running `pm`, a build, or a test.

A line is shipped only when this tree contains the catalog entry, the bridge, and the doc or skill path named with it. A closed issue is not enough. `pm doctor` reporting a version is not a GitHub Release. This repository has no GitHub Release, and the repository is private.

The tagline stays the sentence in [VOICE.md](VOICE.md): local tools so agents can use Calendar, Reminders, and Notes on your Mac. The catalog is wider than that sentence. It also registers Maps, Contacts, and Mail. [Issue #27](https://github.com/WillCraig/pome/issues/27) still sets the order of public work: Calendar is the gap for local agents, and the path to a user is a public, notarized install. That issue is open. It orders work. It does not add tools.

## Shipped

The machine-readable list is `Sources/PomeCore/Catalog.swift`. `docs/TOOLS.md` has 53 `##` headings, one per tool. `site/index.html` and `site/brand/og.html` say 53 tools: 11 Calendar, 10 Reminders, 13 Notes, 2 Maps, 7 Contacts, 8 Mail, and 2 setup tools. The split below is that count.

### Calendar, through EventKit

Eleven tools in `Sources/PomeCore/Catalog.swift`, backend `eventkit`, implemented in `Sources/AppleBridge/`: `calendar_sources`, `calendar_list_calendars`, calendar create/update/delete, `calendar_list_events`, `calendar_get_event`, event create/update/delete, and `calendar_availability`.

Writes cover title, start, end, all-day dates, time zone, availability, notes, location, URL, one recurrence rule, and relative alarms. Listing is a bounded window of at most 366 days. Availability merges busy time on the calendars the caller names; with `calendar_ids` omitted it reads every calendar the process can see. Reads include organizer and attendee metadata.

`writableEvent` in `Sources/AppleBridge/Backend.swift` refuses a mutation when the event has an organizer or attendees, because a write can notify other people. The bridge status lists attendee and invitation writes as unsupported. There is no tool that adds an attendee, edits an RSVP, or sends an invitation.

### Reminders, through EventKit

Ten tools, same catalog and `Sources/AppleBridge/`: list discovery and create/update/delete, plus reminder list/get/create/update/complete/delete. Fields are title, notes, priority, due date, start date, URL, relative alarms, and one recurrence rule.

The same bridge status lists reminder tags, subtasks, smart lists, sections, flagged reminders, and location-alarm writes as unsupported. [research/reminders-capabilities.md](research/reminders-capabilities.md) keeps those off the catalog. A saved due date is not a delivered notification. Completing a recurring reminder can create the next occurrence; that behavior is Apple's.

### Notes, through AppleScript and two optional shortcuts

Thirteen tools, backend `notes`, in `Sources/NotesBridge/` and `scripts/notes.applescript` (kept in sync with `NotesScript.swift`): accounts, folders, folder create/update/delete, note list/get/create/update/append/move/delete, and HTML or text export.

Body writes accept plain text or a conservative HTML subset. A line that is `[ ] item`, `[x] item`, or a Markdown task line is stored as a placeholder. A GitHub-style pipe table is stored as text. HTML `<table>` elements are rejected. When `Pome Notes Checklists` is installed, `NotesChecklistSession.swift` runs it headless and can report `checklist_conversion.status` of `converted` or `placeholders_retained`. `Pome Notes Tables` does the same for `table_conversion`. `pm setup notes-shortcut` and `pm setup notes-tables-shortcut` import those shortcuts and open Shortcuts.app only for the import.

`checklist_conversion.status` and `table_conversion.status` are `converted` only after those shortcut runs return and the session does not restore the placeholder body. The attached message says the lines were handed to `shortcuts run` and that HTML readback does not include native checklist state or table cells. A failed run restores the placeholder text when it still knows that body, reports `placeholders_retained`, and can set `native_items_may_remain` or `native_tables_may_remain` if a step already ran. [research/notes-tables.md](research/notes-tables.md) records that Add Table to Note was not run on a scratch note, so cell contents and placement are unverified. [Issue #24](https://github.com/WillCraig/pome/issues/24) is still the live checklist check, and it is open. Attachment metadata can be returned. Attachment bytes are not.

`limit` and `offset` on `notes_list_notes` are applied in `NotesAdapter.swift` after the AppleScript has returned every matching note, so a page size does not bound the work the script does.

### Maps, through MapKit

`maps_search_places` and `maps_directions` are backend `mapkit`, in `Sources/MapsBridge/`. Search takes a name or address and an optional region the caller supplies. Directions take coordinates and `automobile`, `walking`, `cycling`, or `transit`. Transit returns a travel time and no steps.

There is no location usage string in `native/Info.plist`. These tools do not read this Mac's location, start turn-by-turn navigation, or save a place.

### Contacts, through the Contacts framework

Seven tools, backend `contacts`, in `Sources/ContactsBridge/`: `contacts_list_contacts`, `contacts_get_contact`, `contacts_list_groups`, `contacts_list_containers`, and contact create/update/delete. A page is at most 100 contacts. Returned fields are names, organization, job fields, birthday, emails, phone numbers, postal addresses, URLs, and `has_image`.

`contacts_list_containers` returns each container's id, name, and type. `contacts_create_contact` takes an optional `container_id`; omitted, the save stays `toContainerWithIdentifier: nil` and lands in the default container, and a missing id is `not_found` before the save. Group ids are a filter on list. There is no group create, rename, or membership write. The note field is not fetched. Photo bytes are not fetched. The binary does not hold `com.apple.developer.contacts.notes`.

### Mail, through AppleScript

Eight tools, backend `mail`, in `Sources/MailBridge/` and `scripts/mail.applescript` (kept in sync with `MailScript.swift`): `mail_list_accounts`, `mail_list_mailboxes`, `mail_list_messages`, `mail_get_message`, `mail_move_message`, `mail_create_draft`, `mail_send_message`, and `mail_delete_message`.

List and get return plain content and attachment names, MIME type, size, and downloaded state. They do not return raw source or attachment bytes. `query` is matched against subject and sender in `messageMatches` in `scripts/mail.applescript`, with `mailMessageMatches` as the Swift copy. The walk stops after `maxMessagesExamined` of 2000. `scan_limited` then sets `has_more` to null. `offset` pages matches inside that walk. `resume_examined` skips that many messages before the same cap, and when the cap stops the walk the result returns the next value. `scanMailMessages` in `MailAdapter.swift` is the unit-tested copy of that walk, so continuing past the cap no longer needs a live mailbox.

Filing a message and saving a draft need `read-write`. Sending, and moving a message onto the Trash mailbox Mail identifies, need `full`. `mail_send_message` sends a new outgoing message. It does not send a stored draft. `accepted` true means Mail accepted the send. The result does not confirm remote delivery. `mail_delete_message` refuses a message that is already in that Trash mailbox. Pome does not permanently delete mail. Rules, VIP, plugins, account passwords, reply, forward, and redirect are not tools.

The first Mail command can ask for Automation permission. `doctor` does not read or send mail. Live prompts are the checklist in [MAIL-ACCEPTANCE.md](MAIL-ACCEPTANCE.md). Unit tests do not open Mail or send mail.

### The command, the server, and the skill

`Sources/pm/PomeMain.swift` implements `doctor`, `tools`, `call`, `request-access`, `generate-docs`, `serve`, `setup notes-shortcut`, `setup notes-tables-shortcut`, and `--self-test`. `doctor` calls `pome_health`. `--self-test` does not read app contents.

`serve` is the stdio MCP server in `Sources/PomeCore/MCPServer.swift`. The server name is `pome`. It negotiates `2025-11-25`, `2025-06-18`, `2025-03-26`, and `2024-11-05`. After initialize it accepts `ping`, `tools/list`, and `tools/call`. The catalog is one page. Each request line is limited to 4 MiB.

The skill is `skills/pome/SKILL.md` plus `skills/pome/references/` for calendar, reminders, notes, maps, contacts, mail, and coordination. The launcher is `skills/pome/scripts/pm`. [HERMES.md](HERMES.md), [OPENCLAW.md](OPENCLAW.md), [GROK.md](GROK.md), and [DOTS.md](DOTS.md) point clients at that skill. Installing the skill does not edit MCP configuration and does not grant a permission.

### Modes, journal, permission setup, and the scope file

The default mode is `read-only`. `read-write` allows ordinary creates, edits, moves, completion, filing mail, and saving a draft. `full` also allows deletions and `mail_send_message`. `POME_MODE` and `--mode` set the same gate. The gate is the kind of operation. It is not a list of calendars, lists, folders, or mailboxes. [CAPABILITIES.md](CAPABILITIES.md) says that in those words.

Mutations take `dry_run` and an optional `request_id`. The journal is `Sources/PomeCore/Journal.swift`. A dry run checks schema and mode and does not write. `safePreflightErrors` in `Sources/PomeCore/Runtime.swift` is the set of failures that stay retryable. Other write failures become `outcome_unknown` so a retry cannot assume the write missed.

An optional `scope.json` in the state directory is an allowlist of calendar, reminder-list, note-folder, and mailbox ids, and it can set `contacts` to false. `Sources/PomeCore/Scope.swift` decides a refusal in `Runtime` before the backend, so a refused call never starts a write. The refusal is `scope_denied` with the tool name and the rejected id, and it is in `safePreflightErrors`. Discovery tools stay available so ids can be copied into the file. Opaque ids are the exception. When `scope.json` is present, `containerDenial` calls `unnamedContainer` for any tool whose arguments name an item rather than a container, and `unnamedContainer` always returns a denial. So `calendar_get_event`, `calendar_update_event` and `calendar_delete_event` without `calendar_id`, `reminders_get_reminder`, `reminders_complete_reminder`, `reminders_delete_reminder`, `reminders_update_reminder` without `list_id`, all five note tools that take a `note_id`, `notes_list_notes` without `folder_id`, and both `mail_create_draft` and `mail_send_message` are refused for as long as the file exists. Mail's read and delete tools are the exception inside Mail, because `mailboxID(fromMessage:)` parses the mailbox out of `m~account~box~n`. Item 1 under Next is the same treatment for the other three apps.

`pome_request_access` accepts `calendar`, `reminders`, `contacts`, or `all`. `all` is Calendar and Reminders only. Notes and Mail are Automation prompts on the first real command, not domains of that tool. Maps does not use it. `doctor` reports `notes_automation` and `mail_automation` as `not_tested`, reports shortcut presence from `shortcuts list`, and sets `icloud_sync_verified` to false. Privacy strings in `native/Info.plist` cover calendars, reminders, contacts, and Notes and Mail Apple Events. There is no location string and no mail-password string.

### Version, docs, and the demo site

The version is derived from git (`VERSION` plus `scripts/version.ts`) and stamped at build time. `pm doctor` and the MCP server info report the computed `pomeVersion` (`Sources/PomeCore/ToolError.swift`, stamped into `Sources/PomeCore/PomeGeneratedVersion.swift`); the embedded `native/Info.plist` holds fake `0.0.0` / `0` fallbacks until the stamp and holds the same version and first-parent build number after. `pr-check.yml` runs the version check (stamped files plus a hardcoded-version scan) on every pull request into `staging` and `main`. [CHANGELOG.md](../CHANGELOG.md) has a `0.3.0` section for the 52-tool tree and an Unreleased section for `contacts_list_containers`, which takes the catalog to 53. [Issue #51](https://github.com/WillCraig/pome/issues/51) is still open for one reason: its acceptance also covers the GitHub repository description, and that description still says 52 tools while the catalog has 53. The version, changelog, and generated files are otherwise in step.

[README.md](../README.md), [CAPABILITIES.md](CAPABILITIES.md), [SETUP.md](SETUP.md), [PRIVACY.md](PRIVACY.md), [INSTALL.md](INSTALL.md), [QUICKSTART.md](QUICKSTART.md), and the skill describe the six apps, `scope.json`, `resume_examined`, and `container_id`. `docs/TOOLS.md` and `examples/tools.json` are the generated catalog. [Issue #6](https://github.com/WillCraig/pome/issues/6) keeps one unchecked item, a reader who installs, authorizes, and sees the limits without reading Swift. [DEVELOPMENT.md](DEVELOPMENT.md) still counts Contacts as 6 while the catalog has 7.

The demo site is `site/index.html` and `site/styles.css`. The mark, icon, favicon, touch icon, and social preview are `site/brand/mark.svg`, `site/brand/icon-512.png`, `site/favicon-32.png`, `site/apple-touch-icon.png`, `site/og.png`, and `site/brand/og.html`. The social preview line carries the catalog count and the git-derived version, regenerated by `pm generate-docs`. Public copy uses the name Pome. An MIT `LICENSE` is in the tree. No Pome project social account is referenced in the repository. [Issue #14](https://github.com/WillCraig/pome/issues/14) stays open.

### What the green live run covers

The harness is `scripts/ci/live_acceptance.py`, dispatched from `main` onto `staging`, on a GitHub-hosted `macos-15` runner. Fixtures use the `pome-ci-<run_id>-` prefix. The journal is a temporary `POME_STATE_DIR`. Mail mutations, when Mail can be scripted, talk to GreenMail on `127.0.0.1`. The script skips shortcut conversion ([#24](https://github.com/WillCraig/pome/issues/24)) and skips iCloud sync, shared reminder lists, and location alarms. A green status is that harness. It is not another device receiving a change, and it is not a notarized binary. The last scheduled record on `main` at `f2a3ded` was a success on 2026-11-29 and a failure on 2026-11-30 in the decide step; [#59](https://github.com/WillCraig/pome/pull/59) has since made the job dispatch-only.

Neither workflow runs `swift test`. `pr-check.yml` runs only the Python harness self-check, and the live job builds with `scripts/build.sh --binary-only`, which runs `--self-test`. The unit suites in `tests/` are the only automated coverage of `Runtime`, `Journal`, `Scope`, and the Notes and Mail adapters, and they run on a developer's Mac or nowhere.

## Next

In this order. Each item is a change the current tree can absorb. None of them is already implemented.

### 1. Let the scope file name an opaque id

With `scope.json` present, `calendar_get_event`, `reminders_get_reminder`, `reminders_complete_reminder`, `reminders_delete_reminder`, `notes_get_note`, `notes_update_note`, `notes_append_note`, `notes_delete_note`, and `notes_export_note` all return `scope_denied`, because `containerDenial` in `Sources/PomeCore/Scope.swift` has no container to compare against. A person who turns the allowlist on can no longer read one event or append to a note in a folder they allowed.

Do what Mail already does: resolve the parent container from the id, then apply the allowlist. Mail parses the mailbox out of `m~account~box~n`. For EventKit, read the object and take its `calendarIdentifier`; a read is not a write, so the "refusal never starts a write" rule still holds. For Notes, look the note up and compare its folder. A resolved container that is not in the file stays `scope_denied` with the container id in `details.id`, not the opaque one.

Done when a scope file that names a calendar, a reminder list, and a note folder allows `calendar_get_event`, `reminders_get_reminder`, and `notes_append_note` for items inside them, still refuses items outside them, and `ScopeTests.swift` covers both directions without a real store.

### 2. Run the unit suite in CI

Nothing runs `swift test`. `pr-check.yml` is a Python self-check only, and the live job runs `--self-test`, which covers dates, recurrence, and alarms but not `Runtime`, `Journal`, `Scope`, or the adapter response checks. A regression in the mode gates, the retry journal, or a Notes/Mail outcome mapping can land with every check green.

Add a job that runs `swift test` on a hosted macOS runner for pull requests into `staging` and `main`. It uses fake stores, so it needs no TCC, no Apple account, and no app launch. Keep the live suite separate: this job must not seed permissions or open Mail or Notes.

Done when a pull request that breaks a test in `tests/PomeCoreTests` fails a required check, and a reviewer sees the suite's result on the pull request.

### 3. Let `pm journal` list and clear saved request results

The journal stores every completed `request_id` result in `requests.sqlite3` and keeps it until the state directory is deleted. `PRIVACY.md` warns that the rows can hold titles, notes, and recipients, and a `notes_append_note` result carries the note's HTML. Today the only way to inspect or clear that is `sqlite3` by hand.

Add `pm journal list` and `pm journal clear [--older-than <duration>]`. List prints the request id, tool name, status, and timestamp, not the stored result. Clear deletes rows and reports the count. Neither command reads an Apple app, and neither needs a mode above `read-only`.

Done when a person can see how many saved results exist, clear them, and read about it in `PRIVACY.md`, with a unit test on a temporary state directory.

### 4. A tool filter for `pm serve`

`pm serve --mode read-only` still publishes all 53 tools, including the eight Mail tools and every delete. A client that should only read a calendar has to trust the mode gate for a surface it never intended to expose.

Add `--only calendar,reminders` (repeatable or comma-separated) so `tools/list` returns just those tools and `tools/call` refuses the rest with `unknown_tool`. The mode gate stays as it is; this narrows the catalog, it does not widen it. `doctor` reports the filter.

Done when a server started with `--only calendar` lists 11 tools, refuses `notes_get_note`, and `MCPServer` tests cover the filtered list and the refusal.

### 5. Make `notes_list_notes` page inside the script

`NotesAdapter.swift` removes `limit` and `offset` from the payload before it reaches AppleScript, and `listNotes` in `scripts/notes.applescript` fetches `every note of folderRef` and reads metadata for each one. `normalizeResponse` then sorts and slices in Swift. A `limit` of 10 still walks the whole account, which is what makes a large Notes account hit the 60-second timeout.

Move the walk into the script so it stops after `offset + limit` matches and returns `has_more`, then keep the adapter's sort stable so page boundaries do not move. This is the same shape Mail uses.

Done when the script stops early, `notes_list_notes` still returns the same ordering for a fixed fixture, and a test in `tests/NotesBridgeTests` shows the script was asked for one page.

### 6. Give the cycling branch the same availability guard as the other MapKit calls

`mapTransport` in `Sources/MapsBridge/MapKitClient.swift` returns `.cycling` inside `#if compiler(>=6.2)` with no `#available(macOS 26, *)` check. `mapItem`, `coordinate(of:)`, and `addressLine(of:)` in the same file each pair the compiler check with an availability check, and the package deploys to macOS 14. `MKDirectionsTransportType.cycling` is a macOS 26 API, so this is the one macOS 26 symbol in the file behind only a compiler check. CI uses Swift 6.1, which takes the `#else` branch and throws `unsupported`, so nothing has compiled `.cycling` yet; the first build on a macOS 26 toolchain is where the missing availability check would surface.

Wrap the branch in `if #available(macOS 26, *)`, keep the `unsupported` message for older systems, and say in the tool description that cycling needs macOS 26.

Done when the branch compiles under a macOS 26 SDK, the Maps test asserts `unsupported` on a macOS 14 target, and the description names the requirement.

### 7. Report a journal write failure honestly

`Runtime.call` writes the result to the journal after the backend returns. If `journal.finish` throws, the `CocoaError` branch returns `local_state_error`, so a write that already happened is reported as a failure, and the row stays `pending`. The next identical retry then returns `outcome_unknown` for good, because `reserve` treats a `pending` row as an unknown outcome.

Return the backend's success with a `journal` field that says the result was not saved, and leave the row `retryable` so the reservation can be reused. Test with a state directory that becomes unwritable between the reserve and the finish.

Done when a completed write is reported as `ok: true` with `journal.saved: false`, and the error path is covered in `JournalTests`.

### 8. Require explicit calendars for `calendar_availability`

Omitting `calendar_ids` on `calendar_availability` passes `nil` to `predicateForEvents`, which reads every calendar the process can see, including subscribed and birthday calendars. The tool description says "selected local calendars", and a free/busy answer should not depend on a subscribed holiday feed.

Make `calendar_ids` required for availability, or default it to the writable local calendars and return the calendars it used. The merge and gap logic stays as it is.

Done when a call without `calendar_ids` either fails with `invalid_argument` or returns the calendars it used, and [CAPABILITIES.md](CAPABILITIES.md) says which.

### 9. Fix the demo page for reduced motion and screen readers

`site/main.js` returns early at `if (reduce) return;` before it binds the Replay click handler, so with **Reduce Motion** on the Replay button renders enabled and does nothing. During play the terminal is set `aria-hidden`, and `#demo-sr` has no `aria-live`, so a screen-reader user hears nothing while the script types.

Bind Replay in both branches, disable it when motion is reduced, and give the status line `role="status"` with `aria-live="polite"` so the finished transcript is announced once.

Done when keyboard and VoiceOver users can replay or skip the demo, and the page passes a manual check with Reduce Motion enabled.

## Later

Worth doing after Next. Each one changes a permission boundary, depends on a dictionary this tree has not confirmed, or needs a live measurement the research already asked for.

### A binary another Mac can run

[Issue #7](https://github.com/WillCraig/pome/issues/7) and the unchecked distribution lines in [#27](https://github.com/WillCraig/pome/issues/27). `./scripts/build.sh` ad-hoc signs with `codesign --sign -` and the identifier `local.pome.cli`. There is no Developer ID, no hardened runtime, no entitlements file, and no notarization ticket. [INSTALL.md](INSTALL.md) says copying that binary to another Mac is outside setup. [SIGNING.md](SIGNING.md) records other projects' macOS 26 reports about ad-hoc EventKit prompts. This repository has not reproduced those reports on a Pome binary.

Done when, on a Mac that has not already granted this identity:

- The owner signs with a Developer ID Application certificate, the hardened runtime, a secure timestamp, and an entitlements file chosen for that macOS version. The certificate stays out of the repository.
- `codesign` and `spctl` are recorded, and `pm request-access` is run once. The write-up says whether a Calendar, Reminders, or Contacts prompt appeared. A grant that already existed does not count.
- The install doc tells a second Mac how to obtain that build. Until that paragraph is true, the supported install remains clone this repository on the Mac that will run `pm` and run `./scripts/build.sh` there.

Making the repository public is a separate owner step after that install story exists. It does not add a second GitHub account. [Issue #14](https://github.com/WillCraig/pome/issues/14) is the same kind of owner step for a project social account: Pome name, the tagline, and `site/brand/` artwork.

### Watch the Notes shortcuts on one disposable note

The checklist and table code is on `staging`. The live result is not. [#24](https://github.com/WillCraig/pome/issues/24) is open: import `Pome Notes Checklists`, confirm `doctor` sees it, write `[ ]` and `[x]` lines, and confirm native items, order, and checked state. Do the same for `Pome Notes Tables` on a second disposable note, and write the cell count, the header, and where the table landed into [research/notes-tables.md](research/notes-tables.md).

This is a person at the Mac. [Issue #36](https://github.com/WillCraig/pome/issues/36) says the permission-prompt plan is not implemented yet, and this page does not pick a test account, a VM, or an MDM profile. The hosted live job continues to skip shortcut import.

If the note does not show the items the shortcut claimed, the next code change teaches the tool result to say the shortcut returned and the cells were not read back. Agents already treat `converted` as "the shortcut was started." They should keep treating it that way until this check is written down. Do not open `NoteStore.sqlite` for the check.

### Location alarms, with a location prompt

`Serialization.swift` already returns `has_location` and `proximity` for an alarm it reads. Writes only construct `EKAlarm(relativeOffset:)`. "Remind me when I arrive" is a normal Reminders request the catalog cannot save. A structured location is a new permission. `native/Info.plist` has no location usage string, and `doctor` does not start a location session. Add the alarm only together with a usage string, a prompt the user asked for, and a `doctor` line that says location is part of this binary. Relative alarms stay the default. This does not read location history and does not start navigation.

### Checklist readback for one note, without Full Disk Access

Agents can write `[x]` and cannot read the circle back. AppleScript HTML does not carry it. [Issue #22](https://github.com/WillCraig/pome/issues/22) specifies a copy of `NoteStore.sqlite` and Full Disk Access. [PRIVACY.md](PRIVACY.md) says this binary does not read that database and does not need Full Disk Access. Those two cannot both be the plan.

The later path is a shortcut or App Intent that returns checklist items for one note id, opt-in the same way `Pome Notes Checklists` is opt-in, with `doctor` still only running `shortcuts list`. The Notes metadata recorded in [research/notes-rich-text.md](research/notes-rich-text.md) gives `VisibleChecklistItemsQuery` no parameters, so a per-note filter was not in that extract. If a current Notes build still has no way to address one note, stop. Do not ship the sqlite reader to fill the gap.

### A reply that Mail's dictionary can actually thread

The catalog has no reply, forward, or redirect tool, and `mail_send_message` cannot send a stored draft. Add a reply only after reading the Mail scripting dictionary and finding a real reply command or an in-reply-to field the script can set. The tool sends a new message in `full` mode, keeps `remote_delivery_confirmed` false, and uses its own `request_id`. If the dictionary cannot thread the message, the tool is named as a new message that quotes text. It is not named a reply.

### One attachment, written to a path the caller supplies

List and get already return the attachment name, MIME type, size, and downloaded flag. They do not return bytes. A later tool takes one message id and one attachment index, checks `file_size` against a cap small enough to stay under the 4 MiB MCP line limit, and writes the bytes to an absolute path the caller passed. The JSON result contains the path and the size. It does not inline the bytes. The tool does not zip a mailbox and does not save every attachment on a message.

### Flagged reminders, only after a timing measurement

`flagged` is an AppleScript property. It is not an EventKit field, and it is not `priority`. [research/reminders-capabilities.md](research/reminders-capabilities.md) leaves it out because the bridge would be a second Automation permission and other clients have reported it as slow. Revisit only if a scratch list and a large list are timed on this Mac and the latency is acceptable. Until that note exists, priority remains the control the catalog offers.

### Subtasks, only after a create can be listed back

The Reminders dictionary allows a reminder to contain a reminder. EventKit has no parent field, and listings have been reported to omit children. There is no `reminders_create_subtask`. Add one only after a scratch list can create a child and list it back, including after relaunch, without writing the Reminders database. If the child cannot be listed, the tool stays out.

### Place names as direction endpoints

`maps_directions` requires four coordinates. The skill already says to call `maps_search_places` and copy the coordinates. Add name or address fields on directions only if that two-step is a repeated agent failure. The tool would geocode through the existing search and then route. It still would not read this Mac's location, and it still would not start navigation.

## Out of scope

These stay out. The research and the bridge already gave the reason. A later macOS release that adds a public API is what would reopen them.

- Reminders sections, tags, smart-list rules, and assignments. Private ReminderKit and the group-container database are not a Pome writer. [research/reminders-capabilities.md](research/reminders-capabilities.md) says a direct database write is easy to desync from iCloud.
- Contact notes, photo bytes, group create, and group membership writes. Notes need an entitlement this binary does not hold. Photos and membership are a different surface from the seven tools that shipped.
- Calendar attendee, RSVP, and invitation writes. `Backend.swift` blocks them because the write can notify other people. A local event save is not an invitation.
- Mail rules, VIP, plugins, account passwords, server settings, and permanent deletion. Trash is the account Trash mailbox Mail identifies. A message already there is refused.
- Forcing iCloud sync, or setting `icloud_sync_verified` to true from this Mac. A local readback shows local persistence. Another device has to be checked before anyone claims propagation.
- A scheduler, a listening port, a model API, or an Apple ID password inside `pm`. The host agent owns the schedule. [WORKFLOWS.md](WORKFLOWS.md) already says a cloud scheduler cannot read these stores while the Mac is offline.
- Reading or writing `NoteStore.sqlite`, and Full Disk Access as a setup step. `doctor` does not look for the database.

## How a change lands

Feature pull requests target `staging`. Promotion to `main` waits for a green `pome/live-acceptance` status on that `staging` head. A merge to `staging` does not close an issue. This page references issue numbers so the work can be found. It does not close them.

For a new tool:

- Register the `snake_case` name in `Sources/PomeCore/Catalog.swift` and dispatch it from `Sources/pm/ProductionBackend.swift`.
- Keep the schema subset in `Sources/PomeCore/Validation.swift`.
- Regenerate `docs/TOOLS.md`, `examples/tools.json`, and the tool count in `site/brand/og.html` with `pm generate-docs`.
- Honor `read-only`, `read-write`, and `full`. Mutations keep `dry_run` and an optional `request_id`. Journal behavior in `Sources/PomeCore/Journal.swift` stays as it is, except item 7 above changing what a failed journal write reports.
- Add the tool to `scopeDenial` in `Sources/PomeCore/Scope.swift`, and to the allow-or-refuse test in `ScopeTests.swift`.
- Add the tool to the per-app list in `scripts/ci/live_acceptance.py`.
- Tests use fakes, synthetic identifiers, and a temporary journal. They do not open a personal store, read a personal mailbox, send mail, or raise a permission prompt.
- Tool inputs never become a shell command or AppleScript source.

[Issue #48](https://github.com/WillCraig/pome/issues/48) is closed, and `live-acceptance.yml` now matches [CONTRIBUTING.md](../CONTRIBUTING.md) as a `workflow_dispatch` job on `macos-15`. None of the items above edit that workflow. The release gate stays the hosted status until a promotion run says otherwise.
