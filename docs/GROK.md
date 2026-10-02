# Use with Grok on a Mac

Grok Build and Grok Bot are different. Grok Build here can start a local process on this Mac. Grok Bot normally works on its cloud computer and can run this command only when that chat is allowed to execute on this Mac. The same binary and skill text do not make a cloud computer able to see EventKit or Notes.

Grok Build documents local stdio MCP and skill directories, including `~/.grok/skills/`. [Official MCP guide](https://docs.x.ai/build/features/mcp-servers), [official skills guide](https://docs.x.ai/build/features/skills-plugins-marketplaces)

## Grok Build on this Mac

After [SETUP.md](SETUP.md), register the installed binary. These commands are for you to run. Nothing in this repo changes your Grok configuration.

```sh
grok mcp add macpc -- /Users/willy/.local/bin/macpc --mode read-only serve
grok mcp list --json
grok mcp doctor macpc --json
```

Use `--mode read-write` when ordinary creates and edits should be available, or `--mode full` when deletion is in scope. `MACPC_MODE` is the same gate. To change a registration, use Grok's update, remove, and add flow after looking at the current configuration. Do not replace an unrelated server.

Grok Build reads `SKILL.md` for skills. The `agents/openai.yaml` metadata is for OpenAI clients. You can put [skills/apple-icloud/SKILL.md](../skills/apple-icloud/SKILL.md) in a Grok skill directory, or rely on the MCP server above. The skill calls `/Users/willy/.local/bin/macpc` and does not need this checkout. There is no skill installer.

A connection check:

> Use apple-icloud and `/Users/willy/.local/bin/macpc` on this Mac. Run doctor, list accounts and containers, and identify my iCloud calendar, list, and folder. Follow my requested scope and the host's approval controls. Do not change app content during this check.

## Grok Bot

Grok Bot's own guide says local commands run only when local-computer use is enabled and approved for that chat. A macOS app on the desktop does not prove the Bot's terminal is this Mac. Check the execution environment before relying on it. [Official computer and apps guide](https://docs.x.ai/grok-bot/computer-and-apps)

When that chat can run commands on this Mac, paste [skills/apple-icloud/SKILL.md](../skills/apple-icloud/SKILL.md) into Grok Bot's skill editor. There is no skill installer and no Bot-specific installer. The pasted file tells the bot to run `/Users/willy/.local/bin/macpc`. If that binary is missing, or the environment is not this Mac, the bot should say so and stop.

This package does not create a Grok Bot connection. Pasting the skill does not grant macOS privacy permission, approve local execution, or make the Mac available while it is offline. Do not add a cloud connector, tunnel, or broker. None is included, and a path on this Mac is not a remote connector URL.

## Cloud-only Grok or API clients

Grok's remote MCP APIs use Streaming HTTP or SSE, and its custom connectors need a reachable server URL. This package is local stdio only, so `/Users/willy/.local/bin/macpc` is not a cloud connector URL. [Official remote MCP guide](https://docs.x.ai/developers/tools/remote-mcp), [official connector guide](https://docs.x.ai/grok/connectors)

No broker, public endpoint, tunnel, or cloud credential is included. Do not expose an unauthenticated Apple-data endpoint or a remote shell. A cloud-only client cannot read or write Calendar, Reminders, or Notes by being told this path.

MCP discovery, when a local client has it, establishes transport and schema. It does not establish Apple permissions, personal-content reads or writes, notification delivery, or iCloud propagation. Use the staged check in [DOTS.md](DOTS.md) as the model: doctor and container lists first, then one real write and readback, then another device only if you need to claim sync.
