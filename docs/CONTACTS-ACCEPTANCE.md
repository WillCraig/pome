# Contacts live acceptance

Checks for the Contacts branch on a Mac. The unit tests use a fake store. They do not open the address book, and they were not run on the machine that added this list. Do these steps yourself. Stop at the first failure and do not keep writing.

Use names that start with `pome-accept-` and the email domain `example.invalid`. Do not edit an existing person. Do not paste real contact names, phone numbers, or addresses into an issue or a commit.

## Before any prompt

1. From this branch, run `./scripts/build.sh`. It ad-hoc signs `local.pome.cli`, runs `pm --self-test`, and replaces `"$HOME/.local/bin/pm"`. Replacing that binary can change the Calendar and Reminders identity macOS already granted. If those grants matter on this Mac, record `codesign -dv --verbose=2 "$HOME/.local/bin/pm"` before the build and expect to run `doctor` again afterward.
2. Use a temporary journal. Do not point it at `~/Library/Application Support/pome`.

```sh
export POME_STATE_DIR="$(mktemp -d /tmp/pome-contacts.XXXXXX)"
"$HOME/.local/bin/pm" doctor
```

3. `doctor` must exit 0. In the JSON, `permission_status.permissions.contacts` is an object with `status` and `full_access`. This command must not show a Contacts prompt and must not print any contact name. `icloud_sync_verified` is false. `tool_count` is 53.
4. If Calendar status fails, `permissions.contacts` must still be present. That merge is covered by `testHealthKeepsContactsStatusWhenEventKitStatusFails` against a fake backend. A live EventKit failure is not required for this list.

## Mode gates, still with no prompt

```sh
"$HOME/.local/bin/pm" --mode read-only call contacts_create_contact --json '{"organization":"pome-accept-mode"}'
"$HOME/.local/bin/pm" --mode read-write call contacts_delete_contact --json '{"contact_id":"not-a-real-id"}'
"$HOME/.local/bin/pm" --mode read-write call contacts_create_contact --json '{"given_name":"pome-accept-preview","dry_run":true,"request_id":"pome-accept-preview"}'
"$HOME/.local/bin/pm" call contacts_list_contacts --json '{"query":"pome-accept-preview","limit":5}'
```

Expect `read_only`, then `delete_disabled`, then `ok: true` with `dry_run: true`. The last search must not return `pome-accept-preview`. The dry run must not create `POME_STATE_DIR/requests.sqlite3`.

## The only step that may prompt

Run this in a terminal you can see, and only when you are ready to answer the dialog:

```sh
"$HOME/.local/bin/pm" request-access --domain contacts
"$HOME/.local/bin/pm" doctor
```

The usage string on the dialog should be the one in `native/Info.plist`: "Let Pome read and manage the contacts you authorize on this Mac." After you allow it, `doctor` reports contacts `full_access: true`. If you deny it, later reads return `access_required` and this list stops. `request-access --domain all` does not include Contacts; that is intentional.

## Reads

```sh
"$HOME/.local/bin/pm" call contacts_list_groups --json '{}'
"$HOME/.local/bin/pm" call contacts_list_containers --json '{}'
"$HOME/.local/bin/pm" call contacts_list_contacts --json '{"limit":1}'
```

Group results are `group_id` and `name` only. Container results are `container_id`, `name`, and `type`. There is at least one container. The contact page has at most one contact, and `has_more` is true when another contact exists. `contacts_get_contact` with the returned `contact_id` returns that same id. The object has no note field and no photo bytes. `has_image` is only a boolean.

Pass a `group_id` from the list:

```sh
"$HOME/.local/bin/pm" call contacts_list_contacts --json '{"group_id":"GROUP_ID","limit":5}'
```

Then call it again with `group_id` set to `pome-accept-missing-group`. Record whether the error code is `not_found` or the page is empty. Either result is data for a follow-up; do not treat an empty page as proof the id was validated.

A name search uses Contacts' name predicate. A group filter plus `query` also matches organization text in the bridge. Try one organization-only card in the next section before calling that combination done.

## Writes

Create, then read back by the returned id. The id must match. Labels you sent as `work`, `mobile`, and `home` should come back as those tokens, not as a raw Contacts label constant.

```sh
"$HOME/.local/bin/pm" --mode read-write call contacts_create_contact --json '{
  "given_name": "pome-accept-ada",
  "family_name": "pome-accept-fixture",
  "birthday": "--02-29",
  "emails": [{"label": "work", "value": "pome-accept-ada@example.invalid"}],
  "phone_numbers": [{"label": "mobile", "value": "+1-555-0100"}],
  "postal_addresses": [{"label": "home", "city": "Exampletown", "postal_code": "00000"}],
  "request_id": "pome-accept-create-ada"
}'
```

In Contacts.app, that card is in the default account. If it landed in some other account, stop. `birthday` reads back as `--02-29`. This create omitted `container_id`. A missing id is `not_found` and does not add a card:

```sh
"$HOME/.local/bin/pm" --mode read-write call contacts_create_contact --json '{
  "given_name": "pome-accept-missing-container",
  "container_id": "pome-accept-missing-container",
  "request_id": "pome-accept-missing-container"
}'
```

Organization only, no given or family name:

```sh
"$HOME/.local/bin/pm" --mode read-write call contacts_create_contact --json '{
  "organization": "pome-accept-org",
  "request_id": "pome-accept-create-org"
}'
```

`contact_type` is `organization`. A create that also sets `given_name` stays `person` unless you pass `contact_type`.

Patch one field and leave the email in place. Fetch first. Send every email you intend to keep, because a list field replaces the whole list.

```sh
"$HOME/.local/bin/pm" --mode read-write call contacts_update_contact --json '{
  "contact_id": "ADA_ID",
  "job_title": "pome-accept-title",
  "request_id": "pome-accept-update-ada"
}'
```

Read the contact again. `job_title` is `pome-accept-title`. The email is still there. If this card is linked across two accounts, also check the other account still shows the new title. If the linked card did not change, record that and do not try a second update.

Repeat the same `request_id` and the same JSON. The second response is `replayed: true` and does not write again.

## Delete and stop

Deletes need `full`. `read-write` was already checked.

```sh
"$HOME/.local/bin/pm" --mode full call contacts_delete_contact --json '{"contact_id":"ADA_ID","request_id":"pome-accept-delete-ada"}'
"$HOME/.local/bin/pm" --mode full call contacts_delete_contact --json '{"contact_id":"ORG_ID","request_id":"pome-accept-delete-org"}'
"$HOME/.local/bin/pm" call contacts_get_contact --json '{"contact_id":"ADA_ID"}'
"$HOME/.local/bin/pm" call contacts_list_contacts --json '{"query":"pome-accept-","limit":20}'
```

Both deletes return `deleted: true`. The get returns `not_found`. The search returns no `pome-accept-` card. If a card remains, delete that id and search again. Do not delete anything whose name does not start with `pome-accept-`.

`doctor` still has `icloud_sync_verified: false`. A second device seeing the card is a separate check, and only for a card you have not deleted yet. This list deletes the cards, so it does not claim iCloud delivery.

Remove the temporary journal directory when you are finished. It is under `/tmp/pome-contacts.*`.
