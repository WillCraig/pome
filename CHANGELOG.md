# Changelog

Pome's version is the `CFBundleShortVersionString` in `native/Info.plist`. The running binary reports the same string from `pm doctor`. This file records that version. It is not a GitHub Release, and nothing here was notarized.

## Unreleased

- `contacts_list_containers` returns each container's id, name, and type. `contacts_create_contact` accepts an optional `container_id` and still uses the default container when it is omitted. A missing id is `not_found` before the save. The catalog is 53 tools.
- Added eight Mail tools: list accounts, mailboxes, and messages; read one message; file a message; save a draft; send a new message in full mode; move a message to Trash in full mode. The catalog is 52 tools. `doctor` does not read or send mail. Live Mail checks are in `docs/MAIL-ACCEPTANCE.md`.
- Added an MIT license, a clean-checkout install guide, and researched notes on ad-hoc signing, Developer ID, and notarization.
- `./scripts/build.sh --binary-only` installs the `pm` binary without the Codex skill.

## 0.2.0

Matches `CFBundleShortVersionString` `0.2.0` and `CFBundleVersion` `3` in `native/Info.plist`.

The catalog on this version has 38 tools: `pome_health`, `pome_request_access`, Calendar, Reminders, Notes, and Maps (`maps_search_places`, `maps_directions`). There is no Contacts or Mail tool. The command is `pm`, the skill and MCP server are `pome`, and the ad-hoc signing identifier is `local.pome.cli`.

What was checked on a Mac, and what was not, is the historical record in [docs/VALIDATION.md](docs/VALIDATION.md). That record is not a release attestation for another machine.
