# Quick start

Calendar on the Mac you already use. Pome does not sign in to iCloud, and this page does not grant permission.

You need macOS 14 or newer and Swift 6 command-line tools. From a checkout of this repository:

```sh
./scripts/build.sh
"$HOME/.local/bin/pm" doctor
```

`./scripts/build.sh` builds `pm`, ad-hoc signs it as `local.pome.cli`, runs the self-test, and copies it to `"$HOME/.local/bin/pm"`. The self-test does not read calendars. `doctor` reports setup and permission status. It does not prompt and does not read events. If the shell cannot find `pm`, call `"$HOME/.local/bin/pm"`. `~/.local/bin` is not on `PATH` on every Mac.

When `doctor` reports Calendar `not_determined` and you want the system prompt:

```sh
"$HOME/.local/bin/pm" request-access --domain calendar
"$HOME/.local/bin/pm" doctor
```

Run that on the Mac, in a terminal you can see. Accept the prompt for Calendar if you want this binary to read and create events. A denied or restricted result does not prompt again; System Settings → Privacy & Security → Calendars is the place to change it. Installing the binary is not that grant. `all` is Calendar and Reminders only. Contacts is separate (`--domain contacts`). Notes Automation and Mail Automation are later, separate prompts on the first real Notes or Mail command. Maps needs no `request-access` domain and no location permission. Full steps for every app are in [SETUP.md](SETUP.md).

List calendars, then preview one event. The preview needs `read-write` and does not write:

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

Use a `calendar_id` from the list, not a calendar name. Names repeat across accounts. The timestamp above is an example; use the date you mean, with an offset. A dry run checks the schema and the mode. It does not check that the calendar accepts the event.

Drop `dry_run` only when you want the event created. Then fetch it with `calendar_get_event` and the returned id. A local readback shows the event on this Mac. It does not show that another device received it. `pm doctor` keeps `icloud_sync_verified` false.

The same binary has Reminders, Notes, Contacts, Maps, and Mail. The catalog is 53 tools: 11 Calendar, 10 Reminders, 13 Notes, 2 Maps, 7 Contacts, 8 Mail, and 2 setup tools. Sending mail and deletions need full mode. Boundaries are in [CAPABILITIES.md](CAPABILITIES.md). Schemas are in [TOOLS.md](TOOLS.md), generated from the catalog. Live Mail checks are in [MAIL-ACCEPTANCE.md](MAIL-ACCEPTANCE.md).

Agents use the same command through [skills/pome/SKILL.md](../skills/pome/SKILL.md). Fresh-Mac steps for two local agents are [HERMES.md](HERMES.md) and [OPENCLAW.md](OPENCLAW.md).
