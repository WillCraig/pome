# Hermes Agent on a fresh Mac

Hermes Agent can run `pm` only when the chat is allowed to execute commands on this Mac. A cloud session cannot see EventKit. This guide installs the binary and the `pome` skill. It does not grant Calendar access by itself, and it does not publish the skill to a hub.

Hermes skill layout used here is the one in the Hermes skills guide: skills live under `~/.hermes/skills/`, and a skill is a directory that contains `SKILL.md`, often grouped as `~/.hermes/skills/<category>/<name>/`. Source: [Skills System](https://hermes-agent.nousresearch.com/docs/user-guide/features/skills), read 2026-11-07. That page also describes `hermes skills install` from a URL. A URL install copies `SKILL.md` and files it references. The copy command below copies the whole `skills/pome` directory, including `references/` and `scripts/pm`, which is the layout this repository ships.

## Install

macOS 14 or newer, Swift 6 command-line tools, and Hermes Agent already installed. From a checkout:

```sh
./scripts/build.sh --binary-only
"$HOME/.local/bin/pm" doctor
./scripts/install-skill.sh --destination "$HOME/.hermes/skills/apple/pome"
```

`--binary-only` skips the Codex skill. The destination must be an absolute path ending in `/pome`. The `apple` directory matches the category Hermes uses for its bundled `apple-notes` and `apple-reminders` skills. The installer copies files. It does not edit Hermes configuration and it does not request Calendar permission.

If `pm` is not on `PATH`, the skill still calls `"$HOME/.local/bin/pm"`. You can set `POME_BIN` to another absolute path.

Confirm Hermes can see the skill name `pome` after it reloads skills (`hermes skills list`, or a new chat). If the name is missing, the directory was not scanned; check that `~/.hermes/skills/apple/pome/SKILL.md` exists and that its frontmatter `name` is `pome`. This copy was not executed against a running Hermes in the change that added this page.

## Authorize Calendar

`doctor` does not prompt. When you want the Calendar prompt, in a terminal on this Mac:

```sh
"$HOME/.local/bin/pm" request-access --domain calendar
"$HOME/.local/bin/pm" doctor
```

Accept the prompt if you want this binary to read and create events. Reminders is a separate domain (`--domain reminders`); `all` is Calendar and Reminders only. Contacts is separate again (`--domain contacts`). The first Notes or Mail command may ask for Automation permission for the process that launched `pm`. Maps needs no `request-access` domain. Hermes and Terminal are different hosts; a grant for one does not cover the other. Full steps for every app are in [SETUP.md](SETUP.md).

The binary is ad-hoc signed for this Mac (`local.pome.cli`). It is not notarized. Reports from another project say macOS 26 may not present EventKit prompts for an ad-hoc binary; that was not measured for `pm`. Build on the Mac that will run it. Copying the binary elsewhere is outside this setup.

## First Calendar request

In a Hermes chat that can run commands on this Mac, ask it to use the `pome` skill and do only this:

1. `"$HOME/.local/bin/pm" doctor`
2. `"$HOME/.local/bin/pm" call calendar_list_calendars --json '{}'`
3. A dry run of `calendar_create_event` with a `calendar_id` from that list, `read-write`, and `dry_run: true`

The dry run does not write. Drop `dry_run` only when you want the event. Then read it back with `calendar_get_event`. A local readback is not iCloud delivery.

The skill's limits stay in force: read-only is the default, deletes and sending mail need `full`, and invited events are not edited here. Hermes already ships Reminders (`remindctl`) and Notes (`memo`). Use `pome` when the task is Calendar, Contacts, Maps, or Mail, or when you want one command for Calendar plus the other apps it ships: Reminders, Notes, Contacts, Maps, and Mail.
