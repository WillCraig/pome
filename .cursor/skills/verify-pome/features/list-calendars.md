# List calendars

List calendars shows the user the calendars on this Mac, which account each one belongs to, and whether it is writable. The command does not create or edit an event.

## Sub-features

- `calendars-list` returns every calendar EventKit exposes to this binary.
- `calendars-writable` distinguishes calendars that accept event writes.
- `calendars-default` reports the default calendar id when EventKit has one.

## How to get to it (user POV)

- Run `pm call calendar_list_calendars --json '{}'` in a terminal.
- Run `pm doctor` first and read the Calendar permission status before expecting any calendars.

## Driving it with verify-pome

Preconditions:

- `verify-pome doctor` reported `worth_driving=yes` and `calendar_worth_driving=yes`.
- `doctor/tools.names.txt` contains `calendar_list_calendars`.
- If `calendar_full_access` is `no`, stop. Report `calendar_status` from `doctor.summary`. Do not call `request-access` and do not mark this feature verified.

- **List.** Fetch calendars into scratch. Run `.cursor/skills/verify-pome/scripts/verify-pome call --feature list-calendars --name list --dest scratch -- call calendar_list_calendars --json '{}'`. `list.exit` is `0`. Stdout has `ok` true, a `calendars` array, and a `default_id` key.
- **Writable flag.** Every calendars element has `calendar_id`, `title`, `source_id`, and `writable`. At least the shape is present when the array is non-empty. An empty `calendars` array with `ok` true is a successful read of a Mac that has no calendars.
- **Count proof.** Write a one-line count into evidence, not the titles. Run `python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); rows=d["calendars"]; open(sys.argv[2],"w").write("calendar_count=%s\nwritable_count=%s\ndefault_id_present=%s\n" % (len(rows), sum(1 for row in rows if row.get("writable") is True), "yes" if "default_id" in d else "no"))' "$VERIFY_POME_SCRATCH/list-calendars/list.stdout" "$VERIFY_POME_EVIDENCE_DIR/list-calendars/count.txt"`. `count.txt` contains `calendar_count=` and `default_id_present=yes`.
- **Proof.** Keep `count.txt` and `list.exit`. Leave `list.stdout` in scratch so calendar titles are not stored as evidence.

## Gotchas

- Calendar `not_determined`, `denied`, `restricted`, or `write_only` makes this entry unreachable. Doctor already recorded the status. Calling the tool anyway returns an access error and is not a listed-calendars proof.
- `writable` is the flag a later create must obey. A calendar title match is not enough to choose a destination.
- `default_id` may be JSON null. `default_id_present=yes` means the key exists.
- The command reads the user's calendars. Do not copy `list.stdout` into the evidence directory or the pull request.
