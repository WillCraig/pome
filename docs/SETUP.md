# Set up the connected Mac

## Build and inspect

Building uses the checkout. Running the tool does not. The installed command is `/Users/willy/.local/bin/macpc`. It does not need this repo, Python, or a second helper.

macOS 14+ and Swift 6 command-line tools are required to build.

```sh
cd /Users/willy/Developer/macpc
./scripts/build.sh
/Users/willy/.local/bin/macpc doctor
```

If Swift 6 or newer is unavailable, install Apple's Command Line Tools with `xcode-select --install`, finish Apple's installer, and rerun the build.

`./scripts/build.sh` builds the release binary, ad-hoc signs it for this Mac, runs the native self-test, and copies it to `/Users/willy/.local/bin/macpc`. There is no notarization, Developer ID, or GUI. Copying the binary to another Mac is outside this setup. Replacing the binary can change the privacy identity macOS associates with it, so run `doctor` again after a rebuild. The self-test does not read app data.

`doctor` reports setup and permission status. It does not prompt and does not read Calendar, Reminders, or Notes contents. A successful build does not mean Notes Automation access is granted.

## Grant Apple app permissions

Run this interactively on the connected Mac when you are ready to authorize Calendar and Reminders:

```sh
/Users/willy/.local/bin/macpc request-access --domain all
```

`--domain` is `calendar`, `reminders`, or `all`. Accept the macOS prompts for the domains you want. If a domain is already denied or restricted, the command does not prompt again; it reports Settings advice. Review **System Settings → Privacy & Security → Calendars / Reminders** for the process macOS names. EventKit calls require permission that is already granted. They do not silently prompt.

To authorize only a remaining domain:

```sh
/Users/willy/.local/bin/macpc request-access --domain reminders
/Users/willy/.local/bin/macpc doctor
```

Permission status recorded for an older helper does not automatically apply to this binary. See [VALIDATION.md](VALIDATION.md) for what was actually observed on this Mac. The native self-test does not click through a fresh pair of macOS consent prompts.

Notes uses Apple Events. The first real Notes operation may ask for **Automation** permission for the process that launches `macpc`:

```sh
/Users/willy/.local/bin/macpc call notes_list_accounts --json '{}'
```

Review **System Settings → Privacy & Security → Automation** if macOS reports a denial. Grant the host macOS shows. Approval for Terminal does not guarantee approval for Dots, Grok, or another client. These operations do not need Accessibility permission.

## Resolve your iCloud destinations

```sh
/Users/willy/.local/bin/macpc call calendar_list_calendars --json '{}'
/Users/willy/.local/bin/macpc call calendar_sources --json '{"domain":"reminders"}'
/Users/willy/.local/bin/macpc call reminders_list_lists --json '{}'
/Users/willy/.local/bin/macpc call notes_list_accounts --json '{}'
/Users/willy/.local/bin/macpc call notes_list_folders --json '{}'
```

Choose the actual iCloud account and a writable calendar, list, or folder. Keep the returned IDs for the session. Do not choose a destination by title alone: account names and folder names can repeat. This package does not sign into iCloud or change which apps sync. Enable the Apple accounts you want in macOS first.

## Give the skill to an agent

There is no skill installer. Paste [skills/apple-icloud/SKILL.md](../skills/apple-icloud/SKILL.md) into Grok Bot's skill editor. That file is self-contained and always calls `/Users/willy/.local/bin/macpc`. The bot can use it only when that chat is allowed to run commands on this Mac. See [GROK.md](GROK.md).

A local agent that already runs on this Mac can be pointed at the same file. It does not need a checkout locator. The binary has to be installed first.

## Local MCP clients

The server speaks MCP on stdin/stdout only:

```sh
/Users/willy/.local/bin/macpc --mode read-write serve
```

`MACPC_MODE` is an alternative to `--mode`. The mode is fixed when the server starts; restart it to change mode. The direct CLI takes `--mode` **before** the subcommand. A dry run checks that mode, so a mutation preview needs `read-write` or `full`.

The [JSON example](../examples/mcp.local.json) is one `mcpServers` shape. Confirm your client's format before copying it. For a local Codex client:

```sh
codex mcp add macpc -- /Users/willy/.local/bin/macpc --mode read-write serve
codex mcp list
```

Add this only if you want a separate macpc server next to tools you already have. Existing `apple-calendar`, `apple-reminders`, and `apple-notes` registrations are different connections. macpc does not replace or edit them. Local stdio servers are described in [OpenAI's MCP guide](https://learn.chatgpt.com/docs/extend/mcp).

Use `read-only` to browse, `read-write` for ordinary changes, or `full` when the request includes deletion. This server does not listen on the network. A cloud-only agent cannot start it by knowing the path. There is no tunnel or remote broker. Dots can use a [connected Mac](DOTS.md). Grok Bot needs its own [approved local execution](GROK.md).

## Verify one real workflow

After permissions and the agent path work, do one real action in a destination you chose. Ask for a reminder with a specific due date, then fetch it by the returned ID. Check the title, list, completion state, due date, and alarm separately. Look at the same item on a second Apple device if you want to establish iCloud propagation.

For Calendar, include a date and timezone and verify start and end, including the exclusive end of an all-day event. For Notes, start with a new plain note before editing rich notes; read back the title, body, and folder.

Live acceptance needs those app operations and the actual Dots or Grok path. The build and `swift test` do not establish either.
