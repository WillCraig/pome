---
name: verify-pome
description: Drive the Pome pm CLI (and its stdio MCP server) on this Mac the way a user does, and capture proof for Calendar, Reminders, Notes, and catalog-gated Maps checks. Use when verifying Pome, proving a pm command, or showing that a run did not write the user's Apple data.
---

# Verify Pome

Pome is a macOS command, `pm`, plus a local stdio MCP server. A user types `pm` in a terminal. This skill builds or selects that binary, runs one verification at a time, and stores proof the cleanup step does not delete.

The checkout version is derived from git at build time (`VERSION` in the checkout root, computed by `scripts/version.ts`; `pm doctor` reports the stamped value). The default-branch catalog covers Calendar, Reminders, Notes, Contacts, Maps, and Mail. `maps_search_places` and `maps_directions` are driven only when `pm tools` lists them. This harness does not drive Mail and does not send or delete mail.

## Launch

Verification uses a short-lived CLI. Launch means the binary is executable, then each drive runs in its own PTY (or tmux session when `tmux` is installed). There is no server to keep up except an explicit `pm serve`, which exits when its stdin closes.

Binary resolution:

```sh
export POME_BIN="${POME_BIN:-$HOME/.local/bin/pm}"
test -x "$POME_BIN"
```

Run `./scripts/build.sh` from the checkout only when that binary is missing, or when you intend to replace it with this checkout. The script builds the release binary, ad-hoc signs it as `local.pome.cli`, runs `pm --self-test`, and copies it to `$HOME/.local/bin/pm`. Replacing an already authorized binary can change the ad-hoc code hash and drop Calendar or Reminders permission. Do not rebuild over a binary whose `doctor` output already shows the grants you need.

Ready means `verify-pome doctor` writes `worth_driving=yes`. That check is the next section.

Start a run:

```sh
eval "$(.cursor/skills/verify-pome/scripts/verify-pome init)"
```

`init` exports `VERIFY_POME_RUN_ID` (`verify-pome-` plus 12 hex characters), `VERIFY_POME_EVIDENCE_DIR`, `VERIFY_POME_SCRATCH` (`/tmp/$VERIFY_POME_RUN_ID`), `VERIFY_POME_STATE_DIR` (`$VERIFY_POME_SCRATCH/state`), and `POME_BIN`.

## Isolate

Calendar, Reminders, and Notes are the Mac's real stores. Two `pm` processes share them. `POME_STATE_DIR` changes only the retry journal (`requests.sqlite3`). It does not create a second Calendar, Reminders, or Notes database.

Rules for every run:

- Keep `POME_STATE_DIR` on the run's `/tmp/verify-pome-…/state` directory. Never point it at `~/Library/Application Support/pome`.
- Do not run a second verification against the same Apple stores at the same time.
- Do not call `request-access`. It can raise a system prompt. Record `not_determined`, `denied`, `restricted`, or `write_only` in Doctor and stop the feature that needs that domain.
- Prefer `dry_run` for mutations. A dry run still needs `--mode read-write` or `--mode full`, and it returns before EventKit, Notes, Mail, or the journal. A send preview needs `--mode full`.
- Do not call `mail_*` tools. Do not send mail, delete mail, or open a mailbox. Live Mail checks are `docs/MAIL-ACCEPTANCE.md`, and a person runs them at the Mac.
- A live write, when a feature file allows one, uses a title and `request_id` that start with `verify-pome-`, then the cleanup path in that feature file deletes only that item.
- Maps tools, when the catalog lists them, send the query and coordinates to Apple's Maps service. They do not read this Mac's location and they do not write Calendar, Reminders, or Notes.
- Notes Automation is a separate macOS grant from EventKit. The first Notes command may prompt. Do not click a prompt from this skill.

## Doctor

Run this before any feature:

```sh
.cursor/skills/verify-pome/scripts/verify-pome doctor
```

The helper runs `pm doctor` and `pm tools` with `POME_MODE` unset and `POME_STATE_DIR` set to the run state directory, then reads the ad-hoc signature. It writes `.cursor/skills/verify-pome/evidence/$VERIFY_POME_RUN_ID/doctor/doctor.summary`.

`worth_driving=yes` requires all of these:

- `doctor` and `tools` exit `0`
- `ok` is true, `platform` is `Darwin`, `native_built` is true, `notes_script_present` is true
- `mode` is `read-only`
- `state_directory` is the run's `VERIFY_POME_STATE_DIR`, not `~/Library/Application Support/pome`
- `icloud_sync_verified` is false
- `tool_count` equals the number of names in `pm tools`
- `codesign` reports `Identifier=local.pome.cli`
- `permission_status.ok` is true

`version_matches_checkout=yes` only when `version` equals the git-derived version for this checkout (`bun scripts/version.ts`). A preinstalled binary may report another version. Record it. Drive a feature only when its tool name is in `doctor/tools.names.txt`. Mail tools may be listed. This harness does not drive them.

`reminders_worth_driving=yes` requires `worth_driving=yes` and Reminders `full_access`. `calendar_worth_driving=yes` requires Calendar `full_access`. Without that grant, the matching feature is unreachable. Leave the status in the summary. Do not invent a stand-in that skips EventKit.

`notes_automation` is `not_tested`. Doctor does not send a Notes Apple Event. `mail_automation` is `not_tested` when the binary reports it. Doctor does not send a Mail Apple Event, and the summary records that field without changing `worth_driving`. `notes_shortcut.status` comes from `shortcuts list` and is `installed`, `not_installed`, or `unknown`. Those fields do not change `worth_driving`. Do not run `pm setup notes-shortcut` during verification: that command opens Shortcuts.app. Do not run `shortcuts run` unless the user has already added the shortcut and asked for a conversion check.

## Drive

The harness is `.cursor/skills/verify-pome/scripts/verify-pome`. Put `--mode` on the helper when the user command needs it. The helper places `--mode` before the `pm` subcommand and unsets `POME_MODE` so the shell environment cannot widen the gate.

```sh
.cursor/skills/verify-pome/scripts/verify-pome call \
  --feature preview-reminder --name dry-run --mode read-write -- \
  call reminders_create_reminder --json '{"list_id":"LIST_ID","title":"verify-pome-EXAMPLE","dry_run":true,"request_id":"verify-pome-EXAMPLE"}'
```

`--dest scratch` writes the transcript under `/tmp/$VERIFY_POME_RUN_ID/` (deleted by cleanup). `--dest evidence` (the default) writes under the evidence directory (kept). Use scratch for any JSON that can contain titles, notes, event text, or account names. Use evidence for doctor, dry-run previews, empty probe searches, and the journal check.

Each drive runs in a new tmux session named `$VERIFY_POME_RUN_ID-<label>` when `tmux` is on `PATH`. Otherwise the helper `forkpty`s the binary, redirects its stdin from `/dev/null`, and records `pty:<pid>` in `<label>.session`. The command, stdout, stderr, and exit code land in `<label>.command`, `<label>.stdout`, `<label>.stderr`, and `<label>.exit`.

The helper's own exit status is `0` when `pm` was launched and the transcript was stored, including when `pm` exits `1` for an expected `read_only` error. Read `<label>.exit` for the `pm` status. A timeout (`VERIFY_POME_TIMEOUT`, default 120 seconds) kills that drive and writes `124`.

User-facing commands, from the checkout and the installed CLI:

- `"$POME_BIN" doctor`
- `"$POME_BIN" tools`
- `"$POME_BIN" call <tool> --json '<object>'` or `--file /absolute/path.json`
- `"$POME_BIN" --mode read-write call <tool> --json '<object>'`
- `"$POME_BIN" --mode full call <tool> --json '<object>'` for deletes
- `"$POME_BIN" --mode read-only serve` for MCP

MCP is the secondary surface. One request per line. Initialize before `tools/list`. This pipe is the whole server lifetime:

```sh
printf '%s\n' \
  '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25","capabilities":{},"clientInfo":{"name":"verify-pome","version":"0"}}}' \
  '{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{}}' \
  | POME_STATE_DIR="$VERIFY_POME_STATE_DIR" "$POME_BIN" --mode read-only serve
```

A successful initialize result has `serverInfo.name` `pome`. `tools/list` returns the same tool names as `pm tools`.

Reads return `{ok:true,...}` for EventKit and `{ok:true,data:...}` for Notes. Errors return `{ok:false,error:{code,message}}` and exit `1`. Usage errors exit `2`.

## Evidence

Proof for a feature lives at:

`.cursor/skills/verify-pome/evidence/$VERIFY_POME_RUN_ID/<feature>/`

Doctor's transcript lives in the sibling `doctor/` directory. Capture the command, stdout, stderr, and exit code, then a second user-facing read that shows the resulting state. For a dry run, that second read is a Reminders search for the probe title, and the journal file must be absent. A dry-run flag in the JSON is not that proof by itself.

Commit evidence only when it has no personal titles, notes, bodies, or account names. Opaque `list_id` values inside a dry-run echo are part of the command transcript. Full list, calendar, note, and message payloads stay in the scratch directory.

## Cleanup

```sh
.cursor/skills/verify-pome/scripts/verify-pome cleanup
```

Cleanup deletes `/tmp/$VERIFY_POME_RUN_ID` and kills only processes this run recorded:

- tmux sessions listed in the scratch file whose names start with `$VERIFY_POME_RUN_ID-`, and only if that session still exists
- PTY child pids whose `ps` start time still matches the start time written when the drive began

It does not call `killall`, `pkill`, or kill a `pm` chosen by process name. It does not delete `.cursor/skills/verify-pome/evidence/`. After cleanup, the evidence directory from `run.env` must still exist.

Live reminder created by an authorized feature: delete only an item whose title starts with `verify-pome-`, using the id returned at create time:

```sh
"$POME_BIN" --mode full call reminders_delete_reminder --json '{"reminder_id":"RETURNED_ID","request_id":"verify-pome-DELETE-ID"}'
```

Then search for that title again and require `total_count` `0`. Do not delete anything else. Run `verify-pome cleanup` after that, so the journal scratch disappears and the evidence stays.

## Helpers

The executable helper is `.cursor/skills/verify-pome/scripts/verify-pome`.

```sh
eval "$(.cursor/skills/verify-pome/scripts/verify-pome init)"
.cursor/skills/verify-pome/scripts/verify-pome doctor
.cursor/skills/verify-pome/scripts/verify-pome call --feature preview-reminder --name search-before -- \
  call reminders_list_reminders --json '{"query":"verify-pome-EXAMPLE","include_completed":true}'
.cursor/skills/verify-pome/scripts/verify-pome journal-check --feature preview-reminder
.cursor/skills/verify-pome/scripts/verify-pome cleanup
```

`journal-check` writes `<feature>/journal.txt`. It exits `1` when `$VERIFY_POME_STATE_DIR/requests.sqlite3` exists.

Feature recipes are in [features/README.md](features/README.md). Drive the feature file's entry points. A pass through one feature does not verify the others.

When Pome's commands or schemas change, update this skill with `/maintain-verification-skill`.
