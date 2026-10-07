# Preview a reminder

Preview a reminder lets a user check a create payload without saving a task. The same command without `dry_run` in the default mode is rejected. Afterward, Reminders has no task with the probe title, and the run's journal file was not created.

## Sub-features

- `preview-discover` resolves one writable reminder list id.
- `preview-dry-run` accepts the create payload in `read-write` mode and reports a dry run.
- `preview-mode-gate` rejects that create in the default read-only mode when `dry_run` is omitted.
- `preview-absent` shows the probe title is still absent from Reminders, including completed tasks.
- `preview-journal` shows the run state directory has no `requests.sqlite3`.

## How to get to it (user POV)

- Run `pm call reminders_list_lists --json '{}'` to copy a list id.
- Run `pm --mode read-write call reminders_create_reminder` with `dry_run` true.
- Run `pm call reminders_create_reminder` without a mode and without `dry_run` to see the read-only gate.
- Run `pm call reminders_list_reminders` with the probe title as `query`.

## Driving it with verify-pome

Preconditions:

- `verify-pome doctor` reported `worth_driving=yes` and `reminders_worth_driving=yes`.
- `doctor/tools.names.txt` contains `reminders_list_lists`, `reminders_create_reminder`, and `reminders_list_reminders`.
- `$VERIFY_POME_RUN_ID` is the probe title and the `request_id`. It starts with `verify-pome-`.

- **Discover a list.** List reminder lists and keep the personal payload in scratch. Run `.cursor/skills/verify-pome/scripts/verify-pome call --feature preview-reminder --name lists --dest scratch -- call reminders_list_lists --json '{}'`. `lists.exit` is `0`. Stdout has `ok` true and a `lists` array. Set `LIST_ID` to the `list_id` of the first object whose `writable` is true. If none is writable, stop and report the unmet writable-list precondition.
- **Search before.** Confirm the probe title is unused. Run `.cursor/skills/verify-pome/scripts/verify-pome call --feature preview-reminder --name search-before -- call reminders_list_reminders --json '{"query":"'"$VERIFY_POME_RUN_ID"'","include_completed":true}'`. `search-before.exit` is `0`. Stdout has `ok` true, `total_count` 0, `has_more` false, and `reminders` `[]`.
- **Dry run.** Preview the create. Run `.cursor/skills/verify-pome/scripts/verify-pome call --feature preview-reminder --name dry-run --mode read-write -- call reminders_create_reminder --json '{"list_id":"'"$LIST_ID"'","title":"'"$VERIFY_POME_RUN_ID"'","dry_run":true,"request_id":"'"$VERIFY_POME_RUN_ID"'"}'`. `dry-run.exit` is `0`. Stdout has `ok` true, `dry_run` true, `tool` `reminders_create_reminder`, `arguments.title` equal to `$VERIFY_POME_RUN_ID`, `arguments.list_id` equal to `$LIST_ID`, and `validation` `schema and mode only; target existence, permissions, and native constraints are not checked`. The echoed `arguments` object has no `dry_run` and no `request_id`.
- **Read-only gate.** Submit the create without a mode and without `dry_run`. Run `.cursor/skills/verify-pome/scripts/verify-pome call --feature preview-reminder --name mode-gate -- call reminders_create_reminder --json '{"list_id":"'"$LIST_ID"'","title":"'"$VERIFY_POME_RUN_ID"'","request_id":"'"$VERIFY_POME_RUN_ID"'"}'`. `mode-gate.exit` is `1`. Stdout has `ok` false and `error.code` `read_only`.
- **Search after.** Repeat the title search. Run `.cursor/skills/verify-pome/scripts/verify-pome call --feature preview-reminder --name search-after -- call reminders_list_reminders --json '{"query":"'"$VERIFY_POME_RUN_ID"'","include_completed":true}'`. `search-after.exit` is `0`. `total_count` is 0, `has_more` is false, and `reminders` is `[]`.
- **Journal.** Run `.cursor/skills/verify-pome/scripts/verify-pome journal-check --feature preview-reminder`. `journal.txt` contains `requests_sqlite3=absent`.
- **Proof.** Keep `search-before`, `dry-run`, `mode-gate`, `search-after`, and `journal.txt` in the evidence directory. Leave `lists.stdout` in scratch.

## Gotchas

- `--mode` belongs before the `pm` subcommand. `pm call --mode read-write` is a usage error (exit `2`).
- `dry_run` does not relax the mode gate. In read-only mode the same payload fails with `read_only` before a dry-run result is returned.
- A dry run does not check that the list exists. Discover the list id anyway so the payload is one a user can send. Do not treat the dry-run JSON as proof that Apple accepted a write.
- The absence search must set `include_completed` true. The default hides completed reminders.
- `query` matches title or notes as a case-insensitive substring. Use the full run id as the title so an unrelated reminder does not match.
- If `search-before` has `total_count` other than 0, stop. Do not commit that stdout. Pick a new run id.
- `lists.stdout` contains list titles. It stays in scratch and cleanup deletes it.
- This recipe does not create a reminder. Do not run a delete to clean it up.
