# Voice audit

Checked against [VOICE.md](VOICE.md) on 2026-11-07. The standard was already written for closed issue #11. This pass applies it to the public pages. Pages that already matched were left alone.

The tagline stays: "Local tools so agents can use Calendar, Reminders, and Notes on your Mac." Maps is named where the catalog is listed. At audit time Contacts and Mail stayed unshipped.

> Consolidation update (2026-11-11): the catalog is now 44 tools and Contacts is shipped. The counts and "Contacts and Mail stay unshipped" below describe the audit-time 38-tool state and are kept as the dated record of that pass. Mail later joined the catalog. Current counts live in `docs/CAPABILITIES.md`.

## What changed

| Page | Change |
| --- | --- |
| `README.md` | The first command is a Calendar dry run. The demo sentence no longer says the demo page plays that same session; the demo is still its own scripted transcript. |
| `skills/pome/SKILL.md` | The first mutation example is `calendar_create_event` with `dry_run`. The tool count is spelled as 11 Calendar, 10 Reminders, 13 Notes, 2 Maps, and 2 setup tools, and Contacts and Mail are named as absent. |
| `docs/CAPABILITIES.md` | The opening sentence states that 38-tool split and that Contacts and Mail are not registered. |
| `docs/QUICKSTART.md`, `docs/HERMES.md`, `docs/OPENCLAW.md` | New. They lead with Calendar, say install is not a permission grant, and do not treat a local write as iCloud delivery. |
| `docs/VALIDATION.md` | Removed an account home-directory path from the historical Python-era row. The rest of that record is unchanged. |
| `docs/ROADMAP.md` | The #11 row now points here. The #16 row matches the site: Contacts and Mail are not marked shipped. |
| `docs/VOICE.md` | Points at this audit. A license copyright line is the legal notice, not copy for the README or the privacy strings. |

## Left alone

These already used the tagline, the command names, and the catalog limits. They were not rewritten.

- `native/Info.plist` privacy strings.
- `docs/PRIVACY.md`, `docs/CAPABILITIES.md` boundaries below the new opening sentence, `docs/NOTES-CAPABILITIES.md`, `docs/WORKFLOWS.md`, `docs/DOTS.md`, `docs/GROK.md`, `docs/DEVELOPMENT.md`.
- `docs/TOOLS.md` and `examples/tools.json`. They are generated. This pass did not regenerate them because the catalog did not change. Count of `## ` headings in `docs/TOOLS.md` is 38.
- `site/index.html` tool-coverage section. Counted from `Sources/PomeCore/Catalog.swift`: `calendar_*` 11, `reminders_*` 10, `notes_*` 13, `maps_*` 2, `pome_health` and `pome_request_access`. The facts list, the four app cards, and the "Contacts and Mail are still open" section match that catalog. Closed issue #16 asked to mark Contacts and Mail shipped. That premise is still false, so the section was not changed to claim them.
- `site/og.png` and `site/brand/og.html`. The tagline and "38 tools · version 0.2.0" match. No personal name.
- Skill references under `skills/pome/references/`.

## Words checked

Public markdown and the demo page were searched for a maintainer name, a claim of full Apple UI parity, and a claim that a local write proves iCloud delivery. The remaining "parity" sentence is the one that refuses the claim (`docs/CAPABILITIES.md`). `icloud_sync_verified` stays false in the docs that mention it. The repository URL `WillCraig/pome` remains where a page links to this repository; VOICE.md allows linking the existing repository.
