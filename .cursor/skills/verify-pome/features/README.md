# Pome verification map

This directory is the maintained source for verifying the user-facing behavior of Pome. Read the index before driving `pm`, then use the matching feature file as the recipe.

## Baseline preconditions

- Resolve `POME_BIN` to `$HOME/.local/bin/pm`, or to another executable `pm` you intend to test.
- Run `eval "$(.cursor/skills/verify-pome/scripts/verify-pome init)"` so the run has its own id, evidence directory, and `/tmp` scratch directory.
- The helper sets `POME_STATE_DIR` to that scratch state directory and unsets `POME_MODE` for every drive.
- Run `.cursor/skills/verify-pome/scripts/verify-pome doctor` and require `worth_driving=yes`.
- Drive Reminders reads only when `reminders_worth_driving=yes`. Drive Calendar reads only when `calendar_worth_driving=yes`.
- Never drive an Apple store from a second verification run at the same time.
- Do not drive `mail_*` tools. Do not send or delete mail. Live Mail checks are `docs/MAIL-ACCEPTANCE.md`, run by a person at the Mac.

## Driving conventions

- Start every recipe from the baseline state unless its preconditions say otherwise.
- Treat every command as literal. Keep tool names, flags, and JSON keys unchanged.
- Run `pm` only through `verify-pome call` (or `verify-pome doctor` for the health check).
- Put `--mode` on `verify-pome call` when the recipe shows a mode. The helper inserts it before the subcommand.
- Send list, calendar, note, and other personal payloads to `--dest scratch`.
- Send doctor output, dry-run previews, empty probe searches, and the journal check to evidence.
- Restore nothing that the recipe did not create. Do not remove proof artifacts during cleanup.

## Proof and skip reporting

- Capture the user action and the resulting state, not only the final JSON field that repeats the request.
- CLI proof includes the command, stdout, stderr, and exit code.
- Mutation proof includes a later read of the target. A dry run's later read must show the probe title was not saved, and `requests.sqlite3` must be absent from the run state directory.
- Record the feature id and entry point with every artifact (`--feature` and `--name`).
- Report an unreachable path with the attempted command and the unmet precondition.
- Do not report a skipped entry point as verified through a different path.

## Feature entry contract

Each feature file starts with an H1 title and one paragraph describing the user-visible behavior. It then uses exactly four H2 sections in this order.

1. `Sub-features` lists short IDs with one line for each behavior.
2. `How to get to it (user POV)` lists every user entry point.
3. `Driving it with verify-pome` starts with `Preconditions:` and uses labeled bullets that pair each user action with an exact command and observable result.
4. `Gotchas` lists traps that can waste or invalidate a verification run.

Keep implementation details out of the map. Name only user paths, stable handles, required state, commands, and observable proof.

## Features

- [Inspect setup](./inspect-setup.md) covers `pm doctor`, the tool catalog, and the stdio MCP handshake.
- [Preview a reminder](./preview-reminder.md) covers a dry-run create, the read-only gate, and proof that Reminders did not gain that title.
- [List calendars](./list-calendars.md) covers discovering calendars and their writable flag.
- [List Notes accounts](./list-notes.md) covers the Notes account listing a user runs before creating a note.
- [Search places](./search-places.md) covers place lookup when the installed catalog lists the Maps tools.
