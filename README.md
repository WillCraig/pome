# macpc — Apple iCloud workflow tools

Local tools and an agent skill for Apple Calendar, Reminders, and Notes. One self-contained macOS command uses EventKit and AppleScript against the Apple accounts already signed in to macOS. Apple performs its normal iCloud sync.

The package includes **36 structured tools**, a direct JSON CLI, a local stdio MCP server, and a paste-ready `apple-icloud` skill. It contains no model API calls, Apple password handling, listening network service, or subscription dependency. Running the installed binary does not need this repo, Python, or a second helper.

| App | Included workflows |
| --- | --- |
| Calendar | Discover accounts/calendars; manage calendars and events; search occurrences; move events; recurrence, alarms, all-day dates/timezones; calculate availability |
| Reminders | Discover/manage lists; search tasks; create/edit/move/complete/reopen/delete; due dates, priority, notes, URLs, alarms, recurrence |
| Notes | Discover accounts/folders; search notes; create/rename/append/replace/move/delete; folder management; HTML/text export; exposed attachment metadata |

Apple's public APIs do not expose every native feature. Tags/subtasks, Notes checklist and sharing controls, attachment bytes, Calendar invitation editing, and some rich content workflows remain outside this structured interface. See [the exact capability boundaries](docs/CAPABILITIES.md).

## Start

Building requires macOS 14+ and Swift 6 command-line tools. There is no Python requirement. The installed command is `/Users/willy/.local/bin/macpc`.

```sh
cd /Users/willy/Developer/macpc
./scripts/build.sh
/Users/willy/.local/bin/macpc doctor
```

`./scripts/build.sh` builds the release binary, ad-hoc signs it for this Mac, runs the native self-test, and copies it to `/Users/willy/.local/bin/macpc`. It is not notarized and has no Developer ID or GUI. Copying that binary to another Mac is outside this setup.

There is no skill installer. Paste [skills/apple-icloud/SKILL.md](skills/apple-icloud/SKILL.md) into Grok Bot's skill editor. Continue with [setup and privacy permissions](docs/SETUP.md), then the [Dots instructions](docs/DOTS.md) or [Grok instructions](docs/GROK.md). Installing the binary does not connect a cloud agent to your Mac.

```sh
/Users/willy/.local/bin/macpc tools
/Users/willy/.local/bin/macpc call calendar_list_calendars --json '{}'
/Users/willy/.local/bin/macpc --mode read-write call reminders_create_reminder \
  --json '{"list_id":"ID_FROM_LIST_LISTS","title":"Buy coffee","request_id":"coffee-2026-10-02"}'
```

Use `--file /absolute/path/arguments.json` or `--file -` for private or lengthy content rather than putting it in the command string. Dates in the examples are illustrative; agents resolve relative dates using the user's current timezone.

## Agent entrypoints

- [Skill instructions](skills/apple-icloud/SKILL.md). Paste that one file into Grok Bot. It calls `/Users/willy/.local/bin/macpc` and does not need this repo open.
- [Copyable Dots instructions](docs/DOTS.md) and [cross-app workflows](docs/WORKFLOWS.md).
- [Complete tool schemas](docs/TOOLS.md), also returned by MCP `tools/list` and `macpc tools`.
- [Local MCP configuration example](examples/mcp.local.json).
- [Privacy and retry behavior](docs/PRIVACY.md).
- [Development and validation](docs/DEVELOPMENT.md).
- [Observed validation results and remaining setup](docs/VALIDATION.md).

The default mode is `read-only`. `read-write` allows routine changes; `full` also allows deletion. Put `--mode` before the subcommand, or set `MACPC_MODE`. These gates work alongside the user's request, client controls, and macOS permissions. A dry run still needs a write-capable mode. A successful local write and readback establishes local persistence; another-device verification is needed to establish iCloud propagation.
