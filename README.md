# Pome

Local tools so agents can use Calendar, Reminders, and Notes on your Mac. The same binary, catalog, and skill also reach Contacts, Maps, and Mail, for people who want a local agent working with the Apple apps already signed in to macOS.

<p><img src="site/brand/mark.svg" alt="" width="72" height="86"></p>

<img src="docs/images/cli-flow.svg" alt="An agent uses pm call, the JSON CLI, or pm serve, the pome MCP server on stdin and stdout. Both reach Calendar, Reminders, Notes, Maps, Contacts, and Mail." width="720">

| | |
| --- | --- |
| Platform | macOS 14 or newer; one ad-hoc-signed binary, no GUI, no Python |
| Install | Build from a checkout with `./scripts/build.sh` (installs `"$HOME/.local/bin/pm"`) |
| Status | In development. The version is derived from git on every build (see `VERSION` and `AGENTS.md`). No GitHub Release and no notarized download; it is built on the Mac that runs it |
| Tools | 53 structured tools: 11 Calendar, 10 Reminders, 13 Notes, 7 Contacts, 2 Maps, 8 Mail, 2 setup |

## Try it with Grok

Build once, register Pome as a local MCP server that starts read-only, and ask Grok Build to use it:

```sh
./scripts/build.sh
grok mcp add pome -- "$HOME/.local/bin/pm" --mode read-only serve
grok mcp doctor pome --json
```

> Use pome. Read today's events in my selected calendars and my open reminders due today or overdue. Give me a short plan and flag conflicts. Do not change anything.

Nothing changes unless you start the server with `--mode read-write` or `--mode full`. [docs/GROK.md](docs/GROK.md) covers Grok Build, Grok Bot, and cloud-only clients, including what each can and cannot reach.

It uses EventKit for Calendar and Reminders, AppleScript for Notes and Mail, the Contacts framework, and MapKit for places and directions, against the accounts already signed in to macOS. It ships as one command, `pm`, a local stdio MCP server named `pome`, and a `pome` skill, and it makes no model API calls, stores no Apple password, and opens no listening network port. Apple performs its normal iCloud sync.

## Features

### Safety gates that exist today

- Three modes: `read-only` (default), `read-write` for ordinary changes, and `full` for deletes and sending mail. Set with `--mode` before the subcommand or `POME_MODE`.
- Optional `scope.json` allowlist in the state directory, naming the calendars, reminder lists, note folders, and mailboxes a call may use (and able to switch every Contacts tool off). Absent means unchanged behaviour; a call outside the file returns `scope_denied` before any app write.
- Retry journal in `~/Library/Application Support/pome/requests.sqlite3`, keyed by an optional `request_id`, so an identical retry replays a saved result instead of writing twice.
- `dry_run` on every mutation: checks the schema and the mode, and touches no app data.
- `pm doctor`: reports version, mode, tool count, state directory, scope status, and Calendar/Reminders/Contacts permission status without prompting or reading app contents. Notes and Mail Automation report `not_tested`, and `icloud_sync_verified` stays false.

### Calendar (`calendar_*`, 11 tools, EventKit)

- Discover sources and calendars, including which ones are writable; create, rename, recolor, and delete calendars.
- List and search event occurrences in a window of at most 366 days, and read one event or one occurrence of a recurring series.
- Create, patch, move (by calendar), and delete events with all-day dates, time zone, availability, notes, location, URL, relative alarms, and one recurrence rule.
- Advanced recurrence selectors: weekday ordinals, signed days-of-month/week/year, months, and set positions.
- `calendar_availability` merges busy time on the calendars you name and reports free gaps.
- Invited events can be read but not edited, moved, or deleted, because a write could notify other people.

### Reminders (`reminders_*`, 10 tools, EventKit)

- Discover lists, and create, rename, recolor, and delete them.
- Search and filter reminders, including completed ones, with paging.
- Create and patch tasks with notes, priority, due and start dates, URL, relative alarms, and one recurrence rule; complete or reopen them.
- A date-only due date stays all-day, and a stored due date is not a delivered notification.

### Notes (`notes_*`, 13 tools, AppleScript)

- Discover accounts and folders; create, rename, and delete folders.
- Search note metadata, then fetch a note's body, dates, folder, lock state, and attachment metadata only when asked.
- Create, rename, append, replace, and move notes; export a note as HTML or text.
- Body writes accept plain text or a conservative HTML subset. Checklist lines (`[ ] item`, `[x] item`) and Markdown pipe tables are stored as placeholders.
- Two optional shortcuts can convert those placeholders into native checklist items (`Pome Notes Checklists`) or a native table (`Pome Notes Tables`).

### Contacts (`contacts_*`, 7 tools, Contacts framework)

- Page through contacts (at most 100 per call) with name search and an optional group filter; discover group ids.
- Read one contact by id, and create, patch, and delete contacts: names, organization, job fields, birthday, emails, phone numbers, postal addresses, and URLs.
- Discover containers, then create a contact in a named container or in the default one.

### Maps (`maps_*`, 2 tools, MapKit)

- Search places by name or address, with an optional region you supply.
- Written driving, walking, and cycling directions between two coordinates, or a transit travel time.

### Mail (`mail_*`, 8 tools, AppleScript)

- List accounts, mailboxes, and one bounded page of messages; read one message as plain text with attachment names.
- File a message into another mailbox, or save an unsent plain-text draft.
- Send a new plain-text message, and move a message to the account Trash mailbox, both in `full` mode.
- Continue a long listing past the 2,000-message examination cap with the returned `resume_examined`.

### Three ways to call it

- **JSON CLI:** `pm call <tool> --json '{...}'`, or `--file /absolute/path.json` and `--file -` for private or long arguments.
- **MCP server:** `pm serve` speaks MCP over stdin/stdout only, with the server name `pome`.
- **Agent skill:** `skills/pome/SKILL.md` plus per-app references, installed to `${CODEX_HOME:-$HOME/.codex}/skills/pome`; invoke it as `$pome` in Codex or `/pome` in Grok Build.

### Setup and maintenance commands

- `pm request-access --domain calendar|reminders|contacts|all` — request macOS permission for a domain; `all` is Calendar and Reminders. Notes and Mail use Automation prompts instead, and Maps needs no permission.
- `pm setup notes-shortcut` and `pm setup notes-tables-shortcut` — import the two optional Notes shortcuts.
- `pm tools` — print the full catalog, and `pm generate-docs` — regenerate `docs/TOOLS.md`, `examples/tools.json`, and the tool count in `site/brand/og.html` from the catalog.
- `pm doctor` — setup and permission status, and `pm --self-test` — native checks with no app access.

## Quick user guide

1. **Build and install.** You need macOS 14+ and the Swift 6 command-line tools (`xcode-select --install`). From a checkout:

   ```sh
   ./scripts/build.sh
   ```

   This builds the release binary, ad-hoc signs it as `local.pome.cli`, runs the native self-test, copies it to `"$HOME/.local/bin/pm"`, and refreshes the Codex skill. Add `--binary-only` to skip the skill; `~/.local/bin` is not on `PATH` on every Mac.

2. **Check setup without opening your apps.**

   ```sh
   "$HOME/.local/bin/pm" doctor
   ```

   `not_determined` means this binary has not been authorized yet.

3. **Authorize only when you mean to.** Run this on the Mac, in a terminal you can see, and accept the system prompts:

   ```sh
   "$HOME/.local/bin/pm" request-access --domain all
   ```

   `--domain` is `calendar`, `reminders`, `contacts`, or `all`. Notes and Mail ask for Automation permission on the first real command instead, and Maps needs neither a domain nor location permission.

4. **List calendars and preview an event.** A preview needs a write-capable mode and still writes nothing:

   ```sh
   "$HOME/.local/bin/pm" call calendar_list_calendars --json '{}'
   "$HOME/.local/bin/pm" --mode read-write call calendar_create_event --json '{
     "calendar_id": "ID_FROM_LIST_CALENDARS",
     "title": "Dentist",
     "start": "2026-10-08T15:00:00-04:00",
     "end": "2026-10-08T15:30:00-04:00",
     "time_zone": "America/New_York",
     "dry_run": true
   }'
   ```

   Use an id from the list, not a calendar name. Drop `dry_run`, and add a `request_id`, when you want the event created. All-day event end dates are exclusive.

   <img src="docs/images/terminal-demo.png" alt="Terminal screenshot of a dry run. The command is pm --mode read-write call calendar_create_event. The JSON gives calendar id CALENDAR_ID, title Dentist, a start and end on 8 October 2026, and dry_run true. The response has ok true and says validation is schema and mode only." width="840">

5. **Capture a task in Reminders.**

   ```sh
   "$HOME/.local/bin/pm" call reminders_list_lists --json '{}'
   "$HOME/.local/bin/pm" --mode read-write call reminders_create_reminder \
     --json '{"list_id":"ID_FROM_LIST_LISTS","title":"Book bike service","due_date":"2026-10-09","request_id":"bike-2026-10-09"}'
   ```

6. **Work with a note.** Account and folder ids come first, then the note body:

   ```sh
   "$HOME/.local/bin/pm" call notes_list_folders --json '{}'
   "$HOME/.local/bin/pm" --mode read-write call notes_create_note \
     --json '{"folder_id":"ID_FROM_LIST_FOLDERS","title":"Lab 24","body_text":"First line\n[ ] order the sensor"}'
   ```

   Without the optional shortcut, checklist lines stay as `[ ]` text. Export with `notes_export_note` and `--json '{"note_id":"ID","format":"html"}'`.

7. **Find a place, then get directions.** Copy the coordinates from the search result:

   ```sh
   "$HOME/.local/bin/pm" call maps_search_places --json '{"query":"Ferry Building, San Francisco","limit":1}'
   "$HOME/.local/bin/pm" call maps_directions --json '{"origin_latitude":37.7955,"origin_longitude":-122.3937,"destination_latitude":37.8087,"destination_longitude":-122.4098,"transport":"walking"}'
   ```

8. **Look up a contact, or create one.**

   ```sh
   "$HOME/.local/bin/pm" call contacts_list_contacts --json '{"query":"Ada","limit":10}'
   "$HOME/.local/bin/pm" call contacts_list_containers --json '{}'
   "$HOME/.local/bin/pm" --mode read-write call contacts_create_contact \
     --json '{"given_name":"Ada","family_name":"Lovelace","organization":"Analytical Engines"}'
   ```

9. **Read mail, and file a message.** List accounts and mailboxes before reading; ids come back from those calls.

   ```sh
   "$HOME/.local/bin/pm" call mail_list_accounts --json '{}'
   "$HOME/.local/bin/pm" call mail_list_mailboxes --json '{}'
   "$HOME/.local/bin/pm" call mail_list_messages --json '{"mailbox_id":"ID_FROM_LIST_MAILBOXES","limit":10}'
   "$HOME/.local/bin/pm" --mode read-write call mail_move_message \
     --json '{"message_id":"ID_FROM_LIST_MESSAGES","mailbox_id":"ID_OF_DESTINATION_MAILBOX","request_id":"file-2026-10-08"}'
   ```

   Reading a message body can mark it read; Pome tries to restore an unread state. Sending and moving to Trash need `--mode full`.

10. **Connect an agent.** For a local MCP client, register the stdio server and start it with the mode you want:

    ```sh
    codex mcp add pome -- "$HOME/.local/bin/pm" --mode read-write serve
    ```

    See `examples/mcp.local.json` for the JSON shape; replace `YOUR_USERNAME` with your Mac account name. To refresh the skill alone, run `./scripts/install-skill.sh`, or pass `--destination "$HOME/.grok/skills/pome"` for another local client.

## Building and testing

Build and run the tests on a Mac; the package imports EventKit, MapKit, Contacts, and AppKit, so it does not compile on Linux.

```sh
swift build                                   # debug build
swift test                                    # XCTest suites
swift run pm --self-test                      # native checks; no app access or prompts
swift test --filter JournalTests              # one suite
swift run pm doctor                           # setup and permission status
swift run pm generate-docs                    # regenerate docs/TOOLS.md and examples/tools.json
./scripts/build.sh                            # release build, ad-hoc sign, install, refresh skill
./scripts/build.sh --binary-only              # skip the Codex skill
```

The tests use fake runners, synthetic identifiers, and temporary journals. They do not open a personal store, read a mailbox, send mail, or raise a permission prompt.

CI: pull requests into `staging` and `main` run `.github/workflows/pr-check.yml` on `ubuntu-latest`. Linux cannot compile this package, so that workflow only checks the Python harness:

```sh
python3 scripts/ci/live_spike.py self-check
python3 scripts/ci/live_acceptance.py self-check
```

The hosted macOS live suite in `.github/workflows/live-acceptance.yml` is manual (`workflow_dispatch`, `macos-15`) and is not a pull request check.

## Safety, privacy, and limits

- [Privacy and data handling](docs/PRIVACY.md) — what leaves the Mac, permission layers, and the retry journal on disk.
- [Capability boundaries](docs/CAPABILITIES.md) — the exact list of what is not exposed.
- [Security policy](SECURITY.md) — how to report a vulnerability privately.
- [Setup, permissions, and MCP clients](docs/SETUP.md) — every prompt, and how to register a client.
- [Signing and notarization](docs/SIGNING.md) — why the binary is ad-hoc signed today.
- [Workflow examples](docs/WORKFLOWS.md) and [skill instructions](skills/pome/SKILL.md) — prompts an agent can carry out.

Apple's public APIs do not expose every native feature. Reminders tags, subtasks, sections, and smart lists are not writable here. Notes attachment bytes, lock and sharing controls, native checklist readback, and table cell readback are outside the tools. Calendar attendee, RSVP, and invitation writes are blocked. Mail rules, VIP, plugins, account passwords, and permanent deletion are not tools, and `accepted: true` from a send is not proof of remote delivery. Maps does not start turn-by-turn navigation or read this Mac's location. A local save is not proof that iCloud propagated to another device.

## More documentation

- [Quick start](docs/QUICKSTART.md) — the short Calendar path.
- [Install from a clean checkout](docs/INSTALL.md).
- [Tool reference](docs/TOOLS.md), generated from the catalog; `pm tools` and MCP `tools/list` return the same schemas.
- [Development notes](docs/DEVELOPMENT.md) and [observed validation](docs/VALIDATION.md).
- [Local MCP configuration example](examples/mcp.local.json).
- Client guides for [Hermes Agent](docs/HERMES.md), [OpenClaw](docs/OPENCLAW.md), [Grok Bot](docs/GROK.md), and [Dots](docs/DOTS.md).
- [Demo page](site/index.html), [changelog](CHANGELOG.md), and [voice notes](docs/VOICE.md).

Planned work: see [ROADMAP.md](docs/ROADMAP.md).

## Contributing

Feature pull requests target `staging`. Promote `staging` to `main` with a separate pull request after the hosted `pome/live-acceptance` status is green on that `staging` head. See [CONTRIBUTING.md](CONTRIBUTING.md) for the branch flow, checks, and the fixture rules for the live suite.

A new tool is registered in `Sources/PomeCore/Catalog.swift`, dispatched from `Sources/pm/ProductionBackend.swift`, and keeps `docs/TOOLS.md` and `examples/tools.json` generated rather than hand-edited. Tool inputs are never interpolated into a shell command or AppleScript source.

## License

MIT. See [LICENSE](LICENSE), copyright William Craig.
