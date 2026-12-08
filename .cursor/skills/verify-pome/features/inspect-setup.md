# Inspect setup

Inspect setup tells the user whether this `pm` binary is signed, which safety mode it will apply, whether Calendar and Reminders access is already granted, and which tool names it can run. It does not read Calendar, Reminders, or Notes contents, and it does not prompt.

## Sub-features

- `doctor-status` reports version, mode, state directory, and permission status.
- `doctor-catalog` lists every tool name the same binary will accept.
- `doctor-mcp` answers an MCP initialize and `tools/list` on stdio.

## How to get to it (user POV)

- Run `pm doctor` in a terminal.
- Run `pm tools` in a terminal.
- Start `pm serve` and send an MCP initialize request, then `tools/list`.

## Driving it with verify-pome

Preconditions:

- `eval "$(.cursor/skills/verify-pome/scripts/verify-pome init)"` has exported the run id and directories.
- `$POME_BIN` is executable.

- **Doctor.** Run the health check. Run `.cursor/skills/verify-pome/scripts/verify-pome doctor`. `doctor/doctor.summary` contains `worth_driving=yes`, `mode=read-only`, and `state_directory=` equal to `$VERIFY_POME_STATE_DIR`. `doctor/doctor.exit` is `0`.
- **Catalog.** The same command runs `pm tools`. `doctor/tools.exit` is `0`. `doctor/tools.names.txt` lists `reminders_create_reminder`, `reminders_list_reminders`, `calendar_list_calendars`, and `notes_list_accounts`. `doctor.summary` has `check_tool_count_matches_catalog=yes`.
- **MCP entry.** Ask the stdio server for its catalog. Run `printf '%s\n' '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25","capabilities":{},"clientInfo":{"name":"verify-pome","version":"0"}}}' '{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{}}' | POME_STATE_DIR="$VERIFY_POME_STATE_DIR" "$POME_BIN" --mode read-only serve > "$VERIFY_POME_EVIDENCE_DIR/inspect-setup/mcp.stdout" 2> "$VERIFY_POME_EVIDENCE_DIR/inspect-setup/mcp.stderr"`. The pipeline exit is `0`. The first result object has `serverInfo.name` `pome`. The second result's tool names match `doctor/tools.names.txt`.
- **Proof.** Keep `doctor/doctor.summary`, `doctor/tools.names.txt`, and `inspect-setup/mcp.stdout`. The summary shows the binary path, the reported version, and both permission statuses.

## Gotchas

- `pm doctor` does not request permission and does not list events, reminders, or notes. A green doctor does not mean a later Notes or Calendar command will succeed.
- `version_matches_checkout=no` means this binary does not report the git-derived version for this checkout. Still require `worth_driving=yes`, and only call tools whose names appear in `tools.names.txt`.
- `./scripts/build.sh` replaces `$HOME/.local/bin/pm`. Skip it when an authorized binary is already installed.
- MCP `tools/list` before initialize returns a JSON-RPC error telling the client to initialize. That is not a catalog.
- The server reads one JSON object per line and exits at stdin EOF. Leave it running only for the length of that pipe.
- `verify-pome call` feeds `pm` stdin from `/dev/null`. Use the pipe above for `serve`, with `POME_STATE_DIR` set, so the handshake is the stdin the server reads.
