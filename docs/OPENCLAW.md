# OpenClaw on a fresh Mac

OpenClaw can run `pm` only when the agent is allowed to execute commands on this Mac. This guide installs the binary and the local `pome` skill. It does not publish to ClawHub, and copying the skill does not grant Calendar access.

OpenClaw's skills document, read 2026-11-07, says file-backed skills load from several roots. The shared managed directory is `~/.openclaw/skills`. A workspace `skills/` directory is higher precedence. `openclaw skills install <directory> --global` installs a local skill whose `SKILL.md` is at the source root into `~/.openclaw/skills`. Source: [Skills](https://docs.openclaw.ai/tools/skills).

## Install

macOS 14 or newer, Swift 6 command-line tools, and OpenClaw's CLI already installed. From a checkout:

```sh
./scripts/build.sh --binary-only
"$HOME/.local/bin/pm" doctor
openclaw skills install "$PWD/skills/pome" --global
```

`--binary-only` skips the Codex skill. The install command expects `SKILL.md` at the root of `skills/pome`. The frontmatter `name` is `pome`. `--global` is the documented switch for every local agent; omit it to install only into the active workspace `skills/` directory.

If you do not want to use the OpenClaw installer, the repository's copy does the same file placement into the managed directory:

```sh
./scripts/install-skill.sh --destination "$HOME/.openclaw/skills/pome"
```

That script copies `SKILL.md`, `references/`, and `scripts/pm`. It does not edit OpenClaw configuration and it does not request Calendar permission. Restart the gateway or open a new session so the skill list reloads. This install was not executed against a running OpenClaw in the change that added this page.

Codex's `~/.codex/skills` directory is not an OpenClaw skill root. The OpenClaw document says to migrate those skills with `openclaw migrate` if you want them; this guide does not run that migration.

## Authorize Calendar

`doctor` does not prompt. When you want the Calendar prompt, in a terminal on this Mac:

```sh
"$HOME/.local/bin/pm" request-access --domain calendar
"$HOME/.local/bin/pm" doctor
```

Accept the prompt if you want this binary to read and create events. Reminders is `--domain reminders`; `all` is Calendar and Reminders only. Contacts is separate again (`--domain contacts`). The first Notes or Mail command may ask for Automation permission for whichever process launched `pm`. Maps needs no `request-access` domain. A grant for Terminal does not cover the OpenClaw host. Full steps for every app are in [SETUP.md](SETUP.md).

The binary is ad-hoc signed for this Mac (`local.pome.cli`). It is not notarized. Reports from another project say macOS 26 may not present EventKit prompts for an ad-hoc binary; that was not measured for `pm`. Build on the Mac that will run it.

## First Calendar request

In an OpenClaw session that can run commands on this Mac, ask it to follow the `pome` skill and do only this:

1. `"$HOME/.local/bin/pm" doctor`
2. `"$HOME/.local/bin/pm" call calendar_list_calendars --json '{}'`
3. A dry run of `calendar_create_event` with a `calendar_id` from that list, `--mode read-write`, and `dry_run` true

The dry run does not write. After a real create, fetch the event by the returned id. A local readback is not proof another device received it.

Other published OpenClaw skills cover Reminders, Notes, and Calendar through different commands. Those are not this binary. `pome` is this repository's `pm` binary: 11 Calendar tools, 10 Reminders, 13 Notes, 2 Maps, 7 Contacts, 8 Mail, and 2 setup tools. Sending mail needs `full` mode. Invited events are not edited here.
