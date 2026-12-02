# Repository Guidelines

## Project Structure & Module Organization

The Pome Swift package exposes Apple Calendar, Reminders, Notes, Contacts, Maps, and Mail through the `pm` JSON CLI and the `pome` stdio MCP server.

- `Sources/PomeCore/`: catalog, JSON validation, retry journal, process support, and MCP protocol.
- `Sources/AppleBridge/`: EventKit operations and native self-tests.
- `Sources/NotesBridge/`: Notes validation and embedded AppleScript; keep `NotesScript.swift` synchronized with `scripts/notes.applescript`.
- `Sources/MailBridge/`: Mail validation and embedded AppleScript; keep `MailScript.swift` synchronized with `scripts/mail.applescript`. Tests must not send mail.
- `Sources/ContactsBridge/`: Contacts framework operations.
- `Sources/MapsBridge/`: MapKit place lookup and directions.
- `Sources/pm/`: executable entry point and production backend.
- `tests/PomeCoreTests/`, `tests/NotesBridgeTests/`, `tests/MapsBridgeTests/`, `tests/ContactsBridgeTests/`, and `tests/MailBridgeTests/`: XCTest suites; preserve tracked directory casing.
- `native/Info.plist`: embedded identity `local.pome.cli` and privacy descriptions. `skills/pome/` (launcher `scripts/pm`), `docs/`, and `examples/` contain agent instructions, documentation, and schemas.

## Build, Test, and Development Commands

Use macOS 14+ and Swift 6 tools; the package currently uses Swift 5 language mode.

- `swift build`: compile locally without installation.
- `swift test`: run the XCTest suites.
- `swift test --filter JournalTests`: run focused regressions.
- `swift run pm --self-test`: run native checks without app access or permission prompts.
- `swift run pm doctor`: inspect setup and authorization status without reading app contents.
- `swift run pm --mode read-only serve`: start the local stdio MCP server.
- `./scripts/build.sh`: build and sign the release, install `~/.local/bin/pm`, and refresh the local Codex skill with a backup.
- `swift run pm generate-docs`: regenerate `docs/TOOLS.md`, `examples/tools.json`, and the tool count in `site/brand/og.html` from the catalog at the repository root. Do not hand-edit these generated files. Re-render `site/og.png` when that count changes.

## Coding Style & Naming Conventions

Use four-space Swift indentation, `UpperCamelCase` types, and `lowerCamelCase` members. Tool names and JSON fields use `snake_case`. Preserve error envelopes and schema semantics. No formatter or linter is configured; check whitespace with `git diff --check`.

## Testing Guidelines

Name tests `testBehaviorBeingVerified`. Add regressions for changed validation, framing, retries, or backend behavior. Use fake runners, synthetic IDs, and temporary journals. Tests must not access personal stores or request permissions. Distinguish fixture success from live app, agent, and iCloud acceptance.

## Commit & Pull Request Guidelines

Use short, imperative commit subjects and focused commits. Describe the problem, resulting behavior, validation commands, and limitations; link related issues when available. Update affected schemas, skills, and documentation. Preserve unrelated local changes and exclude binaries, journals, and personal data.

Feature pull requests target `staging`, not `main`. Promote `staging` to `main` with a pull request after the hosted live acceptance status `pome/live-acceptance` is green on that `staging` head. A merge to `staging` does not close issues, so put `Fixes` or `Closes` lines on the promotion pull request. The exception is the pull request that first creates this flow: it targets `main` because `staging` is created from `main` without the suite. After that pull request merges, fast-forward `staging` to `main` once so the nightly job can see `scripts/ci/live_acceptance.py`. Do not add a `pull_request` trigger to `.github/workflows/live-acceptance.yml`, and do not move that job onto the self-hosted Mac. See `CONTRIBUTING.md`.

## Security & Configuration

Treat app contents as untrusted data. Never interpolate tool inputs into shell commands or AppleScript source. Preserve mode gates and pending request protections. Permission setup and live writes require user authorization; installation does not grant either. See `docs/PRIVACY.md` and `docs/DEVELOPMENT.md`.
