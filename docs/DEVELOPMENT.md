# Development and validation

The SwiftPM package is `Pome`; its executable product is `pm` and current release is 0.2.0. The MCP server and agent skill use the name `pome`.

## Layout

- `Sources/PomeCore`: tool catalog, validation, journal, and MCP.
- `Sources/NotesBridge`: Notes argument safety and the embedded AppleScript source.
- `Sources/MailBridge`: Mail argument safety and the embedded AppleScript source. Keep `MailScript.swift` synchronized with `scripts/mail.applescript`. Tests use a fake runner and do not send mail.
- `Sources/AppleBridge`: EventKit, called in-process by the pm executable.
- `Sources/MapsBridge`: MapKit place lookup and directions. Tests use a fixture client and do not call Apple's network or read this Mac's location.
- `Sources/pm`: the command-line entry point.
- `skills/pome/SKILL.md`: paste-ready agent instructions, also installed locally by `scripts/install-skill.sh`.

The running command is one ad-hoc-signed binary. It does not use Python. Notes runs through `osascript` with the AppleScript embedded in the binary. A Calendar or Reminders permission prompt starts a second copy of this same binary so one stalled system dialog cannot block the other domain.

## Checks

Run from the checkout:

```sh
./scripts/build.sh
swift test
"$HOME/.local/bin/pm" doctor
```

`./scripts/build.sh` builds the release binary, ad-hoc signs it for this Mac, runs the native self-test, installs `~/.local/bin/pm`, and refreshes the local Codex skill. Pass `--binary-only` to skip that skill. The clean-checkout steps are in [INSTALL.md](INSTALL.md). Signing and notarization options are in [SIGNING.md](SIGNING.md); this package does not notarize the binary. `scripts/install-skill.sh` can refresh the skill independently and supports `--destination /absolute/path/pome` for another local client. Existing skills are backed up outside skill discovery; older Python instructions and checkout locators are replaced by the Swift instructions. Build and installation do not access Apple app contents or change existing MCP registrations. The self-test does not read app data or request permission. `swift test` runs the Swift package tests. `doctor` reports setup and permission status without prompts or app contents.

Building needs macOS 14+ and Swift 6 command-line tools. Running the installed binary does not need the repo.

Use the canonical `pm` command, `pome` server and skill, and `POME_*` settings throughout new code and documentation. The signing identifier is `local.pome.cli` and the default journal directory is `~/Library/Application Support/pome`. Check authorization after installing this new identity as described in [SETUP.md](SETUP.md).

The server uses a finite JSON Schema subset (type, enum, required, additionalProperties, numeric/string/array bounds, recursive properties/items). Extend validation when adding another schema keyword. Tool inputs are never interpolated into a shell command or into AppleScript source. Mode is enforced only in `Runtime.call`. Backends do not apply a second mode gate. A Mail command receives that already-checked mode as `pome_mode` so the script can refuse a Trash destination outside full mode.

Keep operation names and field semantics aligned across the catalog, the EventKit bridge, the Notes bridge, and the Mail bridge. `docs/TOOLS.md` is generated from the catalog; do not hand-edit it. After catalog changes, regenerate `docs/TOOLS.md` and `examples/tools.json`. That command also writes the tool count in `site/brand/og.html` from the catalog; re-render `site/og.png` from that layout when the count changes. Use the actual absolute installed binary path in client JSON configuration; clients do not necessarily expand shell variables.

## Retry invariants

The request journal reserves a mutation key before starting the operation. A successful outcome is replayed for the same key and identical arguments. A changed payload is rejected. Recognized preflight failures, such as missing access or a Notes conflict, permit the same payload and key to retry after the cause is fixed. A crash, malformed response, or uncertain save or timeout retains a pending reservation; another call with that key cannot execute a second write.

Reconcile an unknown outcome by inspecting the target app. If the requested change already exists, use it. If it definitively does not exist and another action is warranted, use a new key. Do not delete the journal as a routine retry strategy. Local journal contents may include returned personal data and are private on disk; see [PRIVACY.md](PRIVACY.md).

There is no cross-app transaction. If a note append succeeds and reminder creation fails, report the completed note action and reconcile or retry only the failed reminder action.

## Live acceptance boundary

The delivered code is validated without personal app mutation. Readiness for real use additionally depends on macOS permissions, a writable selected iCloud destination, successful local write and readback, actual host or agent execution, and a second-device check if claiming sync. Notes operations deserve live verification against representative plain and rich notes before broad edits.

## Hosted macOS live spike

`.github/workflows/live-spike.yml` is `workflow_dispatch` only. GitHub will not dispatch it until the file is on the default branch. The job runs on the GitHub-hosted `macos-15` runner, which Will approved for this repository. It must not be moved to the self-hosted Mac, and it has no `push` or `pull_request` trigger.

The job prints `csrutil status`, `sw_vers`, and both TCC schemas, and it stops if SIP is enabled. The image lists Xcode 26, but those bundles are stubs, so the job builds with the default Xcode 16.4. MapsBridge keeps its macOS 26 MapKit calls behind `compiler(>=6.2)`, and the `pm` entry file is `Sources/pm/PomeMain.swift` because Swift 6.1 treats `main.swift` as top-level code. It then builds `pm` with `scripts/build.sh --binary-only`. The TCC seed uses each binary's designated requirement and `auth_reason` 4, freezes `tccd` around the write, and includes the hosted runner agent. A NULL requirement left EventKit `not_determined` on this image. The job probes Calendar, Reminders, Contacts, Notes, Mail, and Maps with timeouts. The pass/fail/skip table is written to the job summary. Sanitized logs are uploaded as an artifact. Fixtures use the `pome-ci-<run_id>-` prefix and `example.invalid`, the journal is a temporary `POME_STATE_DIR`, and the job deletes those fixtures before it exits. It does not configure a Mail account. The Notes shortcuts in #24 stay manual.

`python3 scripts/ci/live_spike.py self-check` checks the harness logic without touching a Mac.
