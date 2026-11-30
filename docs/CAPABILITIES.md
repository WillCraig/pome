# Capability boundaries

The current machine-readable catalog from `"$HOME/.local/bin/pm" tools` is the authoritative tool/schema list. On this tree it is 53 tools: 11 Calendar, 10 Reminders, 13 Notes, 2 Maps, 7 Contacts, 8 Mail, and the two setup tools `pome_health` and `pome_request_access`. [TOOLS.md](TOOLS.md) describes that catalog for humans. This table describes the package's intended automation surface and the native app features that still need the Apple UI.

| Area | Structured operations | Boundary |
| --- | --- | --- |
| Calendar containers | List sources/calendars; create, edit, delete supported calendars | Existing writable sources only; does not sign in accounts, subscribe accounts, or administer iCloud sharing |
| Calendar events | Bounded listing/search, get, create, patch, delete, move by calendar assignment | Destination/provider writability applies; existing events with an organizer or attendees cannot be edited, moved, or deleted |
| Calendar scheduling | Start/end, all-day events, timezone, URL, location, notes, event busy/free/tentative/unavailable status, free-time calculation | Availability calculations are local to the chosen calendars and supplied interval |
| Calendar repetition and alerts | Basic and advanced recurrence selectors, relative alarms, and supported recurrence edit spans | Read the live schema for valid selector ranges/combinations; Apple/provider rules can reject values |
| Event attendees | Read exposed attendee/organizer metadata | No attendee creation, RSVP editing, invitation-sending controls, or attendees' private free/busy |
| Reminders containers | List sources/lists; create, edit, delete supported lists | Existing writable sources; no account sign-in or smart-list rule administration |
| Reminders tasks | Listing/search/get, create, patch, complete/reopen, move, delete | Returned IDs and list writability determine actual scope |
| Reminder scheduling | Date-only or timed due dates, notes, URL, priority, supported alarms and recurrence | Saved data does not prove notification delivery; Apple's recurring-task behavior remains authoritative |
| Advanced Reminders UI | — | Tags, subtasks, sections, smart lists, assignments, and native flags are not structured-write controls here. The findings matrix is [research/reminders-capabilities.md](research/reminders-capabilities.md) |
| Notes organization | Accounts/folders/metadata; create, rename, delete folders; move supported notes | AppleScript account/folder behavior applies; shared and protected content may fail |
| Note text | Search/get, create, append or replace supported basic text/HTML, title-only updates, delete; HTML/text export | Checklist lines are written as `[ ]` / `[x]` placeholders. A pipe table is written as text. Native circles and native tables are optional shortcut conversions. HTML `<table>` elements, attachments, and unrecognized rich markup are still rejected. Title-only edits do not rewrite the body |
| Note attachments | Metadata where Notes scripting exposes it | No attachment bytes, importing attachments, OCR of scans, or drawing edits |
| Advanced Notes UI | Optional `pm setup notes-shortcut` and `pm setup notes-tables-shortcut` import shortcuts that can turn placeholders into native checklist items or a native table | Lock/unlock, sharing controls, tag/pin controls, scans, and drawings require Apple UI. AppleScript HTML still does not show checked state or table cells. The table shortcut has not been run on a live note |
| Maps places | Search by name or address, with an optional region the caller supplies | Apple's Maps service answers the query. Pome does not read this Mac's location. There is no saved-place, favorite, or guide write in the public MapKit API |
| Maps directions | Driving, walking, and cycling steps between two coordinates, or a transit travel time | No turn-by-turn navigation session. Transit results have no steps. Pome does not read significant-location history |
| Contacts | Bounded list/name search (at most 100 per call) with an optional group filter, get by ID, group ID/name discovery, create, patch, and delete for names, organization, job fields, birthday, emails, phone numbers, postal addresses, and URLs | The Contacts note field needs the `com.apple.developer.contacts.notes` entitlement, which this binary does not hold, so notes on contacts are neither read nor written. Photo data (only `has_image` is reported), relations, social profiles, and dates other than birthday are not exposed. Groups are a read/filter surface: no group or membership writes. `contacts_list_containers` returns each container id, name, and type. A create omits `container_id` to use the default container, or passes one from that list. A missing id is `not_found` before the save. There is no vCard import/export, merge, or duplicate detection |
| Mail accounts and mailboxes | List account names, enabled state, and email addresses; list mailboxes, including nested ones | Does not read or set passwords, user names, server names, or ports. Rules, VIP, plugins, and smart mailboxes are not listed |
| Mail messages | List one bounded page in mailbox order, then get one message's plain content and attachment names. File a message into another mailbox. Moving it to Trash requires full mode | `query` matches the subject or sender, not the body. A page stops at 100 messages, and the walk stops after 2000 examined messages. `scan_limited` then sets `has_more` to null, which is not the end of the mailbox. Mail may load the mailbox message list before that cap, so a very large mailbox can hit the timeout. Reading content can mark a message read; Pome tries to restore unread and reports `read_status_restored` only after it sees that state. A timeout can leave the mark. No raw source, all-headers dump, or attachment bytes |
| Mail drafts and sending | Save an unsent plain-text message in read-write mode. Send a new plain-text message only in full mode, and only when the user asked to send | The send tool does not send a stored draft, because Mail's send command accepts a new outgoing message. `accepted` true means Mail accepted the send, not that a remote server delivered it. Mail may autosave a copy into Drafts. There is no second confirmation flag |
| Mail deletion | Move one message onto the account Trash mailbox in full mode | Trash is Mail's trash mailbox object, not a mailbox name. If Mail cannot identify it, the message stays put. A message already in that mailbox is refused. Pome does not permanently delete mail |
| iCloud | Uses macOS stores and Notes accounts that already sync | No iCloud authentication, force-sync tool, propagation guarantee, or remote acceptance check |
| Agent connection | Local CLI and stdio MCP; paste-ready skill that calls `"$HOME/.local/bin/pm"` | No cloud connector, HTTP broker, public tunnel, or background scheduler |

## Read/write modes

`read-only` is the default. `read-write` allows routine additions, edits, completion, and moves, including filing a message and saving an unsent draft. `full` additionally permits deletions and sending mail. The agent still needs the user's requested scope and the host's permissions. Mode selection is an operation gate, not an account or folder allowlist. Sending mail has no extra confirmation field: `full` mode, `dry_run` when the caller is previewing, and the user's request are the same gates the other mutations use.

Mutation schemas provide `dry_run` for previews and optional `request_id` for retry protection. A dry run does not establish native Apple acceptance. Use a stable ID per mutation. After a known safe preflight failure, correct the setup/permission problem and retry the same key and arguments. For unknown outcomes, retain the key while reconciling: use an existing result if found, and permit a new logical action/key only after definite absence or no effect. A journal cannot infer Apple's completed state after every interruption.

## What verification establishes

| Check | Establishes | Does not establish |
| --- | --- | --- |
| Build and self-test | `./scripts/build.sh` produces the ad-hoc-signed binary and its native self-test passes | Privacy permissions or live data operations |
| CLI/MCP catalog | Schema and local stdio behavior of `"$HOME/.local/bin/pm"` | Agent discovery in a different client, permissions, iCloud sync |
| `doctor` | Reported setup and permission status for this binary, without reading app contents | Every app feature, account writability, or cloud agent access |
| Dry run | Validation/preview behavior for those arguments | Successful write, delivered alarm, or remote propagation |
| Local write plus readback | Requested fields persisted and can be fetched locally | Another device received the change |
| Another-device check | That particular saved object propagated to that checked device | Universal sync health or future delivery |

No claim of complete Apple UI parity is made. This package targets the publicly accessible native automation surface and reports unsupported operations instead of silently simulating them.
