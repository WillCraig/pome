# Pome

Local tools so agents can use Calendar, Reminders, and Notes on your Mac.

<p><img src="site/brand/mark.svg" alt="" width="72" height="86"></p>

<img src="docs/images/cli-flow.svg" alt="An agent uses pm call, the JSON CLI, or pm serve, the pome MCP server on stdin and stdout. Both reach Calendar, Reminders, Notes, Maps, Contacts, and Mail." width="720">

<img src="docs/images/terminal-demo.png" alt="Terminal screenshot of a dry run. The command is pm --mode read-write call calendar_create_event. The JSON gives calendar id CALENDAR_ID, title Dentist, a start and end on 8 October 2026, and dry_run true. The response has ok true and says validation is schema and mode only." width="840">

An agent on this Mac uses `pm call` or `pm serve`. Both reach Calendar, Reminders, Notes, Maps, Contacts, and Mail. The screenshot is a real dry run. `CALENDAR_ID` is a placeholder. It checks the schema and the mode, and it does not read or write an event.

Pome 0.3.0 is a self-contained macOS command, `pm`, plus a local stdio MCP server and a paste-ready `pome` skill. It uses EventKit and AppleScript against the Apple accounts already signed in to macOS, the Contacts framework for contacts, MapKit for place lookup and directions, and AppleScript for Mail. Apple performs its normal iCloud sync. Running the installed binary does not need this repo, Python, or a second helper.

The package includes **53 structured tools**. It contains no model API calls, Apple password handling, listening network service, or subscription dependency. An agent on this Mac reaches the apps through the JSON CLI, the `pome` MCP server (`pm serve` on stdin and stdout), or the `pome` skill.

```sh
"$HOME/.local/bin/pm" doctor
"$HOME/.local/bin/pm" call calendar_list_calendars --json '{}'
"$HOME/.local/bin/pm" --mode read-write call calendar_create_event \
  --json '{"calendar_id":"ID_FROM_LIST_CALENDARS","title":"Dentist","start":"2026-10-08T15:00:00-04:00","end":"2026-10-08T15:30:00-04:00","time_zone":"America/New_York","dry_run":true}'
```

`doctor` reports setup and permission status and does not read app contents. It does not read or send mail. The event command is a dry run: it checks schema and mode and does not write. The date is illustrative. Identifiers in examples are placeholders. Calendar is the first workflow; Reminders, Notes, Maps, Contacts, and Mail are the same catalog when the request is about those apps. The [quick start](docs/QUICKSTART.md) is the short path. Fresh-Mac steps for [Hermes Agent](docs/HERMES.md) and [OpenClaw](docs/OPENCLAW.md) are separate. The [demo page](site/index.html) plays a scripted session, including the default `read-only` gate on deletes. Names, the tagline, and the words to avoid are in [voice](docs/VOICE.md).

| App | Included workflows |
| --- | --- |
| Calendar | Discover accounts/calendars; manage calendars and events; search occurrences; move events; recurrence, alarms, all-day dates/timezones; calculate availability |
| Reminders | Discover/manage lists; search tasks; create/edit/move/complete/reopen/delete; due dates, priority, notes, URLs, alarms, recurrence |
| Notes | Discover accounts/folders; search notes; create/rename/append/replace/move/delete; folder management; HTML/text export; exposed attachment metadata |
| Maps | Search places by name or address; written driving, walking, and cycling directions; transit travel time |
| Contacts | List and search one page at a time; discover groups to filter; get by id; create, patch, and delete. Contact notes, photos, and group-membership writes are not included |
| Mail | List accounts, mailboxes, and messages; read one message; file a message; save a draft. Sending and moving a message to Trash need full mode |

Apple's public APIs do not expose every native feature. Tags/subtasks, Notes checklist and sharing controls, attachment bytes, Calendar invitation editing, and some rich content workflows remain outside this structured interface. Maps lookup and directions do not start turn-by-turn navigation, save a favorite, or read this Mac's location. Mail rules, VIP, plugins, and account passwords are not tools, and a send result is not proof of remote delivery. See [the exact capability boundaries](docs/CAPABILITIES.md).

## Start

The [quick start](docs/QUICKSTART.md) is Calendar on a Mac you already use: build, `doctor`, list calendars, then a dry-run event. Building requires macOS 14+ and Swift 6 command-line tools. There is no Python requirement. The installed command is `"$HOME/.local/bin/pm"`. Run these commands from your checkout:

```sh
./scripts/build.sh
"$HOME/.local/bin/pm" doctor
```

`./scripts/build.sh` builds the release binary, ad-hoc signs it for this Mac, runs the native self-test, and copies it to `"$HOME/.local/bin/pm"`. It also installs or refreshes the local Codex `pome` skill, replacing stale instructions for the earlier Python CLI after backing them up outside skill discovery. Building and installing do not read or change Apple app contents or edit existing MCP registrations. The binary is not notarized and has no Developer ID or GUI. Copying it to another Mac is outside this setup.

To refresh the skill separately, run `./scripts/install-skill.sh` from this checkout. Its default destination is `${CODEX_HOME:-$HOME/.codex}/skills/pome`; see [setup](docs/SETUP.md) for backups and other local clients. Give Grok Bot the bundled instructions using the [Grok setup guide](docs/GROK.md). Continue with [privacy permissions](docs/SETUP.md), then the [Dots instructions](docs/DOTS.md) or [Grok instructions](docs/GROK.md). Installing the binary or skill does not connect a cloud agent to your Mac.

```sh
"$HOME/.local/bin/pm" tools
"$HOME/.local/bin/pm" call calendar_list_calendars --json '{}'
"$HOME/.local/bin/pm" --mode read-write call calendar_create_event \
  --json '{"calendar_id":"ID_FROM_LIST_CALENDARS","title":"Dentist","start":"2026-10-08T15:00:00-04:00","end":"2026-10-08T15:30:00-04:00","time_zone":"America/New_York","request_id":"dentist-2026-10-08"}'
```

Use `--file /absolute/path/arguments.json` or `--file -` for private or lengthy content rather than putting it in the command string. Dates in the examples are illustrative; agents resolve relative dates using the user's current timezone.

## Agent entrypoints

- [Skill instructions](skills/pome/SKILL.md). Invoke `$pome` in Codex or `/pome` in Grok Build; see the Grok guide for saving a Bot skill. It calls `"$HOME/.local/bin/pm"` and does not need this repo open. [Hermes Agent](docs/HERMES.md) and [OpenClaw](docs/OPENCLAW.md) use the same skill directory.
- [Copyable Dots instructions](docs/DOTS.md) and [cross-app workflows](docs/WORKFLOWS.md).
- [Complete tool schemas](docs/TOOLS.md), also returned by MCP `tools/list` and `pm tools`.
- [Local MCP configuration example](examples/mcp.local.json).
- [Privacy and retry behavior](docs/PRIVACY.md).
- [Development and validation](docs/DEVELOPMENT.md).
- [Observed validation results and remaining setup](docs/VALIDATION.md).
- [Roadmap](docs/ROADMAP.md), checked against the code on the default branch.

The default mode is `read-only`. `read-write` allows routine changes; `full` also allows deletion and sending mail. Put `--mode` before the subcommand, or set `POME_MODE`. These gates work alongside the user's request, client controls, and macOS permissions. A dry run still needs a write-capable mode. A successful local write and readback establishes local persistence; another-device verification is needed to establish iCloud propagation.

## First setup after the rename

Use `pm`, the `pome` skill, and `POME_*` settings in commands and client configuration. Refresh an existing registration or saved skill explicitly; installation does not edit MCP configuration. The installer archives a recognized older bundled skill outside discovery and installs `pome`.

Pome uses the new signing identifier `local.pome.cli` and the state directory `~/Library/Application Support/pome`. Run `"$HOME/.local/bin/pm" doctor` after installation. If it reports `not_determined`, explicitly authorize the domains you want with `pm request-access`; previous-build permission grants are not assumed. See [setup](docs/SETUP.md).

## Contributing

Feature pull requests target `staging`. After a green hosted live run on that `staging` commit, promote `staging` to `main` with a separate pull request. The cheap checks on pull requests are a Linux harness self-check plus a minimal hosted macOS unit and self-test. The live suite itself is not a pull request check. See [CONTRIBUTING.md](CONTRIBUTING.md).
