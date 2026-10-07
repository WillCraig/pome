# List Notes accounts

List Notes accounts shows the user which Notes accounts this Mac can script, including each account id and its default folder id. It does not create a note or read note bodies.

## Sub-features

- `notes-accounts` returns the Notes accounts the Automation grant allows.
- `notes-default-folder` includes a default folder id on each account.
- `notes-denied` reports an Automation denial without changing Notes.

## How to get to it (user POV)

- Run `pm call notes_list_accounts --json '{}'` in a terminal.
- If macOS asks for Automation access to Notes, that prompt is the grant. This verification does not click it.

## Driving it with verify-pome

Preconditions:

- `verify-pome doctor` reported `worth_driving=yes`.
- `doctor/tools.names.txt` contains `notes_list_accounts`.
- Doctor does not report Notes Automation. The first Notes command is the check. If a consent prompt appears, stop and leave the prompt for the user.

- **List accounts.** Run `.cursor/skills/verify-pome/scripts/verify-pome call --feature list-notes --name accounts --dest scratch -- call notes_list_accounts --json '{}'`. On success, `accounts.exit` is `0`. Stdout has `ok` true and `data.accounts` as an array. `data.total` equals the array length. Each element has `id`, `name`, `upgraded`, and `default_folder_id`.
- **Count proof.** Write the count only. Run `python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); rows=d["data"]["accounts"]; open(sys.argv[2],"w").write("account_count=%s\ntotal=%s\n" % (len(rows), d["data"]["total"]))' "$VERIFY_POME_SCRATCH/list-notes/accounts.stdout" "$VERIFY_POME_EVIDENCE_DIR/list-notes/count.txt"`. `count.txt` has `account_count=` equal to `total=`.
- **Denial.** If `accounts.exit` is `1`, stdout has `ok` false and an `error.code`. Record that code in `count.txt` as `unreachable=<code>` and stop. Do not mark the account list verified.
- **Proof.** Keep `count.txt` and `accounts.exit`. Leave `accounts.stdout` in scratch so account names stay out of evidence.

## Gotchas

- Notes results use `data`. EventKit results do not. Read `data.accounts`, not a top-level `accounts` key.
- Automation permission follows the process that launches `pm`. A grant for Terminal does not automatically grant a grant for another host.
- A locked note is not involved in this command. Do not pass `include_body`.
- Account names can repeat across what a person considers one iCloud login. Later creates need the returned `id` and `default_folder_id`, not the display name alone.
- This recipe does not create a note. There is nothing to delete in Notes afterward.
