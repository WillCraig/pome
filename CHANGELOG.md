# Changelog

Pome's version is computed from git history at build time (`VERSION` plus `scripts/version.ts`) and stamped into the running binary, `pm doctor`, the MCP server info, and `CFBundleShortVersionString` in `native/Info.plist`. This file records version-relevant changes; PATCH is never typed here. It is not a GitHub Release, and nothing here was notarized.

## Unreleased

- `contacts_list_containers` returns each container's id, name, and type. `contacts_create_contact` accepts an optional `container_id` and still uses the default container when it is omitted. A missing id is `not_found` before the save. The catalog is 53 tools.

## 0.3.0

Matches `CFBundleShortVersionString` `0.3.0` and `CFBundleVersion` `4` in `native/Info.plist`.

The catalog on this version has 52 tools: 11 Calendar, 10 Reminders, 13 Notes, 2 Maps, 6 Contacts, 8 Mail, and the two setup tools `pome_health` and `pome_request_access`. Contacts and Mail joined the catalog since 0.2.0. The command is `pm`, the skill and MCP server are `pome`, and the ad-hoc signing identifier is `local.pome.cli`.

- Added six Contacts tools: list and search contacts one page at a time, get one contact by id, list groups, and create, update, and delete contacts. Creates go to the default Contacts account. Contact notes, photos, and group-membership writes are not included.
- Added eight Mail tools: list accounts, mailboxes, and messages; read one message; file a message; save a draft; send a new message in full mode; move a message to Trash in full mode. `doctor` does not read or send mail. Live Mail checks are in `docs/MAIL-ACCEPTANCE.md`.
- Added an MIT license, a clean-checkout install guide, and researched notes on ad-hoc signing, Developer ID, and notarization.
- `./scripts/build.sh --binary-only` installs the `pm` binary without the Codex skill.

## 0.2.0

Matches `CFBundleShortVersionString` `0.2.0` and `CFBundleVersion` `3` in `native/Info.plist`.

The catalog on this version has 38 tools: `pome_health`, `pome_request_access`, Calendar, Reminders, Notes, and Maps (`maps_search_places`, `maps_directions`). There is no Contacts or Mail tool. The command is `pm`, the skill and MCP server are `pome`, and the ad-hoc signing identifier is `local.pome.cli`.

What was checked on a Mac, and what was not, is the historical record in [docs/VALIDATION.md](docs/VALIDATION.md). That record is not a release attestation for another machine.
