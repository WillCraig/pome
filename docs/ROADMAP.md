# Roadmap

Checked against `main` at `f2a3ded767217dbe03d602e4574994dd21769fcb` (2026-11-18). On 2026-11-30, `origin/main` and `origin/staging` were that same commit. This page was read from the tree. Nothing here was marked shipped by running `pm`, a build, or a test.

A line is shipped only when this tree contains the catalog entry, the bridge, and the doc or skill path named with it. A closed issue is not enough. `pm doctor` reporting `0.2.0` is not a GitHub Release. This repository has no GitHub Release, and the repository is private.

The tagline stays the sentence in [VOICE.md](VOICE.md): local tools so agents can use Calendar, Reminders, and Notes on your Mac. The catalog is wider than that sentence. It also registers Maps, Contacts, and Mail. [Issue #27](https://github.com/WillCraig/pome/issues/27) still sets the order of public work: Calendar is the gap for local agents, and the path to a user is a public, notarized install. That issue is open. It orders work. It does not add tools.

## Shipped

The machine-readable list is `Sources/PomeCore/Catalog.swift`. `docs/TOOLS.md` has 52 `##` headings, one per tool. `site/index.html` and `site/brand/og.html` say 52 tools: 11 Calendar, 10 Reminders, 13 Notes, 2 Maps, 6 Contacts, 8 Mail, and 2 setup tools. The count below is that split.

### Calendar, through EventKit

Eleven tools in `Sources/PomeCore/Catalog.swift`, backend `eventkit`, implemented in `Sources/AppleBridge/`: `calendar_sources`, `calendar_list_calendars`, calendar create/update/delete, `calendar_list_events`, `calendar_get_event`, event create/update/delete, and `calendar_availability`.

Writes cover title, start, end, all-day dates, time zone, availability, notes, location, URL, one recurrence rule, and relative alarms. Listing is a bounded window of at most 366 days. Availability merges busy time on the calendars the caller names. Reads include organizer and attendee metadata.

`writableEvent` in `Sources/AppleBridge/Backend.swift` refuses a mutation when the event has an organizer or attendees, because a write can notify other people. The bridge status lists attendee and invitation writes as unsupported. There is no tool that adds an attendee, edits an RSVP, or sends an invitation.

### Reminders, through EventKit

Ten tools, same catalog and `Sources/AppleBridge/`: list discovery and create/update/delete, plus reminder list/get/create/update/complete/delete. Fields are title, notes, priority, due date, start date, URL, relative alarms, and one recurrence rule.

The same bridge status lists reminder tags, subtasks, smart lists, sections, flagged reminders, and location-alarm writes as unsupported. [research/reminders-capabilities.md](research/reminders-capabilities.md) keeps those off the catalog. A saved due date is not a delivered notification. Completing a recurring reminder can create the next occurrence; that behavior is Apple's.

### Notes, through AppleScript and two optional shortcuts

Thirteen tools, backend `notes`, in `Sources/NotesBridge/` and `scripts/notes.applescript` (kept in sync with `NotesScript.swift`): accounts, folders, folder create/update/delete, note list/get/create/update/append/move/delete, and HTML or text export.

Body writes accept plain text or a conservative HTML subset. A line that is `[ ] item`, `[x] item`, or a Markdown task line is stored as a placeholder. A GitHub-style pipe table is stored as text. HTML `<table>` elements are rejected. When `Pome Notes Checklists` is installed, `NotesChecklistSession.swift` runs it headless and can report `checklist_conversion.status` of `converted` or `placeholders_retained`. `Pome Notes Tables` does the same for `table_conversion`. `pm setup notes-shortcut` and `pm setup notes-tables-shortcut` import those shortcuts and open Shortcuts.app only for the import.

`checklist_conversion.status` and `table_conversion.status` are `converted` only after those shortcut runs return and the session does not restore the placeholder body. The attached message says the lines were handed to `shortcuts run` and that HTML readback does not include native checklist state or table cells. A failed run restores the placeholder text when it still knows that body, reports `placeholders_retained`, and can set `native_items_may_remain` or `native_tables_may_remain` if a step already ran. [research/notes-tables.md](research/notes-tables.md) records that Add Table to Note was not run on a scratch note, so cell contents and placement are unverified. [Issue #24](https://github.com/WillCraig/pome/issues/24) is still the live checklist check, and it is open. Attachment metadata can be returned. Attachment bytes are not.

### Maps, through MapKit

`maps_search_places` and `maps_directions` are backend `mapkit`, in `Sources/MapsBridge/`. Search takes a name or address and an optional region the caller supplies. Directions take coordinates and `automobile`, `walking`, `cycling`, or `transit`. Transit returns a travel time and no steps.

There is no location usage string in `native/Info.plist`. These tools do not read this Mac's location, start turn-by-turn navigation, or save a place.

### Contacts, through the Contacts framework

Six tools, backend `contacts`, in `Sources/ContactsBridge/`: `contacts_list_contacts`, `contacts_get_contact`, `contacts_list_groups`, and contact create/update/delete. A page is at most 100 contacts. Returned fields are names, organization, job fields, birthday, emails, phone numbers, postal addresses, URLs, and `has_image`.

`ContactsStoreClient.createContact` saves with `toContainerWithIdentifier: nil`, so a new contact goes to the default container. Group ids are a filter on list. There is no group create, rename, or membership write. The note field is not fetched. Photo bytes are not fetched. The binary does not hold `com.apple.developer.contacts.notes`.

### Mail, through AppleScript

Eight tools, backend `mail`, in `Sources/MailBridge/` and `scripts/mail.applescript` (kept in sync with `MailScript.swift`): `mail_list_accounts`, `mail_list_mailboxes`, `mail_list_messages`, `mail_get_message`, `mail_move_message`, `mail_create_draft`, `mail_send_message`, and `mail_delete_message`.

List and get return plain content and attachment names, MIME type, size, and downloaded state. They do not return raw source or attachment bytes. `query` is matched against subject and sender in `messageMatches`. The walk stops after `maxMessagesExamined` of 2000. `scan_limited` then sets `has_more` to null. `offset` pages matches inside that walk. It does not resume past the cap.

Filing a message and saving a draft need `read-write`. Sending, and moving a message onto the Trash mailbox Mail identifies, need `full`. `mail_send_message` sends a new outgoing message. It does not send a stored draft. `accepted` true means Mail accepted the send. The result does not confirm remote delivery. `mail_delete_message` refuses a message that is already in that Trash mailbox. Pome does not permanently delete mail. Rules, VIP, plugins, account passwords, reply, forward, and redirect are not tools.

The first Mail command can ask for Automation permission. `doctor` does not read or send mail. Live prompts are the checklist in [MAIL-ACCEPTANCE.md](MAIL-ACCEPTANCE.md). Unit tests do not open Mail or send mail.

### The command, the server, and the skill

`Sources/pm/PomeMain.swift` implements `doctor`, `tools`, `call`, `request-access`, `generate-docs`, `serve`, `setup notes-shortcut`, `setup notes-tables-shortcut`, and `--self-test`. `doctor` calls `pome_health`. `--self-test` does not read app contents.

`serve` is the stdio MCP server in `Sources/PomeCore/MCPServer.swift`. The server name is `pome`. It negotiates `2025-11-25`, `2025-06-18`, `2025-03-26`, and `2024-11-05`. After initialize it accepts `ping`, `tools/list`, and `tools/call`. The catalog is one page. Each request line is limited to 4 MiB.

The skill is `skills/pome/SKILL.md` plus `skills/pome/references/` for calendar, reminders, notes, maps, contacts, mail, and coordination. The launcher is `skills/pome/scripts/pm`. [HERMES.md](HERMES.md), [OPENCLAW.md](OPENCLAW.md), [GROK.md](GROK.md), and [DOTS.md](DOTS.md) point clients at that skill. Installing the skill does not edit MCP configuration and does not grant a permission.

### Modes, journal, and permission setup

The default mode is `read-only`. `read-write` allows ordinary creates, edits, moves, completion, filing mail, and saving a draft. `full` also allows deletions and `mail_send_message`. `POME_MODE` and `--mode` set the same gate. The gate is the kind of operation. It is not a list of calendars, lists, folders, or mailboxes. [CAPABILITIES.md](CAPABILITIES.md) says that in those words.

Mutations take `dry_run` and an optional `request_id`. The journal is `Sources/PomeCore/Journal.swift`. A dry run checks schema and mode and does not write. `safePreflightErrors` in `Sources/PomeCore/Runtime.swift` is the set of failures that stay retryable. Other write failures become `outcome_unknown` so a retry cannot assume the write missed.

`pome_request_access` accepts `calendar`, `reminders`, `contacts`, or `all`. `all` is Calendar and Reminders only. Notes and Mail are Automation prompts on the first real command, not domains of that tool. Maps does not use it. `doctor` reports `notes_automation` and `mail_automation` as `not_tested`, reports shortcut presence from `shortcuts list`, and sets `icloud_sync_verified` to false. Privacy strings in `native/Info.plist` cover calendars, reminders, contacts, and Notes and Mail Apple Events. There is no location string and no mail-password string.

### Version, docs, and the demo site

Two literals say `0.2.0`: `CFBundleShortVersionString` in `native/Info.plist` (`CFBundleVersion` `3`) and `pomeVersion` in `Sources/PomeCore/ToolError.swift`. `pm doctor` and the MCP server info report `pomeVersion`. [CHANGELOG.md](CHANGELOG.md) says the 0.2.0 catalog has 38 tools and no Contacts or Mail tool. The Unreleased section records the eight Mail tools and the 52-tool catalog. Contacts are in the tree and in that 52. They are not described by the 0.2.0 section.

[README.md](../README.md), [CAPABILITIES.md](CAPABILITIES.md), [SETUP.md](SETUP.md), [PRIVACY.md](PRIVACY.md), [INSTALL.md](INSTALL.md), [QUICKSTART.md](QUICKSTART.md), and the skill describe the six apps. `docs/TOOLS.md` and `examples/tools.json` are the generated catalog. [Issue #6](https://github.com/WillCraig/pome/issues/6) is still open. Its done-when list includes this page matching the tree, so this revision does not mark that issue done.

The demo site is `site/index.html` and `site/styles.css`. The mark, icon, favicon, touch icon, and social preview are `site/brand/mark.svg`, `site/brand/icon-512.png`, `site/favicon-32.png`, `site/apple-touch-icon.png`, `site/og.png`, and `site/brand/og.html`. The social preview line is `52 tools · version 0.2.0`. Public copy uses the name Pome. An MIT `LICENSE` is in the tree. No Pome project social account is referenced in the repository. [Issue #14](https://github.com/WillCraig/pome/issues/14) stays open.

### What the green live run covers

The commit status `pome/live-acceptance` on `f2a3ded` is `success`. The harness is `scripts/ci/live_acceptance.py`, scheduled from `main` onto `staging`, on a GitHub-hosted `macos-15` runner. Fixtures use the `pome-ci-<run_id>-` prefix. The journal is a temporary `POME_STATE_DIR`. Mail mutations, when Mail can be scripted, talk to GreenMail on `127.0.0.1`. The script skips shortcut conversion ([#24](https://github.com/WillCraig/pome/issues/24)) and skips iCloud sync, shared reminder lists, and location alarms. A green status is that harness. It is not another device receiving a change, and it is not a notarized binary.

[Issue #48](https://github.com/WillCraig/pome/issues/48) asks to stop spending GitHub-hosted macOS minutes on that job. [CONTRIBUTING.md](../CONTRIBUTING.md) says the job uses `macos-15` only and must not move onto the self-hosted Mac. Those two instructions disagree. This page does not pick one.

## Next

In this order. Each item is a change the current tree can absorb. None of them is already implemented.

### 1. Make the version describe this catalog

A person who reads `pm doctor` or the 0.2.0 changelog section is told there are 38 tools and no Contacts or Mail. The source catalog has 52. The GitHub repository description still says 36 tools.

Done when:

- A new version section in `CHANGELOG.md` describes the 52-tool tree. The 0.2.0 section stays the historical 38-tool text.
- `CFBundleShortVersionString` and `pomeVersion` are that same new string. `pm generate-docs` rewrites the count line in `site/brand/og.html` from the catalog. `docs/TOOLS.md` and `examples/tools.json` are regenerated the same way, not hand-edited.
- The GitHub description names the same tool count and the apps the catalog actually registers. That description is repository metadata, not a file in this tree.

This can land before a notarized binary. It is not a GitHub Release by itself.

### 2. A binary another Mac can run

[Issue #7](https://github.com/WillCraig/pome/issues/7) and the unchecked distribution lines in [#27](https://github.com/WillCraig/pome/issues/27). `./scripts/build.sh` ad-hoc signs with `codesign --sign -` and the identifier `local.pome.cli`. There is no Developer ID, no hardened runtime, no entitlements file, and no notarization ticket. [INSTALL.md](INSTALL.md) says copying that binary to another Mac is outside setup. [SIGNING.md](SIGNING.md) records other projects' macOS 26 reports about ad-hoc EventKit prompts. This repository has not reproduced those reports on a Pome binary.

Done when, on a Mac that has not already granted this identity:

- The owner signs with a Developer ID Application certificate, the hardened runtime, a secure timestamp, and an entitlements file chosen for that macOS version. The certificate stays out of the repository.
- `codesign` and `spctl` are recorded, and `pm request-access` is run once. The write-up says whether a Calendar, Reminders, or Contacts prompt appeared. A grant that already existed does not count.
- The install doc tells a second Mac how to obtain that build. Until that paragraph is true, the supported install remains clone this repository on the Mac that will run `pm` and run `./scripts/build.sh` there.

Making the repository public is a separate owner step after that install story exists. It does not add a second GitHub account. [Issue #14](https://github.com/WillCraig/pome/issues/14) is the same kind of owner step for a project social account: Pome name, the tagline, and `site/brand/` artwork.

### 3. Let the agent see only the containers the user named

`read-write` can create an event on every writable calendar, append every editable note, and file mail in every mailbox the process can see. `full` can delete those and send mail. The mode does not name a calendar, a list, a folder, or a mailbox.

Add an optional scope file in the existing state directory `~/Library/Application Support/pome`. When the file is absent, every call behaves as it does today. When it is present, it holds ids for calendars, reminder lists, note folders, and mailboxes.

Enforcement happens in `Runtime` before `ProductionBackend`, so a refusal never starts a write. Container discovery stays available so the user can copy ids into the file: `calendar_sources`, `calendar_list_calendars`, `reminders_list_lists`, `notes_list_accounts`, `notes_list_folders`, `mail_list_accounts`, `mail_list_mailboxes`, `contacts_list_groups`, `pome_health`, and `pome_request_access`. Event, reminder, note, and message reads, and every mutation, require an id in the file. Maps stay outside the file. They do not read a personal store. Contacts stay outside it until item 5 exists, because a create has no container id to allow. The file may set `contacts` to false, and then every `contacts_*` tool is refused.

The error is a new code `scope_denied`, added to `safePreflightErrors`, with the tool name and the rejected id. It must not be rewritten to `outcome_unknown`. The same `request_id` can be retried after the file changes. `doctor` reports whether the file is absent or loaded, and how many ids it holds. It does not print note bodies, message subjects, or event titles from the file. Tests use a temporary state directory and a fake backend.

### 4. Continue a Mail listing past the first 2000 messages

`mail_list_messages` returns `examined` and, once `scan_limited` is true, sets `has_more` to null. The caller cannot ask for the rest of the mailbox. `offset` only pages matches inside the current walk.

Add a `resume_examined` argument, default 0. The walk skips that many messages, then applies the same 2000-message cap, the same `limit`, and the same subject-or-sender `query`. When the cap stops the walk, the result includes the next `resume_examined` value. `has_more` stays null on that stop, which still means the mailbox did not end. A unit test feeds a fake message list longer than 2000 and checks the second call returns later matches. The test does not launch Mail.

Mail may still build the mailbox message list before that cap, so a large mailbox can still time out. This argument does not change that. Body search stays out of this item. Matching the body reads content and can mark messages read. That is Later.

### 5. Create a contact in the container the user named

`createContact` passes `nil` as the container identifier. The skill tells the agent to say so when the destination account matters. The tool cannot do anything else.

Add `contacts_list_containers`, returning each container's id, name, and the type the Contacts framework reports. Add an optional `container_id` on `contacts_create_contact`. Omitted, the save stays `nil` and current callers keep today's default. Present, the save uses that id, and a missing id is `not_found` before `execute`. Group membership, contact notes, and photo bytes stay out. The fake store in `tests/ContactsBridgeTests/` covers the new argument. The test does not open the address book.

### 6. Watch the Notes shortcuts on one disposable note

The checklist and table code is on `main`. The live result is not. [#24](https://github.com/WillCraig/pome/issues/24) is open: import `Pome Notes Checklists`, confirm `doctor` sees it, write `[ ]` and `[x]` lines, and confirm native items, order, and checked state. Do the same for `Pome Notes Tables` on a second disposable note, and write the cell count, the header, and where the table landed into [research/notes-tables.md](research/notes-tables.md).

This is a person at the Mac. [Issue #36](https://github.com/WillCraig/pome/issues/36) says the permission-prompt plan is not implemented yet, and this page does not pick a test account, a VM, or an MDM profile. The hosted live job continues to skip shortcut import.

If the note does not show the items the shortcut claimed, the next code change teaches the tool result to say the shortcut returned and the cells were not read back. Agents already treat `converted` as "the shortcut was started." They should keep treating it that way until this check is written down. Do not open `NoteStore.sqlite` for the check.

### 7. Draft the meeting follow-up from attendees the event already returned

`skills/pome/references/coordination.md` and [WORKFLOWS.md](WORKFLOWS.md) connect Calendar, Reminders, and Notes. They do not mention Mail. Attendee emails are already on `calendar_get_event`. `mail_create_draft` already saves an unsent plain-text message.

Add one recipe to those two docs and to the coordination section of the skill. The agent copies emails the event payload already contains, calls `mail_create_draft` in `read-write`, and stops when an attendee has no email. The recipe does not call `mail_send_message`, does not add attendees, and does not edit an invited event. No new catalog tool.

## Later

Worth doing after Next. Each one changes a permission boundary, depends on a dictionary this tree has not confirmed, or needs a live measurement the research already asked for.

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
- Contact notes, photo bytes, group create, and group membership writes. Notes need an entitlement this binary does not hold. Photos and membership are a different surface from the six tools that shipped.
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
- Honor `read-only`, `read-write`, and `full`. Mutations keep `dry_run` and an optional `request_id`. Journal behavior in `Sources/PomeCore/Journal.swift` stays as it is, except item 3 adding `scope_denied` to the preflight set.
- Tests use fakes, synthetic identifiers, and a temporary journal. They do not open a personal store, read a personal mailbox, send mail, or raise a permission prompt.
- Tool inputs never become a shell command or AppleScript source.

[Issue #48](https://github.com/WillCraig/pome/issues/48) and [CONTRIBUTING.md](../CONTRIBUTING.md) still disagree about where the live job runs. None of the items above edit that workflow. The release gate stays the hosted status until those two say the same thing.
