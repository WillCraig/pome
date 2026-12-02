# Voice and naming

Public copy uses one name, one tagline, and the limits of the tool.

## Name

The public name is **Pome**. The command is `pm`. The skill and the MCP server are `pome`. The signing identifier is `local.pome.cli`.

Do not rename one of those without updating the binary, the skill, the signing id, and the docs together.

## Tagline

Local tools so agents can use Calendar, Reminders, and Notes on your Mac.

Use that sentence for the README hero, the demo page, and the social preview. It describes local Apple-app tools on the Mac the reader already uses.

## Words to keep

Pome, `pm`, `pome`, Calendar, Reminders, Notes, Maps, Contacts, Mail, `read-only`, `read-write`, `full`, `dry_run`, `request_id`, `local.pome.cli`.

App names stay the Apple names. Mode names stay the catalog names.

## Words and claims to avoid

- The maintainer’s real name, a personal photo, a personal social handle, or a second GitHub account. The existing repository is the code home. Linking that repository is fine. A future social account would be a Pome project account, using this tagline and `site/brand/` artwork, not a personal profile.
- Full Apple UI parity. Say what the catalog does, then the boundary.
- A local write as proof of iCloud delivery. A readback on this Mac shows local persistence. Another device has to be checked before claiming propagation. `icloud_sync_verified` in `pm doctor` stays false.
- `pm doctor` as a reader of app contents. It reports setup and permission status and does not prompt.
- Installation or a skill refresh as a permission grant. Calendar, Reminders, Contacts, Notes Automation, and Mail Automation are separate, explicit steps. Maps needs no location permission.
- Mail rules, VIP, plugins, account passwords, or a send result as proof of remote delivery. Mail is in the catalog for listing, reading, filing, drafts, sending in full mode, and moving a message to Trash in full mode. Contacts is in the catalog for list/search/get/create/update/delete; contact notes, photos, and group-membership writes are not. Maps is in the catalog for place lookup and written directions. It does not start navigation, save favorites, or read location history.
- A model API, an Apple ID password, a listening port, or a subscription. Pome does not use them. Say that as a limit, not as a feature list for a service that does not exist.

## Where the artwork lives

| File | Use |
| --- | --- |
| `site/brand/mark.svg` | Logo mark for the README, the demo header, and the favicon |
| `site/brand/icon-512.png` | Square icon for a project avatar or touch icon source |
| `site/apple-touch-icon.png` | Apple touch icon |
| `site/favicon-32.png` | Small PNG favicon |
| `site/og.png` | Open Graph and social preview, 1200×630 |
| `site/brand/og.html` | Source layout for `site/og.png`. The tool count is written by `pm generate-docs` from the catalog. |

The mark is a cut pomegranate: rind, pith, seeds, and calyx. It does not include a personal name or photo.

## Voice

Match the privacy strings in `native/Info.plist`: direct, specific, and limited to the Mac the person is using. “Let Pome read and manage the calendars you authorize on this Mac.”

Prefer the command, the mode, and the app over a slogan. If a sentence would still be true after deleting the product name, it is probably too vague to publish.

A pass of the public pages against this list is recorded in [VOICE-AUDIT.md](VOICE-AUDIT.md). A copyright line in a license file is the legal notice. It is not a name for the README, the skill, the demo page, or the privacy strings.
