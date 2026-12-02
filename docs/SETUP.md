# Set up the connected Mac

A clean checkout builds with [INSTALL.md](INSTALL.md). Signing choices, including reports about macOS 26 and ad-hoc binaries, are in [SIGNING.md](SIGNING.md). This page is the permission and client setup that follows a successful build.

## Build and inspect

Building uses the checkout. Running the tool does not. The installed command is `"$HOME/.local/bin/pm"`. It does not need this repo, Python, or a second helper.

macOS 14+ and Swift 6 command-line tools are required to build. Run these commands from your checkout:

```sh
./scripts/build.sh
"$HOME/.local/bin/pm" doctor
```

If Swift 6 or newer is unavailable, install Apple's Command Line Tools with `xcode-select --install`, finish Apple's installer, and rerun the build.

`./scripts/build.sh` builds the release binary, ad-hoc signs it for this Mac, runs the native self-test, and copies it to `"$HOME/.local/bin/pm"`. It then installs or refreshes the local Codex skill as described below. `./scripts/build.sh --binary-only` stops after the binary, for a machine that will not use the Codex skill. Building and installing do not read or change Apple app contents, request permissions, or edit existing MCP registrations. There is no notarization, Developer ID, or GUI. Copying the binary to another Mac is outside this setup. Replacing the binary can change the privacy identity macOS associates with it, so run `doctor` again after a rebuild. The self-test does not read app data.

`doctor` reports setup and permission status. It does not prompt and does not read app contents. A successful build does not mean Calendar, Reminders, Contacts, Notes Automation, or Mail Automation access is granted.

## First setup after the rename

Pome 0.2.0 uses the `pm` command, the `pome` MCP server name, and the `pome` skill. Run the build from your checkout. Update existing client registrations and saved instructions to use `pm` and `pome`; invoke the skill as `$pome` in Codex or `/pome` in Grok Build. MCP configurations are not edited automatically.

The installer archives a recognized older bundled skill outside discovery and installs `${CODEX_HOME:-$HOME/.codex}/skills/pome`. Restart or refresh the client to load the `pome` skill and the new tool catalog.

Use `POME_MODE`, `POME_STATE_DIR`, and the skill launcher's `POME_BIN`. Pome uses `~/Library/Application Support/pome` for its journal unless you override the state directory. An optional `scope.json` in that directory names the containers a call may use. When the file is absent, calls are unchanged. `doctor` reports whether it is loaded and how many ids it holds, without printing those ids.

The new signing identifier is `local.pome.cli`. Run `"$HOME/.local/bin/pm" doctor` after installation to check authorization. If a domain reports `not_determined`, run `request-access` explicitly for the domains you want as described below. Previous-build grants are not assumed. Installation does not request permissions or access Apple app contents; these instructions do not imply that a fresh consent sequence has been tested.

## Grant Apple app permissions

Run this interactively on the connected Mac when you are ready to authorize Calendar and Reminders:

```sh
"$HOME/.local/bin/pm" request-access --domain all
```

`--domain` is `calendar`, `reminders`, `contacts`, or `all`. `all` is Calendar and Reminders only; request Contacts separately. Accept the macOS prompts for the domains you want. If a domain is already denied or restricted, the command does not prompt again; it reports Settings advice. Review **System Settings → Privacy & Security → Calendars / Reminders / Contacts** for the process macOS names. EventKit and Contacts calls require permission that is already granted. They do not silently prompt.

To authorize only a remaining domain:

```sh
"$HOME/.local/bin/pm" request-access --domain reminders
"$HOME/.local/bin/pm" request-access --domain contacts
"$HOME/.local/bin/pm" doctor
```

Contacts uses Apple's Contacts framework in the `pm` process. `doctor` reports Contacts status without prompting and without printing contact names. The prompt text is the `NSContactsUsageDescription` in `native/Info.plist`: "Let Pome read and manage the contacts you authorize on this Mac." New contacts go to the default Contacts account; there is no account argument. Contact notes, photos, and group-membership writes are not included; see [CAPABILITIES.md](CAPABILITIES.md). A live checklist is [CONTACTS-ACCEPTANCE.md](CONTACTS-ACCEPTANCE.md).

Permission status recorded for an older helper does not automatically apply to this binary. See [VALIDATION.md](VALIDATION.md) for what was actually observed on this Mac. The native self-test does not click through a fresh pair of macOS consent prompts.

Notes uses Apple Events. The first real Notes operation may ask for **Automation** permission for the process that launches `pm`:

```sh
"$HOME/.local/bin/pm" call notes_list_accounts --json '{}'
```

That is the only prompt in the default Notes setup. `doctor` does not send a Notes Apple Event. It reports `notes_automation: not_tested`. Review **System Settings → Privacy & Security → Automation** if macOS reports a denial. Grant the host macOS shows. Approval for Terminal does not guarantee approval for Dots, Grok, or another client. These operations do not need Accessibility permission, and they do not need Full Disk Access.

Mail uses the same Automation permission, for the Mail app. `doctor` does not send a Mail Apple Event. It reports `mail_automation: not_tested` and does not read or send mail. The first Mail command launches Mail and may ask the process that launches `pm` for permission to control Mail. The usage text is the `NSAppleEventsUsageDescription` in `native/Info.plist`, which names both Notes and Mail. There is no `request-access` domain for Mail. Sending a message and moving one to Trash need `--mode full`. A live checklist is [MAIL-ACCEPTANCE.md](MAIL-ACCEPTANCE.md).

Maps uses MapKit. There is no `request-access` domain for Maps and no location permission to grant. `maps_search_places` and `maps_directions` send the query, the caller-supplied region, and the coordinates to Apple's Maps service; they do not read this Mac's location. `doctor` does not start a location session.

Checklist lines are stored as ordinary `[ ]` and `[x]` text. Native circles are optional. Run this once when you want them:

```sh
"$HOME/.local/bin/pm" setup notes-shortcut
```

Shortcuts.app opens only for that import. Click **Add Shortcut**. If macOS warns that the shortcut is unsigned, confirm the add. Do not run the shortcut from the app. Then run `doctor`. It runs `shortcuts list` and reports `notes_shortcut.status` as `installed`, `not_installed`, or `unknown`. It does not create the shortcut and it does not open Shortcuts. If the name is already installed, `setup notes-shortcut` leaves Shortcuts closed.

The first later conversion may ask **Shortcuts** for permission to control Notes. Allow it. `shortcuts run` does not open the Shortcuts window. Without the shortcut, writes keep the placeholder lines and say so. Do not grant Full Disk Access for this setup. Pome does not read or write `NoteStore.sqlite`.

A Markdown pipe table is stored as text the same way. Native tables are a second optional shortcut:

```sh
"$HOME/.local/bin/pm" setup notes-tables-shortcut
```

That import is separate from the checklist shortcut. `doctor` reports `notes_table_shortcut` from the same `shortcuts list`. Without `Pome Notes Tables`, the pipe rows stay in the note. The shortcut calls Add Table to Note. It was not run against a live note in the change that added it, so a converted result does not by itself prove the cells. See [notes-tables.md](research/notes-tables.md).

## Resolve your iCloud destinations

```sh
"$HOME/.local/bin/pm" call calendar_list_calendars --json '{}'
"$HOME/.local/bin/pm" call calendar_sources --json '{"domain":"reminders"}'
"$HOME/.local/bin/pm" call reminders_list_lists --json '{}'
"$HOME/.local/bin/pm" call notes_list_accounts --json '{}'
"$HOME/.local/bin/pm" call notes_list_folders --json '{}'
"$HOME/.local/bin/pm" call contacts_list_groups --json '{}'
"$HOME/.local/bin/pm" call mail_list_accounts --json '{}'
"$HOME/.local/bin/pm" call mail_list_mailboxes --json '{}'
```

The first Notes or Mail command in that list may ask for Automation permission, and Contacts listing needs Contacts access already granted. Choose the actual iCloud account and a writable calendar, list, folder, or mailbox. Contacts has no account argument: use a group ID only to filter `contacts_list_contacts`, page with `limit` and `offset`, and note that creates go to the default Contacts account. Maps needs no destination: search with `maps_search_places`, then pass the returned coordinates to `maps_directions`. Keep the returned IDs for the session. Do not choose a destination by title alone: account names, folder names, and mailbox names can repeat. This package does not sign into iCloud or change which apps sync. Enable the Apple accounts you want in macOS first.

## Give the skill to an agent

The build installs [skills/pome](../skills/pome/) into `${CODEX_HOME:-$HOME/.codex}/skills/pome`. Run the installer separately from this checkout to refresh the skill without rebuilding:

```sh
./scripts/install-skill.sh
```

An existing skill is backed up under `${CODEX_HOME:-$HOME/.codex}/skill-backups/pome`, outside the skill discovery directory, before replacement. This refresh replaces earlier Python CLI instructions and checkout locators with the current Swift CLI instructions. The installed skill calls `"$HOME/.local/bin/pm"` and does not need the checkout open. Restart or refresh the client as needed to load the updated instructions; existing chats or MCP server processes may retain older state.

If another installation is already running for the same destination, let it finish before retrying. A failed replacement restores the previous skill when the destination is still absent, and reports any staging or backup paths that need attention.

The bundled skill launcher resolves `POME_BIN` when set, otherwise `"$HOME/.local/bin/pm"`. The paste-ready instructions use the default path; adapt those instructions if you choose a different binary location.

For another local client, pass an absolute destination ending in `pome`, for example:

```sh
./scripts/install-skill.sh --destination "$HOME/.grok/skills/pome"
```

For that destination, an existing skill is backed up under `~/.grok/skill-backups/pome`, outside skill discovery. The installer copies skill files only; it does not edit Grok or MCP configuration, grant computer access, or access Apple app contents.

For Grok Bot, give it [skills/pome/SKILL.md](../skills/pome/SKILL.md) and ask it to save a private `pome` skill, as described in [GROK.md](GROK.md). That file is self-contained and resolves the binary under the logged-in account's `$HOME`. The bot can use it only when that chat is allowed to run commands on this Mac. The binary has to be installed first.

Hermes Agent and OpenClaw use the same `skills/pome` directory. Fresh-Mac steps, including Calendar authorization before the first event write, are in [HERMES.md](HERMES.md) and [OPENCLAW.md](OPENCLAW.md). Those guides do not grant permission by copying the skill.

## Local MCP clients

The server speaks MCP on stdin/stdout only:

```sh
"$HOME/.local/bin/pm" --mode read-write serve
```

`POME_MODE` is an alternative to `--mode`. The mode is fixed when the server starts; restart it to change mode. The direct CLI takes `--mode` **before** the subcommand. A dry run checks that mode, so a mutation preview needs `read-write` or `full`.

The [JSON example](../examples/mcp.local.json) is one `mcpServers` shape. Replace `YOUR_USERNAME` with your Mac account name, confirm your client's format, and use the actual absolute installed binary path before copying it; JSON clients do not necessarily expand `$HOME`. For a local Codex client, the shell resolves the path here:

```sh
codex mcp add pome -- "$HOME/.local/bin/pm" --mode read-write serve
codex mcp list
```

Add this only if you want a separate Pome server next to tools you already have. Existing `apple-calendar`, `apple-reminders`, and `apple-notes` registrations are different connections. Pome does not replace or edit them. Local stdio servers are described in [OpenAI's MCP guide](https://learn.chatgpt.com/docs/extend/mcp).

Use `read-only` to browse, `read-write` for ordinary changes, or `full` when the request includes deletion or sending mail. This server does not listen on the network. A cloud-only agent cannot start it by knowing the path. There is no tunnel or remote broker. Dots can use a [connected Mac](DOTS.md). Grok Bot needs its own [approved local execution](GROK.md).

## Verify one real workflow

After permissions and the agent path work, do one real action in a destination you chose. Ask for a reminder with a specific due date, then fetch it by the returned ID. Check the title, list, completion state, due date, and alarm separately. Look at the same item on a second Apple device if you want to establish iCloud propagation.

For Calendar, include a date and timezone and verify start and end, including the exclusive end of an all-day event. For Notes, start with a new plain note before editing rich notes; read back the title, body, and folder. For Contacts, fetch by the returned `contact_id` and check the fields; one page is not the whole address book. For Mail, list accounts and mailboxes first, then read by the returned message ID; reading content can mark a message read. For Maps, search for a place, then request directions with the returned coordinates.

Live acceptance needs those app operations and the actual Dots or Grok path. The build and `swift test` do not establish either.
