# Use with Grok on a Mac

Grok Build and Grok Bot are different. Grok Build here can start a local process on this Mac. Grok Bot normally works on its cloud computer and can run this command only when that chat is allowed to execute on this Mac. The same binary and skill text do not make a cloud computer able to see EventKit, Contacts, Notes, or Mail on this Mac.

Grok Build documents local stdio MCP and skill directories, including `~/.grok/skills/`. [Official MCP guide](https://docs.x.ai/build/features/mcp-servers), [official skills guide](https://docs.x.ai/build/features/skills-plugins-marketplaces)

## Grok Build on this Mac

After [SETUP.md](SETUP.md), register the installed binary. These commands are for you to run. Nothing in this repo changes your Grok configuration.

```sh
grok mcp add pome -- "$HOME/.local/bin/pm" --mode read-only serve
grok mcp list --json
grok mcp doctor pome --json
```

Use `--mode read-write` when ordinary creates and edits should be available, or `--mode full` when deletion is in scope. `POME_MODE` is the same gate. To change a registration, inspect it, then remove and re-add only the intended server with its new settings. [Official CLI reference](https://docs.x.ai/build/cli/reference)

Grok Build reads `SKILL.md` for skills. The `agents/openai.yaml` metadata is for OpenAI clients. You can install the bundled skill into Grok's local skill directory, or rely on the MCP server above. From this checkout:

```sh
./scripts/install-skill.sh --destination "$HOME/.grok/skills/pome"
```

The installer backs up an existing skill under `~/.grok/skill-backups/pome`, outside discovery, and copies the current instructions. It does not edit Grok or MCP configuration or access Apple app contents. The skill calls `"$HOME/.local/bin/pm"` and does not need this checkout. Refresh Grok's skill discovery if it retains an older version. Invoke it as `/pome` in Grok Build; `$pome` is the Codex invocation.

A connection check:

> Use pome and `"$HOME/.local/bin/pm"` on this Mac. Run doctor, list accounts and containers, and identify my iCloud calendar, list, and folder. Follow my requested scope and the host's approval controls. Do not change app content during this check.

## Grok Bot

Grok Bot's own guide says local commands run only when local-computer use is enabled and approved for that chat. A macOS app on the desktop does not prove the Bot's terminal is this Mac. Check the execution environment before relying on it. [Official computer and apps guide](https://docs.x.ai/grok-bot/computer-and-apps)

When that chat can run commands on this Mac, give it the complete [skills/pome/SKILL.md](../skills/pome/SKILL.md) instructions and ask it to save a private skill named `pome`. Reference the saved skill using `/` in the desktop composer. The local installer does not create a Bot skill or connection. The instructions tell the bot to resolve and run `"$HOME/.local/bin/pm"` on the connected Mac. If that binary is missing, or the environment is not this Mac, the bot should say so and stop. [Official Bot skills guide](https://docs.x.ai/grok-bot/skills-routines-and-automations)

This package does not create a Grok Bot connection. Pasting the skill does not grant macOS privacy permission, approve local execution, or make the Mac available while it is offline. Do not add a cloud connector, tunnel, or broker. None is included, and a path on this Mac is not a remote connector URL.

## Cloud-only Grok or API clients

Grok's remote MCP APIs use Streaming HTTP or SSE, and its custom connectors need a reachable server URL. This package is local stdio only, so `"$HOME/.local/bin/pm"` is not a cloud connector URL. [Official remote MCP guide](https://docs.x.ai/developers/tools/remote-mcp), [official connector guide](https://docs.x.ai/grok/connectors)

No broker, public endpoint, tunnel, or cloud credential is included. Do not expose an unauthenticated Apple-data endpoint or a remote shell. A cloud-only client cannot read or write Calendar, Reminders, Notes, Contacts, or Mail by being told this path.

MCP discovery, when a local client has it, establishes transport and schema. It does not establish Apple permissions, personal-content reads or writes, notification delivery, or iCloud propagation. Use the staged check in [DOTS.md](DOTS.md) as the model: doctor and container lists first, then one real write and readback, then another device only if you need to claim sync.
